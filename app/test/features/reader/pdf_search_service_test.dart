import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as pw_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_document/pdf_document.dart' show PdfRect;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/reader/pdf_search_service.dart';

void main() {
  const service = PdfSearchService();

  group('normalizeForSearch (Urdu BiDi & Presentation Forms)', () {
    test('strips BiDi formatting and isolate controls', () {
      const input = '\u2067\u200F\u202BHello\u202C \u200EWorld\u2069';
      expect(normalizeForSearch(input), 'hello world');
    });

    test('maps Arabic Presentation Forms-A and B back to canonical U+0600..U+06FF', () {
      // "محمد" in Arabic Presentation Forms-B: م(FEE3) ح(FEA4) م(FEE4) د(FEAA)
      const presentationMuhammad = '\uFEE3\uFEA4\uFEE4\uFEAA';
      expect(normalizeForSearch(presentationMuhammad), 'محمد');

      // Urdu letters in Presentation Forms-A: پ(FB56) ٹ(FB66) چ(FB7A) ک(FB8E) گ(FB92) ے(FBAE) ی(FBFC)
      const urduForms = '\uFB56\uFB66\uFB7A\uFB8E\uFB92\uFBAE\uFBFC';
      expect(normalizeForSearch(urduForms), 'پٹچکگےی');

      // Lam-Alef ligature U+FEFB / U+FEFC -> لا
      expect(normalizeForSearch('\uFEFB\uFEFC'), 'لالا');
    });
  });

  group('transformPdfRectToNormalized (/CropBox + /Rotate)', () {
    test('subtracts /CropBox origin and flips Y axis at 0 degrees', () {
      const cropBox = PdfRect(100, 200, 500, 600); // 400 x 400
      // Rect at left 200..300 (0.25..0.50), bottom 400..500 (0.50..0.75 from bottom)
      // Top-left Y should be 1 - 0.75 = 0.25 to 1 - 0.50 = 0.50
      const rect = PdfRect(200, 400, 300, 500);
      final norm = transformPdfRectToNormalized(
        rect,
        cropBox: cropBox,
        rotationDegrees: 0,
      );
      expect(norm.left, closeTo(0.25, 1e-6));
      expect(norm.right, closeTo(0.50, 1e-6));
      expect(norm.top, closeTo(0.25, 1e-6));
      expect(norm.bottom, closeTo(0.50, 1e-6));
    });

    test('applies 90, 180, and 270 clockwise /Rotate transforms', () {
      const cropBox = PdfRect(0, 0, 100, 100);
      // Unrotated top-left rect: x in [0.1, 0.3], y_bl in [0.8, 0.9] -> y_tl in [0.1, 0.2]
      const rect = PdfRect(10, 80, 30, 90);

      final r90 = transformPdfRectToNormalized(
        rect,
        cropBox: cropBox,
        rotationDegrees: 90,
      );
      // (x, y) -> (1 - y, x): x in [0.8, 0.9], y in [0.1, 0.3]
      expect(r90.left, closeTo(0.8, 1e-6));
      expect(r90.right, closeTo(0.9, 1e-6));
      expect(r90.top, closeTo(0.1, 1e-6));
      expect(r90.bottom, closeTo(0.3, 1e-6));

      final r180 = transformPdfRectToNormalized(
        rect,
        cropBox: cropBox,
        rotationDegrees: 180,
      );
      // (x, y) -> (1 - x, 1 - y): x in [0.7, 0.9], y in [0.8, 0.9]
      expect(r180.left, closeTo(0.7, 1e-6));
      expect(r180.right, closeTo(0.9, 1e-6));
      expect(r180.top, closeTo(0.8, 1e-6));
      expect(r180.bottom, closeTo(0.9, 1e-6));

      final r270 = transformPdfRectToNormalized(
        rect,
        cropBox: cropBox,
        rotationDegrees: 270,
      );
      // (x, y) -> (y, 1 - x): x in [0.1, 0.2], y in [0.7, 0.9]
      expect(r270.left, closeTo(0.1, 1e-6));
      expect(r270.right, closeTo(0.2, 1e-6));
      expect(r270.top, closeTo(0.7, 1e-6));
      expect(r270.bottom, closeTo(0.9, 1e-6));
    });
  });

  group('PdfSearchService searchScannedPages & searchPdfBytes', () {
    test('searches OcrWordBox across pages with Urdu normalization', () {
      final pages = [
        const OcrPageResult(
          language: OcrLanguage.engUrd,
          fullText: 'Invoice Total',
          words: [
            OcrWordBox(
              text: 'Invoice',
              left: 0.1,
              top: 0.1,
              right: 0.3,
              bottom: 0.15,
              confidence: 95,
            ),
            OcrWordBox(
              text: 'Total',
              left: 0.35,
              top: 0.1,
              right: 0.5,
              bottom: 0.15,
              confidence: 96,
            ),
          ],
          durationMs: 120,
        ),
        const OcrPageResult(
          language: OcrLanguage.urd,
          fullText: '\uFEE3\uFEA4\uFEE4\uFEAA کرایہ',
          words: [
            OcrWordBox(
              text: '\u200F\uFEE3\uFEA4\uFEE4\uFEAA',
              left: 0.6,
              top: 0.2,
              right: 0.85,
              bottom: 0.26,
              confidence: 92,
              isRtl: true,
            ),
          ],
          durationMs: 150,
        ),
      ];

      final engMatches = service.searchScannedPages(pages, 'invoice total');
      expect(engMatches.length, 1);
      expect(engMatches.first.pageIndex, 0);
      expect(engMatches.first.boxes.length, 2);

      final urduMatches = service.searchScannedPages(pages, 'محمد');
      expect(urduMatches.length, 1);
      expect(urduMatches.first.pageIndex, 1);
      expect(urduMatches.first.boxes.single.left, closeTo(0.6, 1e-6));
    });

    test(
      'extracts and normalizes text rects from generated PDF bytes',
      () async {
        final doc = pw.Document();
        doc.addPage(
          pw.Page(
            pageFormat: pw_pdf.PdfPageFormat.a4,
            build: (_) => pw.Align(
              alignment: pw.Alignment.topLeft,
              child: pw.Text('Quarterly Audit Report'),
            ),
          ),
        );
        doc.addPage(
          pw.Page(
            pageFormat: pw_pdf.PdfPageFormat.a4,
            build: (_) => pw.Align(
              alignment: pw.Alignment.bottomLeft,
              child: pw.Text('Audit Summary Approved'),
            ),
          ),
        );
        final Uint8List pdfBytes = await doc.save();

        final matches = service.searchPdfBytes(pdfBytes, 'audit');
        expect(matches.length, 2);
        expect(matches[0].pageIndex, 0);
        expect(matches[0].boxes, isNotEmpty);
        // Top-aligned text on page 0 -> normalized top near 0
        expect(matches[0].boxes.first.top, lessThan(0.2));

        expect(matches[1].pageIndex, 1);
        expect(matches[1].boxes, isNotEmpty);
        // Bottom-aligned text on page 1 -> normalized bottom near 1
        expect(matches[1].boxes.first.bottom, greaterThan(0.8));
      },
    );
  });
}
