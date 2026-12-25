import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/enhancement_params.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_pipeline_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  img.Image buildSkewedQuadScene({int width = 400, int height = 300}) {
    final image = img.Image(width: width, height: height, numChannels: 3);
    img.fill(image, color: img.ColorRgb8(20, 24, 30));

    final polygon = [
      img.Point((width * 0.18).round(), (height * 0.14).round()),
      img.Point((width * 0.84).round(), (height * 0.20).round()),
      img.Point((width * 0.78).round(), (height * 0.88).round()),
      img.Point((width * 0.12).round(), (height * 0.80).round()),
    ];
    img.fillPolygon(
      image,
      vertices: polygon,
      color: img.ColorRgb8(242, 244, 246),
    );
    // Add dark interior ink bars simulating text lines.
    for (var row = 0; row < 4; row++) {
      final y1 = (height * (0.32 + row * 0.10)).round();
      img.fillRect(
        image,
        x1: (width * 0.28).round(),
        y1: y1,
        x2: (width * 0.68).round(),
        y2: y1 + 4,
        color: img.ColorRgb8(30, 35, 40),
      );
    }
    return image;
  }

  double dist(NormPoint a, NormPoint b) =>
      math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  group('detectDocumentQuad', () {
    test('detects skewed white quad from encoded PNG and JPEG', () async {
      final scene = buildSkewedQuadScene();
      final pngBytes = Uint8List.fromList(img.encodePng(scene));
      final jpgBytes = Uint8List.fromList(img.encodeJpg(scene, quality: 92));

      for (final bytes in [pngBytes, jpgBytes]) {
        final quad = await detectDocumentQuad(
          bytes,
          format: ImageBufferFormat.encoded,
        );
        expect(quad, isNotNull);
        expect(
          dist(quad!.topLeft, const NormPoint(0.18, 0.14)),
          lessThan(0.06),
        );
        expect(
          dist(quad.topRight, const NormPoint(0.84, 0.20)),
          lessThan(0.06),
        );
        expect(
          dist(quad.bottomRight, const NormPoint(0.78, 0.88)),
          lessThan(0.06),
        );
        expect(
          dist(quad.bottomLeft, const NormPoint(0.12, 0.80)),
          lessThan(0.06),
        );
      }
    });

    test('detects skewed quad from lumaY8 with rowStride > width', () async {
      const w = 320;
      const h = 240;
      const stride = 352; // 32 bytes padding per row
      final scene = buildSkewedQuadScene(width: w, height: h);
      final yBytes = Uint8List(stride * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final px = scene.getPixel(x, y);
          yBytes[y * stride + x] = (0.299 * px.r + 0.587 * px.g + 0.114 * px.b)
              .round();
        }
        // Fill padding bytes with noise to ensure stride is respected.
        for (var x = w; x < stride; x++) {
          yBytes[y * stride + x] = 255;
        }
      }

      final quad = await detectDocumentQuad(
        yBytes,
        width: w,
        height: h,
        rowStride: stride,
        format: ImageBufferFormat.lumaY8,
      );
      expect(quad, isNotNull);
      expect(dist(quad!.topLeft, const NormPoint(0.18, 0.14)), lessThan(0.06));
      expect(
        dist(quad.bottomRight, const NormPoint(0.78, 0.88)),
        lessThan(0.06),
      );
    });

    test('detects skewed quad from rgba8888 buffer', () async {
      const w = 300;
      const h = 220;
      const stride = w * 4 + 16;
      final scene = buildSkewedQuadScene(width: w, height: h);
      final rgba = Uint8List(stride * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final px = scene.getPixel(x, y);
          final idx = y * stride + x * 4;
          rgba[idx] = px.r.toInt();
          rgba[idx + 1] = px.g.toInt();
          rgba[idx + 2] = px.b.toInt();
          rgba[idx + 3] = 255;
        }
      }

      final quad = await detectDocumentQuad(
        rgba,
        width: w,
        height: h,
        rowStride: stride,
        format: ImageBufferFormat.rgba8888,
      );
      expect(quad, isNotNull);
      expect(dist(quad!.topRight, const NormPoint(0.84, 0.20)), lessThan(0.06));
    });

    test(
      'rowStride: 0 falls back to packed stride for lumaY8 and rgba8888',
      () async {
        const w = 240;
        const h = 180;
        final scene = buildSkewedQuadScene(width: w, height: h);
        final packedY = Uint8List(w * h);
        final packedRgba = Uint8List(w * h * 4);
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final px = scene.getPixel(x, y);
            packedY[y * w + x] = (0.299 * px.r + 0.587 * px.g + 0.114 * px.b)
                .round();
            final idx = (y * w + x) * 4;
            packedRgba[idx] = px.r.toInt();
            packedRgba[idx + 1] = px.g.toInt();
            packedRgba[idx + 2] = px.b.toInt();
            packedRgba[idx + 3] = 255;
          }
        }

        final qY = await detectDocumentQuad(
          packedY,
          width: w,
          height: h,
          rowStride: 0,
          format: ImageBufferFormat.lumaY8,
        );
        final qRgba = await detectDocumentQuad(
          packedRgba,
          width: w,
          height: h,
          rowStride: 0,
          format: ImageBufferFormat.rgba8888,
        );
        expect(qY, isNotNull);
        expect(qRgba, isNotNull);
        expect(dist(qY!.topLeft, const NormPoint(0.18, 0.14)), lessThan(0.06));
        expect(
          dist(qRgba!.topLeft, const NormPoint(0.18, 0.14)),
          lessThan(0.06),
        );
      },
    );

    test('returns null for blank frame or tiny <12% quad', () async {
      final blank = img.Image(width: 240, height: 180, numChannels: 3);
      img.fill(blank, color: img.ColorRgb8(40, 45, 50));
      expect(
        await detectDocumentQuad(Uint8List.fromList(img.encodePng(blank))),
        isNull,
      );

      final tiny = img.Image(width: 300, height: 300, numChannels: 3);
      img.fill(tiny, color: img.ColorRgb8(15, 15, 20));
      // 40x40 = 1600 / 90000 = 1.7% < 12%
      img.fillRect(
        tiny,
        x1: 130,
        y1: 130,
        x2: 170,
        y2: 170,
        color: img.ColorRgb8(245, 245, 245),
      );
      expect(
        await detectDocumentQuad(Uint8List.fromList(img.encodePng(tiny))),
        isNull,
      );
    });
  });

  group('processPageInIsolate', () {
    test(
      'warps perspective quad, rotates, downscales, and writes atomically',
      () async {
        final scene = buildSkewedQuadScene(width: 600, height: 450);
        final srcPath = p.join(tempDir.path, 'src.png');
        final outPath = p.join(tempDir.path, 'out', 'proc.jpg');
        final thumbPath = p.join(tempDir.path, 'out', 'thumb.jpg');
        await File(srcPath).writeAsBytes(img.encodePng(scene));

        const quad = QuadPoints(
          topLeft: NormPoint(0.18, 0.14),
          topRight: NormPoint(0.84, 0.20),
          bottomRight: NormPoint(0.78, 0.88),
          bottomLeft: NormPoint(0.12, 0.80),
        );

        final result = await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: srcPath,
            outputPath: outPath,
            thumbPath: thumbPath,
            params: const EnhancementParams(
              filter: FilterPreset.original,
              autoDeskew: false,
              shadowRemoval: false,
              rotationQuarterTurns: 0,
              cropQuad: quad,
            ),
            maxOutputDim: 320,
            jpegQuality: 90,
          ),
        );

        expect(File(outPath).existsSync(), isTrue);
        expect(File(thumbPath).existsSync(), isTrue);
        expect(result.byteSize, greaterThan(0));
        expect(math.max(result.width, result.height), lessThanOrEqualTo(320));

        // Verify no leftover .tmp files
        final outDirFiles = Directory(p.join(tempDir.path, 'out')).listSync();
        expect(outDirFiles.where((e) => e.path.contains('.tmp.')), isEmpty);

        // Corners of warped output should now be light paper (no dark border!).
        final outImg = img.decodeJpg(await File(outPath).readAsBytes())!;
        final tl = outImg.getPixel(4, 4);
        final br = outImg.getPixel(outImg.width - 5, outImg.height - 5);
        expect(tl.r, greaterThan(180));
        expect(br.r, greaterThan(180));

        final thumbImg = img.decodeJpg(await File(thumbPath).readAsBytes())!;
        expect(thumbImg.width, lessThanOrEqualTo(300));

        // Also verify rotationQuarterTurns: 1 swaps landscape dimensions to portrait.
        final rotPath = p.join(tempDir.path, 'out', 'rot.jpg');
        final rotThumbPath = p.join(tempDir.path, 'out', 'rot_t.jpg');
        final rotResult = await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: srcPath,
            outputPath: rotPath,
            thumbPath: rotThumbPath,
            params: const EnhancementParams(
              filter: FilterPreset.original,
              autoDeskew: false,
              shadowRemoval: false,
              rotationQuarterTurns: 1,
            ),
            maxOutputDim: 0,
          ),
        );
        expect(rotResult.width, 450);
        expect(rotResult.height, 600);
      },
    );

    test('applies all 5 FilterPresets cleanly', () async {
      // Synthetic colorful document with red stamp, dark text, off-white paper.
      final doc = img.Image(width: 240, height: 320, numChannels: 3);
      img.fill(doc, color: img.ColorRgb8(215, 212, 205));
      img.fillRect(
        doc,
        x1: 30,
        y1: 50,
        x2: 200,
        y2: 64,
        color: img.ColorRgb8(25, 28, 32),
      );
      img.fillRect(
        doc,
        x1: 40,
        y1: 120,
        x2: 120,
        y2: 180,
        color: img.ColorRgb8(200, 40, 40),
      );
      final srcPath = p.join(tempDir.path, 'filter_src.png');
      await File(srcPath).writeAsBytes(img.encodePng(doc));

      for (final preset in FilterPreset.values) {
        final outPath = p.join(tempDir.path, '${preset.name}.jpg');
        final thumbPath = p.join(tempDir.path, '${preset.name}_t.jpg');
        await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: srcPath,
            outputPath: outPath,
            thumbPath: thumbPath,
            params: EnhancementParams(
              filter: preset,
              autoDeskew: false,
              shadowRemoval: false,
            ),
            maxOutputDim: 0,
            jpegQuality: 95,
          ),
        );
        final out = img.decodeJpg(await File(outPath).readAsBytes())!;
        final paperPx = out.getPixel(10, 10);
        final inkPx = out.getPixel(100, 57);
        final stampPx = out.getPixel(80, 150);

        switch (preset) {
          case FilterPreset.original:
            expect(stampPx.r - stampPx.b, greaterThan(100));
          case FilterPreset.grayscale:
            expect((stampPx.r - stampPx.g).abs(), lessThanOrEqualTo(6));
            expect((stampPx.g - stampPx.b).abs(), lessThanOrEqualTo(6));
          case FilterPreset.bw:
            expect(paperPx.r, greaterThan(220));
            expect(inkPx.r, lessThan(45));
          case FilterPreset.color:
            expect(stampPx.r - stampPx.b, greaterThan(110));
            expect(paperPx.r, greaterThan(220));
          case FilterPreset.magic:
            expect(paperPx.r, greaterThan(235));
            expect(inkPx.r, lessThan(60));
          case FilterPreset.whiteboard:
            expect(paperPx.r, greaterThan(235));
            expect(stampPx.r - stampPx.b, greaterThan(100));
          case FilterPreset.noShadow:
          case FilterPreset.vivid:
            expect(paperPx.r, greaterThan(220));
            expect(stampPx.r - stampPx.b, greaterThan(90));
          case FilterPreset.sharpText:
            expect(paperPx.r, greaterThan(225));
            expect(inkPx.r, lessThan(70));
        }
      }
    });

    test('shadowRemoval normalizes uneven lighting gradient', () async {
      final shadowed = img.Image(width: 240, height: 180, numChannels: 3);
      for (var y = 0; y < shadowed.height; y++) {
        for (var x = 0; x < shadowed.width; x++) {
          final paper = (235 - (x / shadowed.width) * 135).round();
          shadowed.setPixelRgb(x, y, paper, paper, paper);
        }
      }
      img.fillRect(
        shadowed,
        x1: 30,
        y1: 80,
        x2: 210,
        y2: 88,
        color: img.ColorRgb8(20, 20, 20),
      );
      final srcPath = p.join(tempDir.path, 'shadow.png');
      final outPath = p.join(tempDir.path, 'shadow_out.jpg');
      final thumbPath = p.join(tempDir.path, 'shadow_t.jpg');
      await File(srcPath).writeAsBytes(img.encodePng(shadowed));

      await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: srcPath,
          outputPath: outPath,
          thumbPath: thumbPath,
          params: const EnhancementParams(
            filter: FilterPreset.grayscale,
            autoDeskew: false,
            shadowRemoval: true,
          ),
        ),
      );

      final out = img.decodeJpg(await File(outPath).readAsBytes())!;
      final leftBg = out.getPixel(12, 20).r;
      final rightBg = out.getPixel(220, 20).r;
      expect(rightBg, greaterThan(200));
      expect((leftBg - rightBg).abs(), lessThan(35));
    });

    test(
      'applies autoDeskew, fineSkewDegrees, brightness, and contrast',
      () async {
        final doc = img.Image(width: 300, height: 240, numChannels: 3);
        img.fill(doc, color: img.ColorRgb8(180, 180, 180));
        // Draw tilted text lines (~6 degrees).
        const angleRad = 6.0 * math.pi / 180.0;
        for (var line = 0; line < 5; line++) {
          final yBase = 50 + line * 30;
          for (var x = 40; x < 260; x++) {
            final y = (yBase + (x - 150) * math.tan(angleRad)).round();
            if (y >= 2 && y < 238) {
              for (var dy = -1; dy <= 1; dy++) {
                doc.setPixelRgb(x, y + dy, 25, 25, 25);
              }
            }
          }
        }

        final srcPath = p.join(tempDir.path, 'skew.png');
        final outPath = p.join(tempDir.path, 'skew_out.jpg');
        final thumbPath = p.join(tempDir.path, 'skew_t.jpg');
        await File(srcPath).writeAsBytes(img.encodePng(doc));

        await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: srcPath,
            outputPath: outPath,
            thumbPath: thumbPath,
            params: const EnhancementParams(
              filter: FilterPreset.grayscale,
              autoDeskew: true,
              shadowRemoval: false,
              brightness: 0.25,
              contrast: 1.4,
              fineSkewDegrees: 0.0,
            ),
          ),
        );

        final out = img.decodeJpg(await File(outPath).readAsBytes())!;
        // Contrast pivots on the paper level, so the grey paper only gains the
        // brightness offset (180 + 32).
        expect(out.getPixel(150, 10).r, greaterThan(205));

        // Verify +6 deg tilted lines were counter-rotated back to horizontal:
        // middle line centered at y=110 should have dark ink at same row on left & right.
        int minInkYAtX(int x) {
          var bestY = -1;
          num minLum = 999;
          for (var y = 90; y <= 130; y++) {
            final lum = out.getPixel(x, y).r;
            if (lum < minLum) {
              minLum = lum;
              bestY = y;
            }
          }
          return bestY;
        }

        final leftLineY = minInkYAtX(60);
        final rightLineY = minInkYAtX(240);
        expect((leftLineY - rightLineY).abs(), lessThanOrEqualTo(2));
        expect(out.getPixel(60, leftLineY).r, lessThan(80));
        expect(out.getPixel(240, rightLineY).r, lessThan(80));
      },
    );

    test(
      'blank white and faint bright pages stay white across all presets',
      () async {
        for (final bg in [255, 235]) {
          final blank = img.Image(width: 160, height: 200, numChannels: 3);
          img.fill(blank, color: img.ColorRgb8(bg, bg, bg));
          final srcPath = p.join(tempDir.path, 'blank_$bg.png');
          await File(srcPath).writeAsBytes(img.encodePng(blank));

          for (final preset in FilterPreset.values) {
            final outPath = p.join(
              tempDir.path,
              'blank_${bg}_${preset.name}.jpg',
            );
            final thumbPath = p.join(
              tempDir.path,
              'blank_${bg}_${preset.name}_t.jpg',
            );
            await processPageInIsolate(
              ProcessPageRequest(
                sourcePath: srcPath,
                outputPath: outPath,
                thumbPath: thumbPath,
                params: EnhancementParams(
                  filter: preset,
                  autoDeskew: false,
                  shadowRemoval: preset != FilterPreset.original,
                ),
              ),
            );
            final out = img.decodeJpg(await File(outPath).readAsBytes())!;
            final center = out.getPixel(80, 100);
            expect(
              center.r,
              greaterThanOrEqualTo(
                preset == FilterPreset.original ? bg - 2 : 240,
              ),
              reason: 'bg=$bg preset=${preset.name} turned dark (${center.r})',
            );
          }
        }
      },
      // Runs every preset twice; give slow CI machines room.
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
