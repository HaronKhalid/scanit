import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/enhancement_params.dart';
import 'edge_detector.dart';

/// Lifecycle states for the scanner camera controller.
enum CameraLifecycleState {
  uninitialized,
  initializing,
  active,
  paused,
  disposed,
}

/// Reason why the camera hardware session was released.
enum CameraReleaseReason { none, lifecycle, routeExit, inactivity, disposed }

/// Lightweight luma-only camera preview frame extracted from `planes[0]`.
class CameraFrameData {
  const CameraFrameData({
    required this.width,
    required this.height,
    required this.lumaBytes,
    required this.rowStride,
  });

  final int width;
  final int height;
  final Uint8List lumaBytes;
  final int rowStride;
}

/// Active camera hardware session abstraction (fakeable for tests).
abstract interface class CameraBackendSession {
  Size? get previewSize;
  bool get isInitialized;
  Widget buildPreview();
  Future<void> setFlashMode(FlashMode mode);
  Future<void> setFocusPoint(Offset point);
  Future<String> takePicture();
  Future<void> startImageStream(void Function(CameraFrameData frame) onFrame);
  Future<void> stopImageStream();
  Future<void> dispose();
}

/// Hardware/permission abstraction so camera lifecycle tests run without plugins.
abstract interface class CameraBackend {
  Future<bool> requestCameraPermission();
  Future<CameraBackendSession?> createAndInitializeSession({
    required ResolutionPreset resolutionPreset,
    required FlashMode initialFlashMode,
  });
}

class _CameraXBackendSession implements CameraBackendSession {
  _CameraXBackendSession(this._controller);

  final CameraController _controller;
  bool Function()? canAcceptFrame;

  @override
  Size? get previewSize => _controller.value.previewSize;

  @override
  bool get isInitialized => _controller.value.isInitialized;

  @override
  Widget buildPreview() => _controller.buildPreview();

  @override
  Future<void> setFlashMode(FlashMode mode) => _controller.setFlashMode(mode);

  @override
  Future<void> setFocusPoint(Offset point) => _controller.setFocusPoint(point);

  @override
  Future<String> takePicture() async {
    final xFile = await _controller.takePicture();
    return xFile.path;
  }

  @override
  Future<void> startImageStream(void Function(CameraFrameData frame) onFrame) {
    if (!_controller.supportsImageStreaming() ||
        _controller.value.isStreamingImages) {
      return Future.value();
    }
    return _controller.startImageStream((CameraImage image) {
      if (image.planes.isEmpty) return;
      if (canAcceptFrame != null && !canAcceptFrame!()) {
        return;
      }
      final yPlane = image.planes.first;
      onFrame(
        CameraFrameData(
          width: image.width,
          height: image.height,
          lumaBytes: Uint8List.fromList(yPlane.bytes),
          rowStride: yPlane.bytesPerRow,
        ),
      );
    });
  }

  @override
  Future<void> stopImageStream() async {
    if (_controller.value.isInitialized &&
        _controller.value.isStreamingImages) {
      await _controller.stopImageStream();
    }
  }

  @override
  Future<void> dispose() => _controller.dispose();
}

/// Default production [CameraBackend] backed by `camera` + `permission_handler`.
class CameraXBackend implements CameraBackend {
  const CameraXBackend();

  @override
  Future<bool> requestCameraPermission() async {
    final status = await Permission.camera.status;
    if (status.isGranted) return true;
    final requested = await Permission.camera.request();
    return requested.isGranted;
  }

  @override
  Future<CameraBackendSession?> createAndInitializeSession({
    required ResolutionPreset resolutionPreset,
    required FlashMode initialFlashMode,
  }) async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) return null;

    final backCamera = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );

    final controller = CameraController(
      backCamera,
      resolutionPreset,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    await controller.initialize();
    await controller.setFlashMode(initialFlashMode);
    return _CameraXBackendSession(controller);
  }
}

