import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/enhancement_params.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';
import 'package:scanit/features/scanner/camera_lifecycle_controller.dart';
import 'package:scanit/features/scanner/edge_detector.dart';

class FakeCameraBackendSession implements CameraBackendSession {
  bool initialized = true;
  bool disposed = false;
  int disposeCount = 0;
  int stopStreamCount = 0;
  FlashMode lastFlashMode = FlashMode.off;
  Offset? lastFocusPoint;
  void Function(CameraFrameData frame)? activeStreamCallback;

  @override
  bool get isInitialized => initialized && !disposed;

  @override
  Size? get previewSize => const Size(1280, 720);

  @override
  Widget buildPreview() => const SizedBox(key: Key('fake_camera_preview'));

  @override
  Future<void> setFlashMode(FlashMode mode) async {
    lastFlashMode = mode;
  }

  @override
  Future<void> setFocusPoint(Offset point) async {
    lastFocusPoint = point;
  }

  @override
  Future<String> takePicture() async => '/tmp/captured_page.jpg';

  @override
  Future<void> startImageStream(
    void Function(CameraFrameData frame) onFrame,
  ) async {
    activeStreamCallback = onFrame;
  }

  @override
  Future<void> stopImageStream() async {
    stopStreamCount++;
    activeStreamCallback = null;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    disposeCount++;
  }
}

class FakeCameraBackend implements CameraBackend {
  FakeCameraBackend({this.permissionGranted = true});

  bool permissionGranted;
  int createCount = 0;
  ResolutionPreset? lastResolutionPreset;
  FlashMode? lastInitialFlashMode;
  final List<FakeCameraBackendSession> createdSessions = [];

  @override
  Future<bool> requestCameraPermission() async => permissionGranted;

  @override
  Future<CameraBackendSession?> createAndInitializeSession({
    required ResolutionPreset resolutionPreset,
    required FlashMode initialFlashMode,
  }) async {
    createCount++;
    lastResolutionPreset = resolutionPreset;
    lastInitialFlashMode = initialFlashMode;
    final session = FakeCameraBackendSession()
      ..lastFlashMode = initialFlashMode;
    createdSessions.add(session);
    return session;
  }
}

