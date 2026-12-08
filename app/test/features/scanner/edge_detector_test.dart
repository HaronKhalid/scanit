import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanit/core/models/enhancement_params.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';
import 'package:scanit/features/scanner/edge_detector.dart';

Uint8List _imageToLumaY8(img.Image image) {
  final out = Uint8List(image.width * image.height);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final p = image.getPixel(x, y);
      out[y * image.width + x] = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b)
          .round()
          .clamp(0, 255);
    }
  }
  return out;
}

double _cornerDist(NormPoint a, NormPoint b) =>
    math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

void _drawTexturedDesk(img.Image image, {int base = 65}) {
  final rng = math.Random(42);
  for (var y = 0; y < image.height; y++) {
    final grain = (math.sin(y * 0.22) * 10 + math.sin(y * 0.07) * 8).round();
    for (var x = 0; x < image.width; x++) {
      final knot = (math.cos(x * 0.08 + y * 0.04) * 9).round();
      final noise = rng.nextInt(25) - 12;
      final v = (base + grain + knot + noise).clamp(10, 200);
      image.setPixelRgb(x, y, v, (v * 0.92).round(), (v * 0.84).round());
    }
  }
}

void main() {
  group('detectDocumentQuad false-positive rejection (no page)', () {
    test('returns null on uniform flat frame (lumaY8 & encoded)', () async {
      const w = 320;
      const h = 240;
      for (final val in [25, 130, 235]) {
        final luma = Uint8List(w * h)..fillRange(0, w * h, val);
        expect(
          await detectDocumentQuad(
            luma,
            width: w,
            height: h,
            rowStride: w,
            format: ImageBufferFormat.lumaY8,
            useIsolate: false,
          ),
          isNull,
        );

        final flatImg = img.Image(width: w, height: h, numChannels: 3);
        img.fill(flatImg, color: img.ColorRgb8(val, val, val));
        expect(
          await detectDocumentQuad(
            Uint8List.fromList(img.encodePng(flatImg)),
            format: ImageBufferFormat.encoded,
            useIsolate: false,
          ),
          isNull,
        );
      }
    });

    test('returns null on smooth lighting gradient (no page edges)', () async {
      const w = 320;
      const h = 240;
      final luma = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final v = (35 + (x / (w - 1)) * 130 + (y / (h - 1)) * 60)
              .round()
              .clamp(0, 255);
          luma[y * w + x] = v;
        }
      }
      expect(
        await detectDocumentQuad(
          luma,
          width: w,
          height: h,
          rowStride: w,
          format: ImageBufferFormat.lumaY8,
          useIsolate: false,
        ),
        isNull,
      );
    });

    test(
      'returns null on textured/noisy desk surface without a page',
      () async {
        const w = 360;
        const h = 270;
        final desk = img.Image(width: w, height: h, numChannels: 3);
        _drawTexturedDesk(desk, base: 115);

        expect(
          await detectDocumentQuad(
            Uint8List.fromList(img.encodePng(desk)),
            format: ImageBufferFormat.encoded,
            useIsolate: false,
          ),
          isNull,
        );
        expect(
          await detectDocumentQuad(
            _imageToLumaY8(desk),
            width: w,
            height: h,
            rowStride: w,
            format: ImageBufferFormat.lumaY8,
            useIsolate: false,
          ),
          isNull,
        );
      },
    );

    test('returns null on random intersecting lines / clutter without a closed page', () async {
      const w = 360;
      const h = 270;
      final clutter = img.Image(width: w, height: h, numChannels: 3);
      img.fill(clutter, color: img.ColorRgb8(150, 140, 130));

      // Draw intersecting dark lines & open clutter strokes (no closed page).
      img.drawLine(
        clutter,
        x1: 30,
        y1: 40,
        x2: 310,
        y2: 220,
        color: img.ColorRgb8(30, 30, 30),
        thickness: 3,
      );
      img.drawLine(
        clutter,
        x1: 310,
        y1: 50,
        x2: 45,
        y2: 230,
        color: img.ColorRgb8(35, 35, 35),
        thickness: 3,
      );
      img.drawLine(
        clutter,
        x1: 70,
        y1: 140,
        x2: 290,
        y2: 140,
        color: img.ColorRgb8(40, 40, 40),
        thickness: 3,
      );
      img.drawLine(
        clutter,
        x1: 180,
        y1: 25,
        x2: 180,
        y2: 245,
        color: img.ColorRgb8(40, 40, 40),
        thickness: 3,
      );

      expect(
        await detectDocumentQuad(
          _imageToLumaY8(clutter),
          width: w,
          height: h,
          rowStride: w,
          format: ImageBufferFormat.lumaY8,
          useIsolate: false,
        ),
        isNull,
      );
    });
  });

  group('EdgeDetector hysteresis', () {
    test('stays null on 1-frame spurious blip, surfaces after 2 consistent frames, and clears promptly when missed', () async {
      const quadA = QuadPoints(
        topLeft: NormPoint(0.15, 0.15),
        topRight: NormPoint(0.85, 0.15),
        bottomRight: NormPoint(0.85, 0.85),
        bottomLeft: NormPoint(0.15, 0.85),
      );
      const quadFar = QuadPoints(
        topLeft: NormPoint(0.50, 0.50),
        topRight: NormPoint(0.95, 0.50),
        bottomRight: NormPoint(0.95, 0.95),
        bottomLeft: NormPoint(0.50, 0.95),
      );

      final responses = <QuadPoints?>[
        quadA, // 1st blip -> stay null
        null, // dropped -> resets pending
        quadA, // 1st blip -> stay null
        quadFar, // jumped wildly -> stay null, restart pending on quadFar
        quadFar, // 2nd consistent detection -> surface quadFar
        null, // 1st miss -> still held
        null, // 2nd miss (maxMissedFramesBeforeClear = 2) -> cleared!
      ];
      var idx = 0;

      final detector = EdgeDetector(
        detectorOverride: (
          bytes, {
          int? width,
          int? height,
          int? rowStride,
          ImageBufferFormat format = ImageBufferFormat.encoded,
        }) async => responses[idx++],
      );

      final dummy = Uint8List(64 * 64);
      Future<QuadPoints?> step() => detector.processLumaFrame(
        lumaBytes: dummy,
        width: 64,
        height: 64,
        rowStride: 64,
      );

      expect(await step(), isNull); // isolated blip #1
      expect(await step(), isNull); // cleared pending
      expect(await step(), isNull); // blip #2
      expect(await step(), isNull); // jumped -> still null
      final surfaced = await step(); // 2nd consistent quadFar -> surfaced!
      expect(surfaced, isNotNull);
      expect(_cornerDist(surfaced!.topLeft, quadFar.topLeft), lessThan(0.01));

      expect(await step(), isNotNull); // 1st miss
      expect(await step(), isNull); // 2nd miss clears promptly
    });
  });

  group('detectDocumentQuad real-page accuracy', () {
    test('detects light page on darker textured desk accurately', () async {
      const w = 360;
      const h = 480;
      final scene = img.Image(width: w, height: h, numChannels: 3);
      _drawTexturedDesk(scene, base: 70);

      // Draw light paper sheet covering (0.15..0.85, 0.14..0.86)
      const tl = NormPoint(0.15, 0.14);
      const tr = NormPoint(0.85, 0.14);
      const br = NormPoint(0.85, 0.86);
      const bl = NormPoint(0.15, 0.86);
      img.fillPolygon(
        scene,
        vertices: [
          img.Point((w * tl.x).round(), (h * tl.y).round()),
          img.Point((w * tr.x).round(), (h * tr.y).round()),
          img.Point((w * br.x).round(), (h * br.y).round()),
          img.Point((w * bl.x).round(), (h * bl.y).round()),
        ],
        color: img.ColorRgb8(236, 236, 232),
      );

      final quad = await detectDocumentQuad(
        _imageToLumaY8(scene),
        width: w,
        height: h,
        rowStride: w,
        format: ImageBufferFormat.lumaY8,
        useIsolate: false,
      );

      expect(quad, isNotNull);
      expect(quad!.isFullFrame, isFalse);
      expect(_cornerDist(quad.topLeft, tl), lessThan(0.05));
      expect(_cornerDist(quad.topRight, tr), lessThan(0.05));
      expect(_cornerDist(quad.bottomRight, br), lessThan(0.05));
      expect(_cornerDist(quad.bottomLeft, bl), lessThan(0.05));
    });

    test('detects outer boundary of printed/lined paper with dark horizontal lines and text blocks', () async {
      const w = 360;
      const h = 480;
      final scene = img.Image(width: w, height: h, numChannels: 3);
      _drawTexturedDesk(scene, base: 75);

      const tl = NormPoint(0.14, 0.12);
      const tr = NormPoint(0.86, 0.13);
      const br = NormPoint(0.85, 0.88);
      const bl = NormPoint(0.13, 0.87);
      img.fillPolygon(
        scene,
        vertices: [
          img.Point((w * tl.x).round(), (h * tl.y).round()),
          img.Point((w * tr.x).round(), (h * tr.y).round()),
          img.Point((w * br.x).round(), (h * br.y).round()),
          img.Point((w * bl.x).round(), (h * bl.y).round()),
        ],
        color: img.ColorRgb8(240, 240, 238),
      );

      // Dense dark ruled horizontal lines & printed text blocks inside the page.
      for (var i = 0; i < 14; i++) {
        final y = (h * (0.20 + i * 0.045)).round();
        img.fillRect(
          scene,
          x1: (w * 0.18).round(),
          y1: y,
          x2: (w * 0.81).round(),
          y2: y + 3,
          color: img.ColorRgb8(25, 25, 28),
        );
        if (i % 2 == 0) {
          img.fillRect(
            scene,
            x1: (w * 0.22).round(),
            y1: y + 6,
            x2: (w * 0.72).round(),
            y2: y + 11,
            color: img.ColorRgb8(35, 35, 40),
          );
        }
      }

      final quad = await detectDocumentQuad(
        _imageToLumaY8(scene),
        width: w,
        height: h,
        rowStride: w,
        format: ImageBufferFormat.lumaY8,
        useIsolate: false,
      );

      expect(quad, isNotNull);
      expect(quad!.isFullFrame, isFalse);
      expect(_cornerDist(quad.topLeft, tl), lessThan(0.06));
      expect(_cornerDist(quad.topRight, tr), lessThan(0.06));
      expect(_cornerDist(quad.bottomRight, br), lessThan(0.06));
      expect(_cornerDist(quad.bottomLeft, bl), lessThan(0.06));
    });

    test(
      'detects perspective-skewed and rotated page under non-uniform lighting',
      () async {
        const w = 400;
        const h = 300;
        final scene = img.Image(width: w, height: h, numChannels: 3);

        // Non-uniform desk lighting gradient from left to right.
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final bg = (45 + (x / w) * 55).round();
            scene.setPixelRgb(x, y, bg, bg, bg + 4);
          }
        }

        const tl = NormPoint(0.24, 0.12);
        const tr = NormPoint(0.82, 0.22);
        const br = NormPoint(0.72, 0.88);
        const bl = NormPoint(0.14, 0.72);
        img.fillPolygon(
          scene,
          vertices: [
            img.Point((w * tl.x).round(), (h * tl.y).round()),
            img.Point((w * tr.x).round(), (h * tr.y).round()),
            img.Point((w * br.x).round(), (h * br.y).round()),
            img.Point((w * bl.x).round(), (h * bl.y).round()),
          ],
          color: img.ColorRgb8(230, 232, 235),
        );

        final quad = await detectDocumentQuad(
          _imageToLumaY8(scene),
          width: w,
          height: h,
          rowStride: w,
          format: ImageBufferFormat.lumaY8,
          useIsolate: false,
        );

        expect(quad, isNotNull);
        expect(quad!.isFullFrame, isFalse);
        expect(_cornerDist(quad.topLeft, tl), lessThan(0.06));
        expect(_cornerDist(quad.topRight, tr), lessThan(0.06));
        expect(_cornerDist(quad.bottomRight, br), lessThan(0.06));
        expect(_cornerDist(quad.bottomLeft, bl), lessThan(0.06));
      },
    );
  });
}