/// Manages camera hardware lifecycle, strict power/inactivity release, and
/// throttled `lumaY8` auto-edge-detection streaming.
class CameraLifecycleController extends ChangeNotifier
    with WidgetsBindingObserver {
  CameraLifecycleController({
    CameraBackend? backend,
    EdgeDetector? edgeDetector,
    this.inactivityTimeout = const Duration(seconds: 90),
    this.minFrameInterval = const Duration(milliseconds: 250),
    DateTime Function()? clock,
    bool initialAutoEdgeEnabled = true,
  }) : _backend = backend ?? const CameraXBackend(),
       _edgeDetector = edgeDetector ?? EdgeDetector(),
       _clock = clock ?? DateTime.now,
       _autoEdgeEnabled = initialAutoEdgeEnabled;

  final CameraBackend _backend;
  final EdgeDetector _edgeDetector;
  final Duration inactivityTimeout;
  final Duration minFrameInterval;
  final DateTime Function() _clock;

  CameraLifecycleState _state = CameraLifecycleState.uninitialized;
  CameraReleaseReason _releaseReason = CameraReleaseReason.none;
  CameraBackendSession? _session;
  FlashMode _flashMode = FlashMode.off;
  bool _autoEdgeEnabled;
  bool _permissionDenied = false;
  bool _isCapturing = false;
  bool _isDetecting = false;
  bool _observerRegistered = false;
  String? _errorMessage;
  DateTime? _lastFrameProcessedAt;
  Timer? _inactivityTimer;
  int _droppedFrameCount = 0;
  QuadPoints? _frozenQuad;

  CameraLifecycleState get state => _state;
  CameraReleaseReason get releaseReason => _releaseReason;
  FlashMode get flashMode => _flashMode;
  bool get autoEdgeEnabled => _autoEdgeEnabled;
  bool get permissionDenied => _permissionDenied;
  bool get isCapturing => _isCapturing;
  bool get isDetecting => _isDetecting;
  bool get hasActiveSession => _session != null && _session!.isInitialized;
  bool get isInactivityPaused =>
      _state == CameraLifecycleState.paused &&
      _releaseReason == CameraReleaseReason.inactivity;
  String? get errorMessage => _errorMessage;
  QuadPoints? get detectedQuad =>
      _isCapturing ? _frozenQuad : _edgeDetector.smoothedQuad;
  bool get isEdgeLockStable => _edgeDetector.isStableLock;
  Size? get previewSize => _session?.previewSize;
  int get droppedFrameCount => _droppedFrameCount;

  Widget? buildPreview() => _session?.buildPreview();

  /// Attaches lifecycle observer and initializes camera only when permission is granted.
  Future<void> initialize() async {
    if (_state == CameraLifecycleState.disposed ||
        _state == CameraLifecycleState.initializing ||
        _state == CameraLifecycleState.active) {
      return;
    }

    _ensureObserverRegistered();
    _state = CameraLifecycleState.initializing;
    _releaseReason = CameraReleaseReason.none;
    _permissionDenied = false;
    _errorMessage = null;
    notifyListeners();

    try {
      final granted = await _backend.requestCameraPermission();
      if (_state == CameraLifecycleState.disposed ||
          _state == CameraLifecycleState.paused) {
        return;
      }
      if (!granted) {
        _permissionDenied = true;
        _state = CameraLifecycleState.paused;
        notifyListeners();
        return;
      }

      final session = await _backend.createAndInitializeSession(
        resolutionPreset: ResolutionPreset.high,
        initialFlashMode: _flashMode,
      );

      // Guard against lifecycle pause or disposal occurring while awaiting init.
      if (_state == CameraLifecycleState.disposed ||
          _state == CameraLifecycleState.paused) {
        if (session != null) {
          await session.dispose();
        }
        return;
      }

      if (session == null) {
        _errorMessage = 'No camera available on this device.';
        _state = CameraLifecycleState.paused;
        notifyListeners();
        return;
      }

      _session = session;
      _state = CameraLifecycleState.active;
      _resetInactivityWatchdog();

      if (_autoEdgeEnabled) {
        await _startLumaStream();
      }
      notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
      _state = CameraLifecycleState.paused;
      notifyListeners();
    }
  }

  /// Resumes the camera after an inactivity timeout or lifecycle pause.
  Future<void> resumeFromPause() async {
    if (_state == CameraLifecycleState.disposed) return;
    _edgeDetector.reset();
    await initialize();
  }

  Future<void> _startLumaStream() async {
    final session = _session;
    if (session == null || _state != CameraLifecycleState.active) return;
    if (session is _CameraXBackendSession) {
      session.canAcceptFrame = _canAcceptIncomingFrame;
    }
    try {
      await session.startImageStream(_handleIncomingFrame);
    } catch (_) {
      // Devices without stream support still allow manual capture.
    }
  }

  bool _canAcceptIncomingFrame() {
    if (_state != CameraLifecycleState.active ||
        !_autoEdgeEnabled ||
        _isCapturing ||
        _isDetecting) {
      return false;
    }
    final now = _clock();
    final last = _lastFrameProcessedAt;
    if (last != null && now.difference(last) < minFrameInterval) {
      return false;
    }
    return true;
  }

  void _handleIncomingFrame(CameraFrameData frame) {
    if (_state != CameraLifecycleState.active ||
        !_autoEdgeEnabled ||
        _isCapturing) {
      _droppedFrameCount++;
      return;
    }
    if (_isDetecting) {
      _droppedFrameCount++;
      return;
    }
    final now = _clock();
    final last = _lastFrameProcessedAt;
    if (last != null && now.difference(last) < minFrameInterval) {
      _droppedFrameCount++;
      return;
    }

    _isDetecting = true;
    _lastFrameProcessedAt = now;
    unawaited(_detectQuadFromFrame(frame));
  }

  /// Exposed for deterministic unit tests simulating camera stream frames.
  @visibleForTesting
  void onFrameForTest(CameraFrameData frame) => _handleIncomingFrame(frame);

  Future<void> _detectQuadFromFrame(CameraFrameData frame) async {
    try {
      await _edgeDetector.processLumaFrame(
        lumaBytes: frame.lumaBytes,
        width: frame.width,
        height: frame.height,
        rowStride: frame.rowStride,
      );
    } finally {
      _isDetecting = false;
      if (_state != CameraLifecycleState.disposed && !_isCapturing) {
        notifyListeners();
      }
    }
  }

  Future<void> setFlashMode(FlashMode mode) async {
    _flashMode = mode;
    recordUserActivity();
    final session = _session;
    if (session != null && _state == CameraLifecycleState.active) {
      await session.setFlashMode(mode);
    }
    notifyListeners();
  }

  Future<void> cycleFlashMode() {
    final next = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.torch,
      _ => FlashMode.off,
    };
    return setFlashMode(next);
  }

  Future<void> setAutoEdgeEnabled(bool enabled) async {
    if (_autoEdgeEnabled == enabled) return;
    _autoEdgeEnabled = enabled;
    recordUserActivity();
    if (!enabled) {
      _edgeDetector.reset();
      await _session?.stopImageStream();
    } else if (_state == CameraLifecycleState.active) {
      await _startLumaStream();
    }
    notifyListeners();
  }

  Future<void> setFocusPoint(Offset normalizedPoint) async {
    recordUserActivity();
    final session = _session;
    if (session != null && _state == CameraLifecycleState.active) {
      final clamped = Offset(
        normalizedPoint.dx.clamp(0.0, 1.0),
        normalizedPoint.dy.clamp(0.0, 1.0),
      );
      await session.setFocusPoint(clamped);
    }
  }

  /// Captures a still photo and returns its temporary file path.
  Future<String?> capturePhoto() async {
    final session = _session;
    if (session == null ||
        _state != CameraLifecycleState.active ||
        _isCapturing) {
      return null;
    }

    recordUserActivity();
    _frozenQuad = _edgeDetector.smoothedQuad;
    _isCapturing = true;
    notifyListeners();
    try {
      return await session.takePicture();
    } finally {
      _frozenQuad = null;
      _isCapturing = false;
      if (_state != CameraLifecycleState.disposed) {
        notifyListeners();
      }
    }
  }

  /// Resets the 90-second inactivity watchdog timer.
  void recordUserActivity() {
    if (_state == CameraLifecycleState.active) {
      _resetInactivityWatchdog();
    }
  }

  void _resetInactivityWatchdog() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(inactivityTimeout, () {
      unawaited(disposeCamera(reason: CameraReleaseReason.inactivity));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
        // Ignore transient inactive states (permission dialogs, notification
        // shade, route transitions) so camera does not pause prematurely.
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        unawaited(disposeCamera(reason: CameraReleaseReason.lifecycle));
      case AppLifecycleState.resumed:
        if (_state == CameraLifecycleState.paused &&
            !_permissionDenied &&
            _releaseReason != CameraReleaseReason.routeExit &&
            _releaseReason != CameraReleaseReason.disposed) {
          unawaited(resumeFromPause());
        }
    }
  }

  /// Immediately releases the camera hardware session without destroying this
  /// controller, transitioning to [CameraLifecycleState.paused].
  Future<void> disposeCamera({
    CameraReleaseReason reason = CameraReleaseReason.routeExit,
  }) async {
    _inactivityTimer?.cancel();
    _inactivityTimer = null;

    final session = _session;
    _session = null;
    _isDetecting = false;
    _isCapturing = false;
    _frozenQuad = null;

    if (_state != CameraLifecycleState.disposed) {
      _state = CameraLifecycleState.paused;
      _releaseReason = reason;
      notifyListeners();
    }

    if (session != null) {
      try {
        await session.stopImageStream();
      } catch (_) {}
      try {
        await session.dispose();
      } catch (_) {}
    }
  }

  void _ensureObserverRegistered() {
    if (!_observerRegistered) {
      WidgetsBinding.instance.addObserver(this);
      _observerRegistered = true;
    }
  }

  @override
  void dispose() {
    if (_observerRegistered) {
      WidgetsBinding.instance.removeObserver(this);
      _observerRegistered = false;
    }
    _inactivityTimer?.cancel();
    _inactivityTimer = null;

    final session = _session;
    _session = null;
    _state = CameraLifecycleState.disposed;
    _releaseReason = CameraReleaseReason.disposed;
    if (session != null) {
      unawaited(() async {
        try {
          await session.stopImageStream();
        } catch (_) {}
        try {
          await session.dispose();
        } catch (_) {}
      }());
    }
    super.dispose();
  }
}
