import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as pw_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:pdf_graphics/pdf_graphics.dart' as pg;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/editor/pdf_manipulation_service.dart';

Future<File> _createSyntheticPdf(String path, List<String> pageLabels) async {
  final doc = pw.Document();
  for (final label in pageLabels) {
    doc.addPage(
      pw.Page(
        pageFormat: pw_pdf.PdfPageFormat.a4,
        build: (_) => pw.Center(
          child: pw.Text(label, style: const pw.TextStyle(fontSize: 24)),
        ),
      ),
    );
  }
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(await doc.save(), flush: true);
  return file;
}

Uint8List _createTransparentSignaturePng({int width = 140, int height = 48}) {
  final img = im.Image(width: width, height: height, numChannels: 4);
  im.fill(img, color: im.ColorRgba8(0, 0, 0, 0));
  im.drawLine(
    img,
    x1: 12,
    y1: 24,
    x2: 128,
    y2: 24,
    color: im.ColorRgba8(11, 107, 99, 255),
    thickness: 4,
  );
  return Uint8List.fromList(im.encodePng(img));
}

void main() {
  late Directory tempDir;
  late PdfManipulationService service;
  late Uint8List latinFontBytes;
  late Uint8List urduFontBytes;

  setUpAll(() {
    final root = Directory.current.path;
    latinFontBytes = File(p.join(root, 'assets', 'fonts', 'Inter-Regular.ttf'))
        .readAsBytesSync();
    urduFontBytes = File(
      p.join(root, 'assets', 'fonts', 'NotoNaskhArabic-Regular.ttf'),
    ).readAsBytesSync();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_editor_svc_test_');
    service = const PdfManipulationService();
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('PdfManipulationService', () {
    test('splitPdf splits 3-page PDF by 1-based ranges', () async {
      final src = await _createSyntheticPdf(
        p.join(tempDir.path, 'three_pages.pdf'),
        const ['Page Alpha', 'Page Beta', 'Page Gamma'],
      );
      final outDir = p.join(tempDir.path, 'splits');

      final parts = await service.splitPdf(src.path, const [
        [1, 2],
        [3],
      ], outDir);

      expect(parts, hasLength(2));
      final doc1 = pdoc.PdfDocument.open(await parts[0].readAsBytes());
      final doc2 = pdoc.PdfDocument.open(await parts[1].readAsBytes());
      expect(doc1.pageCount, 2);
      expect(doc2.pageCount, 1);

      expect(pg.PdfTextExtractor.extract(doc1, 0).text, contains('Alpha'));
      expect(pg.PdfTextExtractor.extract(doc1, 1).text, contains('Beta'));
      expect(pg.PdfTextExtractor.extract(doc2, 0).text, contains('Gamma'));
    });

    test('mergePdfs combines page counts and preserves page order', () async {
      final pdfA = await _createSyntheticPdf(
        p.join(tempDir.path, 'a.pdf'),
        const ['First A', 'Second A', 'Third A'],
      );
      final pdfB = await _createSyntheticPdf(
        p.join(tempDir.path, 'b.pdf'),
        const ['First B', 'Second B'],
      );
      final mergedPath = p.join(tempDir.path, 'merged.pdf');

      final mergedFile = await service.mergePdfs([
        pdfA.path,
        pdfB.path,
      ], mergedPath);

      final merged = pdoc.PdfDocument.open(await mergedFile.readAsBytes());
      expect(merged.pageCount, 5);
      expect(pg.PdfTextExtractor.extract(merged, 0).text, contains('First A'));
      expect(pg.PdfTextExtractor.extract(merged, 3).text, contains('First B'));
      expect(pg.PdfTextExtractor.extract(merged, 4).text, contains('Second B'));
    });

    test(
      'reorderAndRotatePages updates page order, deletion, and rotation',
      () async {
        final src = await _createSyntheticPdf(
          p.join(tempDir.path, 'reorder_src.pdf'),
          const ['Page One', 'Page Two', 'Page Three'],
        );
        final outPath = p.join(tempDir.path, 'reordered.pdf');

        final result = await service.reorderAndRotatePages(src.path, const [
          PageTransform(pageIndex: 2, quarterTurns: 1),
          PageTransform(pageIndex: 0, quarterTurns: 2),
        ], outPath);

        final doc = pdoc.PdfDocument.open(await result.readAsBytes());
        expect(doc.pageCount, 2);
        expect(doc.page(0).rotation, 90);
        expect(doc.page(1).rotation, 180);
        expect(
          pg.PdfTextExtractor.extract(doc, 0).text,
          contains('Page Three'),
        );
        expect(pg.PdfTextExtractor.extract(doc, 1).text, contains('Page One'));
      },
    );

    test('applyAnnotationsAndWatermark embeds highlights, ink, EN+UR text, shapes, PNG signature, and watermark', () async {
      final src = await _createSyntheticPdf(
        p.join(tempDir.path, 'ann_src.pdf'),
        const ['Base Page 1', 'Base Page 2'],
      );
      final outPath = p.join(tempDir.path, 'annotated.pdf');
      final sigPng = _createTransparentSignaturePng();

      final annotations = <int, List<PageAnnotation>>{
        0: const [
          HighlightAnnotation(
            id: 'h1',
            rects: [NormRect(left: 0.1, top: 0.12, right: 0.5, bottom: 0.18)],
            colorHex: 0xFFFACC15,
            opacity: 0.4,
          ),
          InkAnnotation(
            id: 'i1',
            strokes: [
              InkStroke([NormPoint(0.1, 0.25), NormPoint(0.35, 0.30)]),
            ],
            colorHex: 0xFF0B6B63,
            strokeWidth: 3.0,
          ),
          TextAnnotation(
            id: 't_en',
            text: 'Approved Note',
            x: 0.12,
            y: 0.40,
            fontSize: 16,
            colorHex: 0xFF0F172A,
          ),
          TextAnnotation(
            id: 't_ur',
            text: 'تصدیق شدہ',
            x: 0.45,
            y: 0.45,
            fontSize: 18,
            colorHex: 0xFF0F172A,
            isRtl: true,
          ),
          ShapeAnnotation(
            id: 's1',
            shapeType: AnnotationShapeType.rectangle,
            rect: NormRect(left: 0.1, top: 0.55, right: 0.35, bottom: 0.65),
            colorHex: 0xFF1D4ED8,
          ),
          ShapeAnnotation(
            id: 's2',
            shapeType: AnnotationShapeType.arrow,
            rect: NormRect(left: 0.45, top: 0.55, right: 0.75, bottom: 0.65),
            colorHex: 0xFFB91C1C,
          ),
          SignatureAnnotation(
            id: 'sig1',
            signatureAssetId: 'sig-asset-1',
            rect: NormRect(left: 0.6, top: 0.75, right: 0.88, bottom: 0.86),
          ),
        ],
      };

      const watermark = WatermarkConfig(
        enabled: true,
        text: 'CONFIDENTIAL',
        opacity: 0.25,
        angleDegrees: -30,
        fontSize: 36,
        tiled: true,
        colorHex: 0xFF334155,
      );

      final outFile = await service.applyAnnotationsAndWatermark(
        src.path,
        annotations,
        watermark,
        {'sig-asset-1': sigPng},
        outPath,
        latinFontBytes: latinFontBytes,
        urduFontBytes: urduFontBytes,
      );

      final outBytes = await outFile.readAsBytes();
      final doc = pdoc.PdfDocument.open(outBytes);
      expect(doc.pageCount, 2);

      final page0Text = pg.PdfTextExtractor.extract(doc, 0).text;
      final page1Text = pg.PdfTextExtractor.extract(doc, 1).text;
      expect(page0Text, contains('Approved Note'));
      expect(page0Text, contains('CONFIDENTIAL'));
      expect(page1Text, contains('CONFIDENTIAL'));

      // Verify Type0 embedded fonts, ExtGState, and XObject (signature PNG)
      final res0 = doc.page(0).resources;
      expect(doc.cos.resolve(res0['ExtGState']), isA<CosDictionary>());
      expect(doc.cos.resolve(res0['XObject']), isA<CosDictionary>());
      final xobjs = doc.cos.resolve(res0['XObject']) as CosDictionary;
      expect(xobjs.entries.keys, isNotEmpty);

      // Verify /ActualText logical Urdu codepoints exist in content stream
      final rawPdfAscii = String.fromCharCodes(outBytes);
      expect(rawPdfAscii, contains('/ActualText'));
      expect(rawPdfAscii, contains('062a0635062f06cc0642'));
    });

    test('applyAnnotationsAndWatermark embeds Urdu watermark with PdfEmbeddedFont + ActualText', () async {
      final src = await _createSyntheticPdf(
        p.join(tempDir.path, 'ur_wm_src.pdf'),
        const ['Document Body'],
      );
      final outPath = p.join(tempDir.path, 'ur_wm_out.pdf');

      const urduWatermark = WatermarkConfig(
        enabled: true,
        text: 'خفیہ دستاویز',
        opacity: 0.3,
        angleDegrees: -25,
        fontSize: 32,
        tiled: false,
        colorHex: 0xFF0B6B63,
      );

      final outFile = await service.applyAnnotationsAndWatermark(
        src.path,
        const {},
        urduWatermark,
        const {},
        outPath,
        latinFontBytes: latinFontBytes,
        urduFontBytes: urduFontBytes,
      );

      final outBytes = await outFile.readAsBytes();
      final doc = pdoc.PdfDocument.open(outBytes);
      expect(doc.pageCount, 1);
      final rawPdf = String.fromCharCodes(outBytes);
      expect(rawPdf, contains('/ActualText'));
      expect(rawPdf, contains('062e064106cc06c1'));
    });

    test('shapeVisibleUrdu and applyAnnotationsAndWatermark handle Lam-Alef ligatures without crashing', () async {
      const samples = ['لا', 'لاہور', 'لاہور گھر ٹماٹر', 'پاکستان 2026'];
      for (final text in samples) {
        final shaped = PdfManipulationService.shapeVisibleUrdu(text);
        expect(shaped, isNotEmpty);
      }

      final src = await _createSyntheticPdf(
        p.join(tempDir.path, 'lam_alef_src.pdf'),
        const ['Lam-Alef Base'],
      );
      final outPath = p.join(tempDir.path, 'lam_alef_out.pdf');

      final annotations = <int, List<PageAnnotation>>{
        0: [
          for (var i = 0; i < samples.length; i++)
            TextAnnotation(
              id: 'ur_$i',
              text: samples[i],
              x: 0.2,
              y: 0.2 + i * 0.1,
              fontSize: 16,
              colorHex: 0xFF0F172A,
              isRtl: true,
            ),
        ],
      };

      const wm = WatermarkConfig(
        enabled: true,
        text: 'لاہور گھر ٹماٹر',
        opacity: 0.25,
        angleDegrees: -20,
        fontSize: 28,
      );

      final outFile = await service.applyAnnotationsAndWatermark(
        src.path,
        annotations,
        wm,
        const {},
        outPath,
        latinFontBytes: latinFontBytes,
        urduFontBytes: urduFontBytes,
      );
      final outBytes = await outFile.readAsBytes();
      final doc = pdoc.PdfDocument.open(outBytes);
      expect(doc.pageCount, 1);
      final rawPdf = String.fromCharCodes(outBytes);
      // Logical UTF-16BE codepoints for 'لا' (0644 0627) in /ActualText
      expect(rawPdf, contains('06440627'));
    });
  });
}
