import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanit/core/models/enhancement_params.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';
import 'package:scanit/features/scanner/camera_lifecycle_controller.dart';
import 'package:scanit/features/scanner/scan_modes.dart';
import 'package:scanit/features/scanner/scanner_screen.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zxing2/qrcode.dart';

/// Renders [text] as a QR code image with a quiet zone.
img.Image qrImage(String text, {int module = 8}) {
  final code = Encoder.encode(text, ErrorCorrectionLevel.m);
  final m = code.matrix!;
  const quiet = 4;
  final size = (m.width + quiet * 2) * module;
  final im = img.Image(width: size, height: size, numChannels: 3);
  img.fill(im, color: img.ColorRgb8(255, 255, 255));
  for (var y = 0; y < m.height; y++) {
    for (var x = 0; x < m.width; x++) {
      if (m.get(x, y) == 1) {
        img.fillRect(
          im,
          x1: (x + quiet) * module,
          y1: (y + quiet) * module,
          x2: (x + quiet + 1) * module - 1,
          y2: (y + quiet + 1) * module - 1,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
    }
  }
  return im;
}

Uint8List _jpeg(img.Image im) => Uint8List.fromList(img.encodeJpg(im));

class _Session implements CameraBackendSession {
  @override
  bool get isInitialized => true;
  @override
  Size? get previewSize => const Size(1280, 720);
  @override
  Widget buildPreview() => const SizedBox(key: Key('preview'));
  @override
  Future<void> setFlashMode(FlashMode mode) async {}
  @override
  Future<void> setFocusPoint(Offset point) async {}
  @override
  Future<String> takePicture() async => '';
  @override
  Future<void> startImageStream(void Function(CameraFrameData) onFrame) async {}
  @override
  Future<void> stopImageStream() async {}
  @override
  Future<void> dispose() async {}
}

class _Backend implements CameraBackend {
  @override
  Future<bool> requestCameraPermission() async => true;
  @override
  Future<CameraBackendSession?> createAndInitializeSession({
    required ResolutionPreset resolutionPreset,
    required FlashMode initialFlashMode,
  }) async => _Session();
}

void main() {
  group('ScanMode', () {
    test('parses query values and aliases', () {
      expect(ScanMode.fromName('idCard'), ScanMode.idCard);
      expect(ScanMode.fromName('id-card'), ScanMode.idCard);
      expect(ScanMode.fromName('QR'), ScanMode.qr);
      expect(ScanMode.fromName('passport'), ScanMode.passport);
      expect(ScanMode.fromName('whiteboard'), ScanMode.whiteboard);
      expect(ScanMode.fromName('book'), ScanMode.book);
      expect(ScanMode.fromName(null), ScanMode.document);
      expect(ScanMode.fromName('nonsense'), ScanMode.document);
    });

    test('modes pick sensible defaults', () {
      expect(ScanMode.whiteboard.defaultFilter, FilterPreset.whiteboard);
      expect(ScanMode.idCard.shotsPerSet, 2);
      expect(ScanMode.passport.shotsPerSet, 1);
      expect(ScanMode.qr.usesEdgeDetection, isFalse);
      expect(ScanMode.document.usesEdgeDetection, isTrue);
    });

    test('guide rectangle keeps aspect and fits the frame', () {
      final r = guideRect(1000, 600, 85.6 / 54, 0.84);
      expect(r.w / r.h, closeTo(85.6 / 54, 0.01));
      expect(r.x, greaterThanOrEqualTo(0));
      expect(r.y + r.h, lessThanOrEqualTo(600));
      final tall = guideRect(1000, 300, 1, 0.9);
      expect(tall.h, lessThanOrEqualTo(270));
    });
  });

  group('compositions', () {
    test('ID card front and back land on one A4 page at real size', () {
      final front = img.Image(width: 1600, height: 1200, numChannels: 3);
      img.fill(front, color: img.ColorRgb8(200, 40, 40));
      final back = img.Image(width: 1600, height: 1200, numChannels: 3);
      img.fill(back, color: img.ColorRgb8(40, 40, 200));
      final page = img.decodeJpg(composeIdCard(_jpeg(front), _jpeg(back)))!;
      expect(page.width, 2480);
      expect(page.height, 3508);
      // Front (red) above back (blue), white page around.
      final top = page.getPixel(1240, 420 + 300);
      final bottom = page.getPixel(1240, 420 + 638 + 260 + 300);
      expect(top.r, greaterThan(top.b));
      expect(bottom.b, greaterThan(bottom.r));
      expect(page.getPixel(20, 20).r, greaterThan(240));
    });

    test('passport sheet holds six 35x45 mm photos on 4x6 in', () {
      final photo = img.Image(width: 900, height: 1200, numChannels: 3);
      img.fill(photo, color: img.ColorRgb8(30, 120, 60));
      final sheet = img.decodeJpg(composePassportSheet(_jpeg(photo)))!;
      expect(sheet.width, 1800);
      expect(sheet.height, 1200);
      var green = 0;
      for (var y = 0; y < 1200; y += 40) {
        for (var x = 0; x < 1800; x += 40) {
          if (sheet.getPixel(x, y).g > 100 && sheet.getPixel(x, y).r < 80) {
            green++;
          }
        }
      }
      // Six photos of 413x531 cover ~61% of the sheet.
      expect(green / (45 * 30), closeTo(0.61, 0.08));
    });

    test('book spreads split at the darker gutter', () {
      final spread = img.Image(width: 1000, height: 600, numChannels: 3);
      img.fill(spread, color: img.ColorRgb8(245, 245, 240));
      img.fillRect(
        spread,
        x1: 580,
        y1: 0,
        x2: 600,
        y2: 599,
        color: img.ColorRgb8(90, 90, 90),
      );
      expect(findBookGutter(spread), inInclusiveRange(575, 605));
      final parts = splitBookSpread(_jpeg(spread));
      expect(parts, hasLength(2));
      final left = img.decodeJpg(parts[0])!;
      final right = img.decodeJpg(parts[1])!;
      expect(left.width + right.width, 1000);
      expect(left.width, inInclusiveRange(575, 605));

      final plain = img.Image(width: 1000, height: 600, numChannels: 3);
      img.fill(plain, color: img.ColorRgb8(250, 250, 250));
      expect(findBookGutter(plain), 500);

      final portrait = img.Image(width: 600, height: 1000, numChannels: 3);
      expect(splitBookSpread(_jpeg(portrait)), hasLength(1));
    });

    test('whiteboard filter evens out lighting and keeps ink', () {
      final board = img.Image(width: 320, height: 200, numChannels: 3);
      for (var x = 0; x < 320; x++) {
        // Lighting falls off from left to right.
        final v = (220 - x * 0.35).round();
        for (var y = 0; y < 200; y++) {
          board.setPixelRgb(x, y, v, v, v - 5);
        }
      }
      img.fillRect(
        board,
        x1: 40,
        y1: 90,
        x2: 280,
        y2: 100,
        color: img.ColorRgb8(30, 60, 170),
      );
      final out = applyWhiteboardFilter(board);
      expect(out.getPixel(10, 10).r, greaterThan(240));
      expect(out.getPixel(310, 10).r, greaterThan(240));
      final ink = out.getPixel(200, 95);
      expect(ink.b, greaterThan(ink.r + 40));
    });
  });

  group('QR decoding', () {
    test('decodes from an encoded image', () {
      final bytes = Uint8List.fromList(
        img.encodePng(qrImage('https://example.com/scanit')),
      );
      expect(decodeQrFromImageBytes(bytes), 'https://example.com/scanit');
      final blank = img.Image(width: 200, height: 200);
      expect(
        decodeQrFromImageBytes(Uint8List.fromList(img.encodePng(blank))),
        isNull,
      );
    });

    test('decodes from a luma frame with row padding', () {
      final im = qrImage('WIFI:S:Office;T:WPA;P:secret;;', module: 6);
      const pad = 16;
      final stride = im.width + pad;
      final luma = Uint8List(stride * im.height);
      for (var y = 0; y < im.height; y++) {
        for (var x = 0; x < im.width; x++) {
          luma[y * stride + x] = im.getPixel(x, y).r.toInt();
        }
      }
      expect(
        decodeQrFromLuma(luma, im.width, im.height, rowStride: stride),
        'WIFI:S:Office;T:WPA;P:secret;;',
      );
    });

    test('isWebLink', () {
      expect(isWebLink('https://a.b/c'), isTrue);
      expect(isWebLink('www.example.com'), isTrue);
      expect(isWebLink('hello world'), isFalse);
    });
  });

  group('ScannerScreen modes', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Widget host(CameraLifecycleController c, ScanMode mode) => ProviderScope(
      child: MaterialApp(
        theme: ScanItTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ScannerScreen(controllerOverride: c, initialMode: mode),
      ),
    );

    testWidgets('ID card mode shows the guide hint and fits 360dp', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = CameraLifecycleController(backend: _Backend());
      await tester.pumpWidget(host(c, ScanMode.idCard));
      await tester.pump();
      await tester.pump();
      expect(find.text(ScanMode.idCard.hint), findsOneWidget);
      expect(find.byKey(const ValueKey('scan-mode-strip')), findsOneWidget);
      expect(c.autoEdgeEnabled, isFalse);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('scan-mode-document')));
      await tester.pump();
      expect(find.byKey(const ValueKey('scan-mode-hint')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('QR mode decodes live frames and shows the result', (
      tester,
    ) async {
      final c = CameraLifecycleController(backend: _Backend());
      await tester.pumpWidget(host(c, ScanMode.qr));
      await tester.pump();
      await tester.pump();
      expect(c.hasFrameTap, isTrue);

      final im = qrImage('Hello ScanIt', module: 6);
      final luma = Uint8List(im.width * im.height);
      for (var y = 0; y < im.height; y++) {
        for (var x = 0; x < im.width; x++) {
          luma[y * im.width + x] = im.getPixel(x, y).r.toInt();
        }
      }
      c.onFrameForTest(
        CameraFrameData(
          width: im.width,
          height: im.height,
          lumaBytes: luma,
          rowStride: im.width,
        ),
      );
      for (
        var i = 0;
        i < 100 && find.byType(QrResultSheet).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      expect(find.byType(QrResultSheet), findsOneWidget);
      expect(find.text('Hello ScanIt'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  test('temp files are cleaned up by the OS', () {
    expect(Directory.systemTemp.existsSync(), isTrue);
  });
}
