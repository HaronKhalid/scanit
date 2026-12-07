import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/scanner/camera_lifecycle_controller.dart';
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
    'ScannerScreen renders controls, captures batch, and pauses on 90s idle',
    (tester) async {
      final backend = _WidgetFakeBackend(sampleJpg);
      final controller = CameraLifecycleController(backend: backend);

      await tester.pumpWidget(buildTestApp(controller));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('widget_camera_preview')), findsOneWidget);
      expect(find.bySemanticsLabel('Close scanner'), findsOneWidget);
      expect(find.bySemanticsLabel('Flash Off'), findsOneWidget);
      expect(find.bySemanticsLabel('Auto-Edge'), findsOneWidget);
      expect(find.bySemanticsLabel('Capture document page'), findsOneWidget);
      expect(find.bySemanticsLabel('Import from Gallery'), findsOneWidget);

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

      // Remove page 1 -> Done (1).
      await tester.tap(find.bySemanticsLabel('Remove page 1'));
      await tester.pump();
      expect(find.text('Done (1)'), findsOneWidget);

      // Advance 90s inactivity -> battery-saver overlay with Tap to Resume.
      await tester.pump(const Duration(seconds: 91));
      await tester.pump();
      expect(find.text('Camera paused to save battery'), findsOneWidget);
      expect(find.text('Tap to Resume'), findsOneWidget);

      // Tap to Resume re-initializes camera session.
      await tester.tap(find.text('Tap to Resume'));
      await tester.pump();
      await tester.pump();
      expect(backend.createCount, 2);
      expect(find.byKey(const Key('widget_camera_preview')), findsOneWidget);

      // Clean unmount disposes timers/observers cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      controller.dispose();
    },
  );
}
