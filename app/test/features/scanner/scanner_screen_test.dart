import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/enhancement_params.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';
import 'package:scanit/features/scanner/camera_lifecycle_controller.dart';
import 'package:scanit/features/scanner/edge_detector.dart';
import 'package:scanit/features/scanner/scanner_screen.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _WidgetFakeSession implements CameraBackendSession {
  _WidgetFakeSession(this.samplePath);
  final String samplePath;
  bool disposed = false;
  FlashMode flashMode = FlashMode.off;

  @override
  bool get isInitialized => !disposed;

  @override
  Size? get previewSize => const Size(1280, 720);

  @override
  Widget buildPreview() => const SizedBox(key: Key('widget_camera_preview'));

  @override
  Future<void> setFlashMode(FlashMode mode) async {
    flashMode = mode;
  }

  @override
  Future<void> setFocusPoint(Offset point) async {}

  @override
  Future<String> takePicture() async => samplePath;

  @override
  Future<void> startImageStream(
    void Function(CameraFrameData frame) onFrame,
  ) async {}

  @override
  Future<void> stopImageStream() async {}

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _WidgetFakeBackend implements CameraBackend {
  _WidgetFakeBackend(this.samplePath);
  final String samplePath;
  int createCount = 0;

  @override
  Future<bool> requestCameraPermission() async => true;

  @override
  Future<CameraBackendSession?> createAndInitializeSession({
    required ResolutionPreset resolutionPreset,
    required FlashMode initialFlashMode,
  }) async {
    createCount++;
    return _WidgetFakeSession(samplePath)..flashMode = initialFlashMode;
  }
}

void main() {
  late Directory tempDir;
  late String sampleJpg;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('scanit_scanner_widget_');
    final im = img.Image(width: 120, height: 160, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(240, 240, 240));
    sampleJpg = p.join(tempDir.path, 'cap.jpg');
    await File(sampleJpg).writeAsBytes(img.encodeJpg(im));
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget buildTestApp(CameraLifecycleController controller) {
    return ProviderScope(
      child: MaterialApp(
        theme: ScanItTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ScannerScreen(controllerOverride: controller),
      ),
    );
  }

  testWidgets(
    'ScannerScreen opens live immediately, ignores inactive, releases on pause, auto-resumes on resume, and fits 360dp',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final backend = _WidgetFakeBackend(sampleJpg);
      final controller = CameraLifecycleController(backend: backend);

      await tester.pumpWidget(buildTestApp(controller));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('widget_camera_preview')), findsOneWidget);
      expect(find.text('Camera paused to save battery'), findsNothing);
      expect(find.text('Tap to Resume'), findsNothing);
      expect(find.bySemanticsLabel('Close scanner'), findsOneWidget);
      expect(find.bySemanticsLabel('Flash Off'), findsOneWidget);
      expect(find.bySemanticsLabel('Auto-Edge'), findsOneWidget);
      expect(find.bySemanticsLabel('Capture document page'), findsOneWidget);
      expect(find.bySemanticsLabel('Import from Gallery'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Check touch target sizes >= 48dp for key controls.
      expect(
        tester.getSize(find.bySemanticsLabel('Close scanner')).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        tester.getSize(find.bySemanticsLabel('Capture document page')).width,
        greaterThanOrEqualTo(72),
      );

      // Toggle flash off -> auto.
      await tester.tap(find.bySemanticsLabel('Flash Off'));
      await tester.pump();
      expect(find.bySemanticsLabel('Flash Auto'), findsOneWidget);

      // Toggle Auto-Edge -> Manual.
      await tester.tap(find.bySemanticsLabel('Auto-Edge'));
      await tester.pump();
      expect(find.bySemanticsLabel('Manual'), findsWidgets);

      // Capture 2 pages -> batch strip & Done (2) appear.
      await tester.tap(find.bySemanticsLabel('Capture document page'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.bySemanticsLabel('Capture document page'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Done (2)'), findsOneWidget);
      expect(find.bySemanticsLabel('Captured page 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Captured page 2'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Remove page 1 -> Done (1).
      await tester.tap(find.bySemanticsLabel('Remove page 1'));
      await tester.pump();
      expect(find.text('Done (1)'), findsOneWidget);

      // AppLifecycleState.inactive keeps live preview active (no premature pause).
      controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await tester.pump();
      expect(controller.state, CameraLifecycleState.active);
      expect(find.byKey(const Key('widget_camera_preview')), findsOneWidget);

      // AppLifecycleState.paused releases camera without battery-saver modal.
      controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pump();
      expect(controller.state, CameraLifecycleState.paused);
      expect(find.text('Camera paused to save battery'), findsNothing);
      expect(find.text('Tap to Resume'), findsNothing);

      // AppLifecycleState.resumed auto-resumes live preview automatically.
      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(backend.createCount, 2);
      expect(controller.state, CameraLifecycleState.active);
      expect(find.byKey(const Key('widget_camera_preview')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Clean unmount disposes timers/observers cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      controller.dispose();
    },
  );

  testWidgets('ScannerScreen hides live quad overlay while capturing', (
    tester,
  ) async {
    final captureCompleter = Completer<String>();
    final detector = EdgeDetector(
      minConsecutiveDetectionsBeforeShow: 1,
      detectorOverride:
          (
            bytes, {
            int? width,
            int? height,
            int? rowStride,
            ImageBufferFormat format = ImageBufferFormat.encoded,
          }) async => const QuadPoints(
            topLeft: NormPoint(0.1, 0.1),
            topRight: NormPoint(0.9, 0.1),
            bottomRight: NormPoint(0.9, 0.9),
            bottomLeft: NormPoint(0.1, 0.9),
          ),
    );
    final controller = CameraLifecycleController(
      backend: _DelayedWidgetBackend(captureCompleter.future),
      edgeDetector: detector,
    );

    await tester.pumpWidget(buildTestApp(controller));
    await tester.pump();
    await tester.pump();

    controller.onFrameForTest(
      CameraFrameData(
        width: 32,
        height: 32,
        lumaBytes: Uint8List(32 * 32),
        rowStride: 32,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Edges Detected'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Capture document page'));
    await tester.pump();
    expect(controller.isCapturing, isTrue);
    expect(find.text('Capturing...'), findsOneWidget);
    expect(find.text('Edges Detected'), findsNothing);

    captureCompleter.complete(sampleJpg);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.isCapturing, isFalse);
    expect(find.text('Done (1)'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    controller.dispose();
  });
}

class _DelayedWidgetSession extends _WidgetFakeSession {
  _DelayedWidgetSession(this.captureFuture) : super('');
  final Future<String> captureFuture;

  @override
  Future<String> takePicture() => captureFuture;
}

class _DelayedWidgetBackend implements CameraBackend {
  _DelayedWidgetBackend(this.captureFuture);
  final Future<String> captureFuture;

  @override
  Future<bool> requestCameraPermission() async => true;

  @override
  Future<CameraBackendSession?> createAndInitializeSession({
    required ResolutionPreset resolutionPreset,
    required FlashMode initialFlashMode,
  }) async => _DelayedWidgetSession(captureFuture);
}
