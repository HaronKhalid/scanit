import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as pw_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/features/editor/pdf_manipulation_service.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';
import 'package:scanit/features/export/docx_export_service.dart';
import 'package:scanit/features/export/pdf_export_service.dart';
import 'package:scanit/features/reader/pdf_search_service.dart';
import 'package:xml/xml.dart';

Uint8List _solidJpeg({
  int width = 200,
  int height = 280,
  int r = 245,
  int g = 245,
  int b = 245,
}) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

PdfExportFontBundle _loadFonts() {
  final root = Directory.current.path;
  return PdfExportFontBundle(
    interRegularBytes: File(
      p.join(root, 'assets', 'fonts', 'Inter-Regular.ttf'),
    ).readAsBytesSync(),
    notoNaskhArabicBytes: File(
      p.join(root, 'assets', 'fonts', 'NotoNaskhArabic-Regular.ttf'),
    ).readAsBytesSync(),
  );
}

void main() {
  late Directory tempDir;
  late PdfExportFontBundle fonts;

  setUpAll(() {
    fonts = _loadFonts();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_challenger_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ImagePipeline boundary regressions', () {
    test(
      'tiny 1x1 and 16x16 images survive detect and all 5 filters',
      () async {
        for (final dim in [1, 16]) {
          final tiny = img.Image(width: dim, height: dim, numChannels: 3);
          img.fill(tiny, color: img.ColorRgb8(200, 180, 160));
          final png = Uint8List.fromList(img.encodePng(tiny));
          expect(await detectDocumentQuad(png), isNull);

          final srcPath = p.join(tempDir.path, 'tiny_$dim.png');
          await File(srcPath).writeAsBytes(png);
          for (final preset in FilterPreset.values) {
            final res = await processPageInIsolate(
              ProcessPageRequest(
                sourcePath: srcPath,
                outputPath: p.join(
                  tempDir.path,
                  'tiny_${dim}_${preset.name}.jpg',
                ),
                thumbPath: p.join(
                  tempDir.path,
                  'tiny_${dim}_${preset.name}_t.jpg',
                ),
                params: EnhancementParams(
                  filter: preset,
                  autoDeskew: true,
                  shadowRemoval: true,
                ),
              ),
            );
            expect(res.width, dim);
            expect(res.height, dim);
            expect(res.byteSize, greaterThan(0));
          }
        }
      },
    );

    test('solid blank white and faint pages stay bright under Color and Magic presets', () async {
      // Reproduces bug where white/near-white paper collapses to (0,0,0) black
      // because rHi = max(rLo + 16, p98) and whitePt = max(blackPt + 32, p88).
      final white = img.Image(width: 200, height: 200, numChannels: 3);
      img.fill(white, color: img.ColorRgb8(255, 255, 255));
      final srcPath = p.join(tempDir.path, 'blank_white.png');
      await File(srcPath).writeAsBytes(img.encodePng(white));

      for (final preset in [FilterPreset.color, FilterPreset.magic]) {
        final outPath = p.join(tempDir.path, 'white_${preset.name}.jpg');
        await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: srcPath,
            outputPath: outPath,
            thumbPath: p.join(tempDir.path, 'white_${preset.name}_t.jpg'),
            params: EnhancementParams(
              filter: preset,
              autoDeskew: false,
              shadowRemoval: true,
            ),
          ),
        );
        final out = img.decodeJpg(await File(outPath).readAsBytes())!;
        final px = out.getPixel(100, 100);
        expect(
          px.r,
          greaterThan(200),
          reason: 'Blank white page must stay bright under ${preset.name}',
        );
      }
    });

    test('rowStride=0 in lumaY8 is treated as packed width stride', () async {
      const w = 320;
      const h = 240;
      final luma = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final inQuad = x >= 60 && x <= 260 && y >= 40 && y <= 200;
          luma[y * w + x] = inQuad ? 240 : 20;
        }
      }
      final quad = await detectDocumentQuad(
        luma,
        width: w,
        height: h,
        rowStride: 0,
        format: ImageBufferFormat.lumaY8,
      );
      expect(quad, isNotNull);
    });
  });

  group('Urdu BiDi, PDF rotation/CropBox, and DOCX regressions', () {
    test('shapeVisibleUrdu handles isolated Lam-Alef words like لاہور without RangeError', () {
      // Reproduces package:bidi Normalization._compose RangeError when
      // ArabicReshaper emits U+FEFB (isolated Lam-Alef ligature).
      expect(() => PdfExportService.shapeVisibleUrdu('لا'), returnsNormally);
      expect(() => PdfExportService.shapeVisibleUrdu('لاہور'), returnsNormally);
      expect(
        () => PdfManipulationService.shapeVisibleUrdu('لاہور گھر ٹماٹر'),
        returnsNormally,
      );
    });

    test('injectOcrLayerToPdfBytes respects page /Rotate for visual word coordinates', () async {
      // Reproduces mismatch where _injectOcrLayerInIsolate writes unrotated
      // coordinates on a 90-degree rotated PDF, shifting highlights to top-right.
      const pdfExport = PdfExportService();
      const pdfManip = PdfManipulationService();
      const pdfSearch = PdfSearchService();

      final base = pw.Document();
      base.addPage(
        pw.Page(
          pageFormat: const pw_pdf.PdfPageFormat(400, 600),
          build: (_) => pw.SizedBox.shrink(),
        ),
      );
      final basePath = p.join(tempDir.path, 'rot_base.pdf');
      await File(basePath).writeAsBytes(await base.save());

      final rot90Path = p.join(tempDir.path, 'rot_90.pdf');
      await pdfManip.reorderAndRotatePages(basePath, const [
        PageTransform(pageIndex: 0, quarterTurns: 1),
      ], rot90Path);

      const ocr = OcrPageResult(
        language: OcrLanguage.eng,
        fullText: 'TOPLEFT',
        words: [
          OcrWordBox(
            text: 'TOPLEFT',
            left: 0.05,
            top: 0.05,
            right: 0.20,
            bottom: 0.15,
            confidence: 99,
          ),
        ],
        durationMs: 10,
      );

      final injected = await pdfExport.injectOcrLayerToPdfBytes(
        sourcePdfBytes: await File(rot90Path).readAsBytes(),
        ocrByPageIndex: const {0: ocr},
        fonts: fonts,
      );

      final doc = pdoc.PdfDocument.open(injected);
      final matches = pdfSearch.searchPdfDocument(doc, 'TOPLEFT');
      expect(matches, hasLength(1));
      final box = matches.first.boxes.first;
      expect(box.left, lessThan(0.25));
      expect(box.top, lessThan(0.25));
    });

    test('searchable PDF preserves Extended Arabic-Indic digits ۱۲۳ in logical order', () async {
      // Reproduces reversal of Urdu digits "۱۲۳" -> "۳۲۱" in Tr 3 layer.
      const pdfExport = PdfExportService();
      const pdfSearch = PdfSearchService();
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final doc = ScanDocument(
        id: 'doc-ur-digits',
        title: 'Urdu Digits',
        sourceType: DocumentSourceType.scan,
        pageCount: 1,
        byteSize: 256,
        createdAt: now,
        updatedAt: now,
      );
      const page = ScanPage(
        id: 'p1',
        documentId: 'doc-ur-digits',
        pageIndex: 0,
        originalRelPath: 'o.jpg',
        processedRelPath: 'p.jpg',
        thumbnailRelPath: 't.jpg',
        width: 200,
        height: 280,
      );
      const ocr = OcrPageResult(
        language: OcrLanguage.urd,
        fullText: 'پاکستان ۱۲۳',
        words: [
          OcrWordBox(
            text: 'پاکستان',
            left: 0.55,
            top: 0.1,
            right: 0.85,
            bottom: 0.16,
            confidence: 95,
            isRtl: true,
          ),
          OcrWordBox(
            text: '۱۲۳',
            left: 0.2,
            top: 0.1,
            right: 0.4,
            bottom: 0.16,
            confidence: 95,
            isRtl: true,
          ),
        ],
        durationMs: 20,
      );

      final pdfBytes = await pdfExport.exportToBytes(
        document: doc,
        pages: const [page],
        fonts: fonts,
        ocrResults: const {'p1': ocr},
        pageImages: {'p1': _solidJpeg()},
      );

      final reopened = pdoc.PdfDocument.open(pdfBytes);
      expect(pdfSearch.searchPdfDocument(reopened, 'پاکستان'), hasLength(1));
      expect(pdfSearch.searchPdfDocument(reopened, '۱۲۳'), hasLength(1));
    });

    test(
      'CropBox + 90/180/270 rotation search transforms map accurately',
      () async {
        const pdfManip = PdfManipulationService();
        const pdfSearch = PdfSearchService();

        final cropPdf = pw.Document();
        cropPdf.addPage(
          pw.Page(
            pageFormat: const pw_pdf.PdfPageFormat(400, 400),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Stack(
              children: [
                pw.Positioned(
                  left: 140,
                  top: 140,
                  child: pw.Text(
                    'BOX',
                    style: const pw.TextStyle(fontSize: 20),
                  ),
                ),
              ],
            ),
          ),
        );
        final doc0 = pdoc.PdfDocument.open(await cropPdf.save());
        final upd = CosIncrementalUpdater(doc0.cos);
        doc0.page(0).dict['CropBox'] = CosArray([
          const CosInteger(100),
          const CosInteger(100),
          const CosInteger(300),
          const CosInteger(300),
        ]);
        upd.markChanged(doc0.page(0).dict);
        final c0Path = p.join(tempDir.path, 'crop_0.pdf');
        await File(c0Path).writeAsBytes(upd.save());

        for (final turns in [0, 1, 2, 3]) {
          final outPath = p.join(tempDir.path, 'crop_${turns * 90}.pdf');
          await pdfManip.reorderAndRotatePages(c0Path, [
            PageTransform(pageIndex: 0, quarterTurns: turns),
          ], outPath);
          final d = pdoc.PdfDocument.open(await File(outPath).readAsBytes());
          final m = pdfSearch.searchPdfDocument(d, 'BOX');
          expect(m, hasLength(1));
          final b = m.first.boxes.first;
          expect(b.left, inInclusiveRange(0.0, 1.0));
          expect(b.top, inInclusiveRange(0.0, 1.0));
          expect(b.width, greaterThan(0.05));
          expect(b.height, greaterThan(0.05));
        }
      },
    );

    test('DocxExportService escapes XML specials and sets bidi/rtl for mixed lines', () async {
      const docx = DocxExportService();
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final doc = ScanDocument(
        id: 'doc-xml',
        title: 'Title & <Special> "Quotes"',
        sourceType: DocumentSourceType.scan,
        pageCount: 1,
        byteSize: 512,
        createdAt: now,
        updatedAt: now,
      );
      const page = ScanPage(
        id: 'p1',
        documentId: 'doc-xml',
        pageIndex: 0,
        originalRelPath: 'o.jpg',
        processedRelPath: 'p.jpg',
        thumbnailRelPath: 't.jpg',
        width: 200,
        height: 280,
      );
      const specialText =
          'A & B <tag attr="1"> \'quoted\' ]]>\nپاکستان & "اسکین" <RTL>';

      final bytes = await docx.exportToBytes(
        document: doc,
        pages: const [page],
        ocrResults: const {
          'p1': OcrPageResult(
            language: OcrLanguage.engUrd,
            fullText: specialText,
            words: [],
            durationMs: 10,
          ),
        },
        pageImages: {'p1': _solidJpeg()},
      );

      final arc = ZipDecoder().decodeBytes(bytes);
      final docXml = utf8.decode(
        arc.findFile('word/document.xml')!.content as List<int>,
      );
      final parsed = XmlDocument.parse(docXml);
      final paras = parsed.findAllElements('w:p').toList();
      final enPara = paras.firstWhere((e) => e.innerText.contains('A & B'));
      expect(enPara.innerText, 'A & B <tag attr="1"> \'quoted\' ]]>');
      expect(enPara.findAllElements('w:bidi'), isEmpty);

      final urPara = paras.firstWhere((e) => e.innerText.contains('پاکستان'));
      expect(urPara.findAllElements('w:bidi'), isNotEmpty);
      expect(urPara.findAllElements('w:rtl'), isNotEmpty);
    });
  });

  group('VaultStorage security and concurrency regressions', () {
    test('rejects empty paths, root references, and backslash paths', () async {
      final vault = VaultStorage(rootDirOverride: tempDir);
      for (final bad in const [
        '',
        '/',
        '.',
        './',
        r'..\escape.txt',
        r'docs\..\..\escape.txt',
        r'docs\sub\file.txt',
        '../escape.txt',
      ]) {
        await expectLater(
          () => vault.resolveFile(bad),
          throwsArgumentError,
          reason: 'VaultStorage.resolveFile("$bad") must be rejected',
        );
      }
    });

    test('concurrent writeBytesAtomic to same path succeeds without temp collision', () async {
      final vault = VaultStorage(rootDirOverride: tempDir);
      final rel = vault.processedPageRelPath('d_conc', 'p1');
      await expectLater(
        Future.wait([
          for (var i = 0; i < 20; i++)
            vault.writeBytesAtomic(rel, Uint8List.fromList([i, i + 1, i + 2])),
        ]),
        completes,
      );
    });

    test('clearTempCache preserves originals, source.pdf, ocr JSON, and signatures', () async {
      final vault = VaultStorage(rootDirOverride: tempDir);
      final keep = [
        vault.originalPageRelPath('d1', 'p1'),
        vault.importedPdfRelPath('d2'),
        vault.pageOcrJsonRelPath('d1', 'p1'),
        vault.signatureRelPath('sig1'),
      ];
      for (final rel in keep) {
        await vault.writeBytesAtomic(rel, Uint8List.fromList([1, 2, 3]));
      }
      await vault.writeBytesAtomic(
        vault.tempRelPath('scratch.jpg'),
        Uint8List(32),
      );
      await vault.writeBytesAtomic('docs/d1/pages/stale.tmp.1', Uint8List(16));

      final reclaimed = await vault.clearTempCache();
      expect(reclaimed, 48);
      for (final rel in keep) {
        expect((await vault.resolveFile(rel)).existsSync(), isTrue);
      }
    });
  });
}