void main() {
  group('CameraLifecycleController', () {
    test('zero hardware creation before initialize() and respects denied permission', () async {
      final backend = FakeCameraBackend(permissionGranted: false);
      final controller = CameraLifecycleController(backend: backend);

      expect(controller.state, CameraLifecycleState.uninitialized);
      expect(backend.createCount, 0);
      expect(controller.hasActiveSession, isFalse);

      await controller.initialize();
      expect(backend.createCount, 0);
      expect(controller.permissionDenied, isTrue);
      expect(controller.state, CameraLifecycleState.paused);

      controller.dispose();
      expect(controller.state, CameraLifecycleState.disposed);
    });

    test('initializes with FlashMode.off, ignores inactive, releases on pause/hidden/detached, and auto-resumes', () async {
      TestWidgetsFlutterBinding.ensureInitialized();

      // AppLifecycleState.inactive must NOT prematurely pause the active camera.
      final inactiveBackend = FakeCameraBackend();
      final inactiveController = CameraLifecycleController(
        backend: inactiveBackend,
      );
      await inactiveController.initialize();
      expect(inactiveController.state, CameraLifecycleState.active);
      inactiveController.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await Future<void>.delayed(Duration.zero);
      expect(inactiveController.state, CameraLifecycleState.active);
      expect(inactiveController.hasActiveSession, isTrue);
      expect(inactiveBackend.createdSessions.single.disposeCount, 0);
      inactiveController.dispose();

      for (final lifecycleState in [
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.detached,
      ]) {
        final backend = FakeCameraBackend();
        final controller = CameraLifecycleController(backend: backend);

        await controller.initialize();
        expect(controller.state, CameraLifecycleState.active);
        expect(backend.createCount, 1);
        expect(backend.lastResolutionPreset, ResolutionPreset.high);
        expect(backend.lastInitialFlashMode, FlashMode.off);
        expect(controller.flashMode, FlashMode.off);

        controller.didChangeAppLifecycleState(lifecycleState);
        await Future<void>.delayed(Duration.zero);

        expect(controller.state, CameraLifecycleState.paused);
        expect(controller.hasActiveSession, isFalse);
        expect(backend.createdSessions.single.stopStreamCount, 1);
        expect(backend.createdSessions.single.disposeCount, 1);

        if (lifecycleState != AppLifecycleState.detached) {
          // Resuming automatically re-initializes a fresh hardware session.
          controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
          await Future<void>.delayed(Duration.zero);
          expect(controller.state, CameraLifecycleState.active);
          expect(controller.hasActiveSession, isTrue);
          expect(backend.createCount, 2);
        }

        controller.dispose();
      }

      // Direct dispose() while active must also stop image stream and dispose session.
      final activeBackend = FakeCameraBackend();
      final activeController = CameraLifecycleController(
        backend: activeBackend,
      );
      await activeController.initialize();
      expect(activeController.state, CameraLifecycleState.active);
      activeController.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(activeBackend.createdSessions.single.stopStreamCount, 1);
      expect(activeBackend.createdSessions.single.disposeCount, 1);
    });

    testWidgets('90s inactivity watchdog releases camera and resumes cleanly', (
      tester,
    ) async {
      final backend = FakeCameraBackend();
      final controller = CameraLifecycleController(backend: backend);

      await controller.initialize();
      expect(controller.state, CameraLifecycleState.active);

      // User activity at 50s resets the 90s watchdog.
      await tester.pump(const Duration(seconds: 50));
      expect(controller.state, CameraLifecycleState.active);
      controller.recordUserActivity();

      // Another 60s (110s total, 60s since activity) -> still active!
      await tester.pump(const Duration(seconds: 60));
      expect(controller.state, CameraLifecycleState.active);
      expect(backend.createdSessions.single.disposeCount, 0);

      // Advance past 90s since last activity -> camera released!
      await tester.pump(const Duration(seconds: 31));
      expect(controller.state, CameraLifecycleState.paused);
      expect(controller.isInactivityPaused, isTrue);
      expect(controller.hasActiveSession, isFalse);
      expect(backend.createdSessions.single.disposeCount, 1);

      // Resume creates a fresh hardware session.
      await controller.resumeFromPause();
      expect(controller.state, CameraLifecycleState.active);
      expect(controller.isInactivityPaused, isFalse);
      expect(backend.createCount, 2);

      controller.dispose();
      await tester.pump();
    });

    test('throttles lumaY8 frames to <= 4 fps and drops while busy', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      var detectCalls = 0;
      Completer<QuadPoints?>? pendingDetect;

      final detector = EdgeDetector(
        detectorOverride:
            (
              bytes, {
              int? width,
              int? height,
              int? rowStride,
              ImageBufferFormat format = ImageBufferFormat.encoded,
            }) {
              detectCalls++;
              pendingDetect = Completer<QuadPoints?>();
              return pendingDetect!.future;
            },
      );

      final backend = FakeCameraBackend();
      final controller = CameraLifecycleController(
        backend: backend,
        edgeDetector: detector,
        clock: () => now,
      );
      await controller.initialize();

      final frame = CameraFrameData(
        width: 64,
        height: 48,
        lumaBytes: Uint8List(64 * 48),
        rowStride: 64,
      );

      // Frame 1 at t=0 -> accepted, now _isDetecting == true.
      controller.onFrameForTest(frame);
      expect(detectCalls, 1);
      expect(controller.isDetecting, isTrue);

      // Frame 2 at t=300ms while Frame 1 is still detecting -> dropped (busy).
      now = now.add(const Duration(milliseconds: 300));
      controller.onFrameForTest(frame);
      expect(detectCalls, 1);
      expect(controller.droppedFrameCount, 1);

      // Complete Frame 1.
      pendingDetect!.complete(
        const QuadPoints(
          topLeft: NormPoint(0.1, 0.1),
          topRight: NormPoint(0.9, 0.1),
          bottomRight: NormPoint(0.9, 0.9),
          bottomLeft: NormPoint(0.1, 0.9),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.isDetecting, isFalse);

      // Frame 3 at t=100ms since Frame 1 start -> dropped (< 250ms interval).
      now = DateTime(2026, 12, 7, 10, 0, 0, 100);
      controller.onFrameForTest(frame);
      expect(detectCalls, 1);
      expect(controller.droppedFrameCount, 2);

      // Frame 4 at t=260ms since Frame 1 -> accepted.
      now = DateTime(2026, 12, 7, 10, 0, 0, 260);
      controller.onFrameForTest(frame);
      expect(detectCalls, 2);

      pendingDetect!.complete(null);
      await Future<void>.delayed(Duration.zero);
      controller.dispose();
    });

    test('capturePhoto freezes detectedQuad and drops incoming lumaY8 frames while capturing', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      var detectCalls = 0;
      const initialQuad = QuadPoints(
        topLeft: NormPoint(0.1, 0.1),
        topRight: NormPoint(0.9, 0.1),
        bottomRight: NormPoint(0.9, 0.9),
        bottomLeft: NormPoint(0.1, 0.9),
      );

      final detector = EdgeDetector(
        detectorOverride:
            (
              bytes, {
              int? width,
              int? height,
              int? rowStride,
              ImageBufferFormat format = ImageBufferFormat.encoded,
            }) async {
              detectCalls++;
              return initialQuad;
            },
      );

      final captureCompleter = Completer<String>();
      final backend = _DelayedCaptureBackend(captureCompleter.future);
      final controller = CameraLifecycleController(
        backend: backend,
        edgeDetector: detector,
        clock: () => now,
      );
      await controller.initialize();

      final frame = CameraFrameData(
        width: 64,
        height: 48,
        lumaBytes: Uint8List(64 * 48),
        rowStride: 64,
      );

      controller.onFrameForTest(frame);
      await Future<void>.delayed(Duration.zero);
      expect(detectCalls, 1);
      // First frame stays null due to appearance hysteresis; second consistent
      // frame surfaces the quad.
      expect(controller.detectedQuad, isNull);

      now = now.add(const Duration(milliseconds: 300));
      controller.onFrameForTest(frame);
      await Future<void>.delayed(Duration.zero);
      expect(detectCalls, 2);
      expect(controller.detectedQuad, initialQuad);

      final captureFuture = controller.capturePhoto();
      expect(controller.isCapturing, isTrue);
      expect(controller.detectedQuad, initialQuad);

      // Frame arriving during capture must be dropped immediately.
      now = now.add(const Duration(milliseconds: 400));
      controller.onFrameForTest(frame);
      expect(detectCalls, 2);
      expect(controller.droppedFrameCount, 1);

      captureCompleter.complete('/tmp/snap.jpg');
      expect(await captureFuture, '/tmp/snap.jpg');
      expect(controller.isCapturing, isFalse);

      controller.dispose();
    });

    test('rotates raw Android sensor QuadPoints to upright display coordinates via rotationQuarterTurns', () async {
      TestWidgetsFlutterBinding.ensureInitialized();

      expect(
        CameraLifecycleController.computeSensorToDisplayQuarterTurns(
          sensorOrientationDegrees: 90,
          deviceOrientation: DeviceOrientation.portraitUp,
          lensDirection: CameraLensDirection.back,
        ),
        1,
      );
      expect(
        CameraLifecycleController.computeSensorToDisplayQuarterTurns(
          sensorOrientationDegrees: 90,
          deviceOrientation: DeviceOrientation.landscapeLeft,
          lensDirection: CameraLensDirection.back,
        ),
        0,
      );
      expect(
        CameraLifecycleController.computeSensorToDisplayQuarterTurns(
          sensorOrientationDegrees: 90,
          deviceOrientation: DeviceOrientation.portraitDown,
          lensDirection: CameraLensDirection.back,
        ),
        3,
      );
      expect(
        CameraLifecycleController.computeSensorToDisplayQuarterTurns(
          sensorOrientationDegrees: 90,
          deviceOrientation: DeviceOrientation.landscapeRight,
          lensDirection: CameraLensDirection.back,
        ),
        2,
      );

      // Raw landscape sensor quad: topLeft=(0.10, 0.10), topRight=(0.60, 0.10),
      // bottomRight=(0.60, 0.50), bottomLeft=(0.10, 0.50).
      // Rotating 90 deg clockwise (1 quarter-turn for portrait rear sensor) maps:
      //   newTopLeft     = rot90(bottomLeft)  = (1 - 0.50, 0.10) = (0.50, 0.10)
      //   newTopRight    = rot90(topLeft)     = (1 - 0.10, 0.10) = (0.90, 0.10)
      //   newBottomRight = rot90(topRight)    = (1 - 0.10, 0.60) = (0.90, 0.60)
      //   newBottomLeft  = rot90(bottomRight) = (1 - 0.50, 0.60) = (0.50, 0.60)
      const sensorQuad = QuadPoints(
        topLeft: NormPoint(0.10, 0.10),
        topRight: NormPoint(0.60, 0.10),
        bottomRight: NormPoint(0.60, 0.50),
        bottomLeft: NormPoint(0.10, 0.50),
      );

      var now = DateTime(2026, 12, 8, 10, 0, 0);
      final detector = EdgeDetector(
        detectorOverride: (
          bytes, {
          int? width,
          int? height,
          int? rowStride,
          ImageBufferFormat format = ImageBufferFormat.encoded,
        }) async => sensorQuad,
      );
      final controller = CameraLifecycleController(
        backend: FakeCameraBackend(),
        edgeDetector: detector,
        clock: () => now,
      );
      await controller.initialize();

      final frame = CameraFrameData(
        width: 64,
        height: 48,
        lumaBytes: Uint8List(64 * 48),
        rowStride: 64,
        rotationQuarterTurns:
            CameraLifecycleController.computeSensorToDisplayQuarterTurns(
              sensorOrientationDegrees: 90,
              deviceOrientation: DeviceOrientation.portraitUp,
            ),
      );

      controller.onFrameForTest(frame);
      await Future<void>.delayed(Duration.zero);
      expect(controller.detectedQuad, isNull);

      now = now.add(const Duration(milliseconds: 300));
      controller.onFrameForTest(frame);
      await Future<void>.delayed(Duration.zero);

      final rotated = controller.detectedQuad;
      expect(rotated, isNotNull);
      expect(rotated!.topLeft.x, closeTo(0.50, 1e-6));
      expect(rotated.topLeft.y, closeTo(0.10, 1e-6));
      expect(rotated.topRight.x, closeTo(0.90, 1e-6));
      expect(rotated.topRight.y, closeTo(0.10, 1e-6));
      expect(rotated.bottomRight.x, closeTo(0.90, 1e-6));
      expect(rotated.bottomRight.y, closeTo(0.60, 1e-6));
      expect(rotated.bottomLeft.x, closeTo(0.50, 1e-6));
      expect(rotated.bottomLeft.y, closeTo(0.60, 1e-6));

      controller.dispose();
    });
  });
}

class _DelayedCaptureSession extends FakeCameraBackendSession {
  _DelayedCaptureSession(this.captureFuture);
  final Future<String> captureFuture;

  @override
  Future<String> takePicture() => captureFuture;
}

class _DelayedCaptureBackend extends FakeCameraBackend {
  _DelayedCaptureBackend(this.captureFuture);
  final Future<String> captureFuture;

  @override
  Future<CameraBackendSession?> createAndInitializeSession({
    required ResolutionPreset resolutionPreset,
    required FlashMode initialFlashMode,
  }) async {
    createCount++;
    final session = _DelayedCaptureSession(captureFuture);
    createdSessions.add(session);
    return session;
  }
}
