import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:pdf_graphics/pdf_graphics.dart' as pg;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/editor/pdf_manipulation_service.dart';
import 'package:scanit/features/export/pdf_export_service.dart';
import 'package:scanit/features/reader/pdf_search_service.dart';

Uint8List _makeSyntheticJpeg({int width = 200, int height = 280}) {
  final img = im.Image(width: width, height: height);
  im.fill(img, color: im.ColorRgb8(245, 245, 245));
  return Uint8List.fromList(im.encodeJpg(img, quality: 80));
}

Uint8List _makeSyntheticPng({int width = 120, int height = 40}) {
  final img = im.Image(width: width, height: height, numChannels: 4);
  im.fill(img, color: im.ColorRgba8(0, 0, 0, 0));
  im.drawLine(
    img,
    x1: 10,
    y1: 20,
    x2: 110,
    y2: 20,
    color: im.ColorRgba8(15, 23, 42, 255),
    thickness: 3,
  );
  return Uint8List.fromList(im.encodePng(img));
}

PdfExportFontBundle _loadFontsFromDisk() {
  final root = Directory.current.path;
  final interPath = p.join(root, 'assets', 'fonts', 'Inter-Regular.ttf');
  final notoPath = p.join(
    root,
    'assets',
    'fonts',
    'NotoNaskhArabic-Regular.ttf',
  );
  return PdfExportFontBundle(
    interRegularBytes: File(interPath).readAsBytesSync(),
    notoNaskhArabicBytes: File(notoPath).readAsBytesSync(),
  );
}

void main() {
  late PdfExportFontBundle fonts;
  late PdfExportService service;

  setUpAll(() {
    fonts = _loadFontsFromDisk();
    service = const PdfExportService();
  });

  group('PdfExportService', () {
    test(
      'creates valid searchable PDF with English and Urdu logical text',
      () async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final doc = ScanDocument(
          id: 'doc-1',
          title: 'Bilingual Invoice',
          sourceType: DocumentSourceType.scan,
          pageCount: 1,
          byteSize: 1024,
          createdAt: now,
          updatedAt: now,
        );

        final jpeg = _makeSyntheticJpeg();
        final sigPng = _makeSyntheticPng();
        final annotations = <PageAnnotation>[
          const HighlightAnnotation(
            id: 'h1',
            rects: [NormRect(left: 0.1, top: 0.1, right: 0.5, bottom: 0.16)],
            colorHex: 0xFFFACC15,
          ),
          const InkAnnotation(
            id: 'i1',
            strokes: [
              InkStroke([NormPoint(0.1, 0.2), NormPoint(0.3, 0.25)]),
            ],
            colorHex: 0xFF0B6B63,
            strokeWidth: 2.5,
          ),
          const TextAnnotation(
            id: 't1',
            text: 'Verified',
            x: 0.1,
            y: 0.3,
            colorHex: 0xFF0F172A,
          ),
          const TextAnnotation(
            id: 't2',
            text: 'تصدیق شدہ',
            x: 0.5,
            y: 0.35,
            colorHex: 0xFF0F172A,
            isRtl: true,
          ),
          const ShapeAnnotation(
            id: 's1',
            shapeType: AnnotationShapeType.rectangle,
            rect: NormRect(left: 0.1, top: 0.4, right: 0.4, bottom: 0.5),
            colorHex: 0xFF1D4ED8,
          ),
          const ShapeAnnotation(
            id: 's2',
            shapeType: AnnotationShapeType.arrow,
            rect: NormRect(left: 0.5, top: 0.4, right: 0.8, bottom: 0.5),
            colorHex: 0xFFB91C1C,
          ),
          const SignatureAnnotation(
            id: 'sig1',
            signatureAssetId: 'sig-asset-1',
            rect: NormRect(left: 0.6, top: 0.75, right: 0.9, bottom: 0.88),
          ),
        ];

        final page = ScanPage(
          id: 'page-1',
          documentId: 'doc-1',
          pageIndex: 0,
          originalRelPath: 'docs/doc-1/pages/page-1_orig.jpg',
          processedRelPath: 'docs/doc-1/pages/page-1_proc.jpg',
          thumbnailRelPath: 'docs/doc-1/pages/page-1_thumb.jpg',
          width: 200,
          height: 280,
          annotationsJson: PageAnnotation.listToJsonString(annotations),
        );

        const ocr = OcrPageResult(
          language: OcrLanguage.engUrd,
          fullText: 'Invoice 2026\nسلام پاکستان',
          words: [
            OcrWordBox(
              text: 'Invoice',
              left: 0.1,
              top: 0.1,
              right: 0.3,
              bottom: 0.15,
              confidence: 96,
            ),
            OcrWordBox(
              text: '2026',
              left: 0.35,
              top: 0.1,
              right: 0.5,
              bottom: 0.15,
              confidence: 95,
            ),
            OcrWordBox(
              text: 'سلام',
              left: 0.6,
              top: 0.2,
              right: 0.8,
              bottom: 0.26,
              confidence: 92,
              isRtl: true,
            ),
            OcrWordBox(
              text: 'پاکستان',
              left: 0.3,
              top: 0.2,
              right: 0.55,
              bottom: 0.26,
              confidence: 91,
              isRtl: true,
            ),
          ],
          durationMs: 250,
        );

        final bytes = await service.exportToBytes(
          document: doc,
          pages: [page],
          fonts: fonts,
          ocrResults: {'page-1': ocr},
          pageImages: {'page-1': jpeg},
          signaturePngs: {'sig-asset-1': sigPng},
          options: const PdfExportOptions(
            searchableOcr: true,
            watermark: WatermarkConfig(
              enabled: true,
              text: 'CONFIDENTIAL',
              opacity: 0.25,
              tiled: true,
            ),
          ),
        );

        expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');

        final reopened = pdoc.PdfDocument.open(bytes);
        expect(reopened.pageCount, 1);

        final extracted = pg.PdfTextExtractor.extract(reopened, 0);
        expect(extracted.text, contains('Invoice'));
        expect(extracted.text, contains('2026'));
        expect(extracted.text, contains('سلام'));
        expect(extracted.text, contains('پاکستان'));
      },
    );

    test(
      'shapeVisibleUrdu handles Lam-Alef ligatures without RangeError',
      () async {
        expect(() => PdfExportService.shapeVisibleUrdu('لا'), returnsNormally);
        expect(
          () => PdfExportService.shapeVisibleUrdu('لاہور'),
          returnsNormally,
        );
        expect(
          () => PdfExportService.shapeVisibleUrdu('لاہور گھر ٹماٹر'),
          returnsNormally,
        );
        expect(
          () => PdfExportService.shapeVisibleUrdu('پاکستان 2026'),
          returnsNormally,
        );
        expect(
          PdfExportService.shapeVisibleUrdu('Hello لاہور 123'),
          contains('Hello'),
        );

        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final doc = ScanDocument(
          id: 'doc-la',
          title: 'Lahore Document',
          sourceType: DocumentSourceType.scan,
          pageCount: 1,
          byteSize: 512,
          createdAt: now,
          updatedAt: now,
        );
        final page = ScanPage(
          id: 'p-la',
          documentId: 'doc-la',
          pageIndex: 0,
          originalRelPath: 'o.jpg',
          processedRelPath: 'p.jpg',
          thumbnailRelPath: 't.jpg',
          width: 200,
          height: 280,
          annotationsJson: PageAnnotation.listToJsonString(const [
            TextAnnotation(
              id: 't-la',
              text: 'لاہور گھر ٹماٹر',
              x: 0.2,
              y: 0.3,
              colorHex: 0xFF0F172A,
              isRtl: true,
            ),
          ]),
        );

        final bytes = await service.exportToBytes(
          document: doc,
          pages: [page],
          fonts: fonts,
          pageImages: {'p-la': _makeSyntheticJpeg()},
          options: const PdfExportOptions(
            searchableOcr: false,
            watermark: WatermarkConfig(
              enabled: true,
              text: 'لاہور',
              opacity: 0.25,
            ),
          ),
        );
        expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
      },
    );

    test(
      'preserves Extended Arabic-Indic digits ۱۲۳ in searchable PDF search',
      () async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final doc = ScanDocument(
          id: 'doc-digits',
          title: 'Urdu Digits',
          sourceType: DocumentSourceType.scan,
          pageCount: 1,
          byteSize: 512,
          createdAt: now,
          updatedAt: now,
        );
        const page = ScanPage(
          id: 'p1',
          documentId: 'doc-digits',
          pageIndex: 0,
          originalRelPath: 'o.jpg',
          processedRelPath: 'p.jpg',
          thumbnailRelPath: 't.jpg',
          width: 200,
          height: 280,
        );
        const ocr = OcrPageResult(
          language: OcrLanguage.urd,
          fullText: 'صفحہ ۱۲۳',
          words: [
            OcrWordBox(
              text: 'صفحہ',
              left: 0.55,
              top: 0.2,
              right: 0.75,
              bottom: 0.26,
              confidence: 95,
              isRtl: true,
            ),
            OcrWordBox(
              text: '۱۲۳',
              left: 0.35,
              top: 0.2,
              right: 0.50,
              bottom: 0.26,
              confidence: 95,
              isRtl: true,
            ),
          ],
          durationMs: 80,
        );

        final bytes = await service.exportToBytes(
          document: doc,
          pages: [page],
          fonts: fonts,
          ocrResults: {'p1': ocr},
          pageImages: {'p1': _makeSyntheticJpeg()},
        );

        final reopened = pdoc.PdfDocument.open(bytes);
        final searchMatches = const PdfSearchService().searchPdfDocument(
          reopened,
          '۱۲۳',
        );
        expect(searchMatches, isNotEmpty);
        expect(searchMatches.first.matchedText, '۱۲۳');
      },
    );

    test(
      'injectOcrLayerToPdfBytes maps coordinates accurately on rotated PDFs',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('pdf_rot_ocr_');
        try {
          final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
          final doc = ScanDocument(
            id: 'doc-rot',
            title: 'Rotated',
            sourceType: DocumentSourceType.scan,
            pageCount: 1,
            byteSize: 512,
            createdAt: now,
            updatedAt: now,
          );
          const page = ScanPage(
            id: 'p1',
            documentId: 'doc-rot',
            pageIndex: 0,
            originalRelPath: 'o.jpg',
            processedRelPath: 'p.jpg',
            thumbnailRelPath: 't.jpg',
            width: 200,
            height: 280,
          );
          final basePdf = await service.exportToBytes(
            document: doc,
            pages: [page],
            fonts: fonts,
            pageImages: {'p1': _makeSyntheticJpeg()},
            options: const PdfExportOptions(searchableOcr: false),
          );

          final srcPath = p.join(tempDir.path, 'base.pdf');
          final rotPath = p.join(tempDir.path, 'rot90.pdf');
          await File(srcPath).writeAsBytes(basePdf);

          const manip = PdfManipulationService();
          await manip.reorderAndRotatePages(srcPath, const [
            PageTransform(pageIndex: 0, quarterTurns: 1),
          ], rotPath);
          final rotatedBytes = await File(rotPath).readAsBytes();

          const targetBox = OcrWordBox(
            text: 'RotatedWord',
            left: 0.2,
            top: 0.15,
            right: 0.55,
            bottom: 0.23,
            confidence: 97,
          );

          final injected = await service.injectOcrLayerToPdfBytes(
            sourcePdfBytes: rotatedBytes,
            ocrByPageIndex: {
              0: const OcrPageResult(
                language: OcrLanguage.eng,
                fullText: 'RotatedWord',
                words: [targetBox],
                durationMs: 40,
              ),
            },
            fonts: fonts,
          );

          final reopened = pdoc.PdfDocument.open(injected);
          expect(reopened.page(0).rotation, 90);
          final matches = const PdfSearchService().searchPdfDocument(
            reopened,
            'RotatedWord',
          );
          expect(matches, hasLength(1));
          expect(matches.first.boxes, isNotEmpty);
          final hit = matches.first.boxes.first;
          expect(hit.left, closeTo(targetBox.left, 0.05));
          expect(hit.top, closeTo(targetBox.top, 0.05));
          expect(hit.right, closeTo(targetBox.right, 0.05));
          expect(hit.bottom, closeTo(targetBox.bottom, 0.05));
        } finally {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );

    test(
      'injects invisible Tr 3 Unicode OCR layer onto existing PDF without ?',
      () async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final doc = ScanDocument(
          id: 'doc-base',
          title: 'Base',
          sourceType: DocumentSourceType.scan,
          pageCount: 1,
          byteSize: 512,
          createdAt: now,
          updatedAt: now,
        );
        const page = ScanPage(
          id: 'p1',
          documentId: 'doc-base',
          pageIndex: 0,
          originalRelPath: 'o.jpg',
          processedRelPath: 'p.jpg',
          thumbnailRelPath: 't.jpg',
          width: 200,
          height: 280,
        );

        final basePdf = await service.exportToBytes(
          document: doc,
          pages: [page],
          fonts: fonts,
          pageImages: {'p1': _makeSyntheticJpeg()},
          options: const PdfExportOptions(searchableOcr: false),
        );

        const ocr = OcrPageResult(
          language: OcrLanguage.engUrd,
          fullText: 'Contract معاہدہ',
          words: [
            OcrWordBox(
              text: 'Contract',
              left: 0.1,
              top: 0.1,
              right: 0.35,
              bottom: 0.15,
              confidence: 98,
            ),
            OcrWordBox(
              text: 'معاہدہ',
              left: 0.5,
              top: 0.1,
              right: 0.75,
              bottom: 0.15,
              confidence: 95,
              isRtl: true,
            ),
          ],
          durationMs: 120,
        );

        final injected = await service.injectOcrLayerToPdfBytes(
          sourcePdfBytes: basePdf,
          ocrByPageIndex: {0: ocr},
          fonts: fonts,
        );

        final reopened = pdoc.PdfDocument.open(injected);
        final extracted = pg.PdfTextExtractor.extract(reopened, 0);
        expect(extracted.text, isNot(contains('?')));
        expect(extracted.text, contains('Contract'));
        expect(extracted.text, contains('معاہدہ'));
      },
    );
  });
}
