import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/models.dart';

void main() {
  group('Enums & EnhancementParams', () {
    test('ScanQuality exposes expected dimensions and JPEG qualities', () {
      expect(ScanQuality.low.maxDim, 1200);
      expect(ScanQuality.low.jpegQuality, 70);
      expect(ScanQuality.medium.maxDim, 1800);
      expect(ScanQuality.high.maxDim, 2480);
      expect(ScanQuality.original.maxDim, 0);
      expect(ScanQuality.fromName('invalid'), ScanQuality.high);
    });

    test('FilterPreset includes color and magic presets', () {
      expect(
        FilterPreset.values,
        containsAll([
          FilterPreset.original,
          FilterPreset.bw,
          FilterPreset.grayscale,
          FilterPreset.color,
          FilterPreset.magic,
        ]),
      );
      expect(FilterPreset.fromName('color'), FilterPreset.color);
      expect(FilterPreset.fromName('missing'), FilterPreset.magic);
    });

    test('OcrLanguage maps Tesseract language codes', () {
      expect(OcrLanguage.eng.tessCode, 'eng');
      expect(OcrLanguage.urd.tessCode, 'urd');
      expect(OcrLanguage.engUrd.tessCode, 'eng+urd');
      expect(OcrLanguage.fromCode('eng+urd'), OcrLanguage.engUrd);
      expect(OcrLanguage.fromCode('unknown'), OcrLanguage.eng);
    });

    test('QuadPoints & EnhancementParams JSON roundtrip and equality', () {
      const quad = QuadPoints(
        topLeft: NormPoint(0.1, 0.12),
        topRight: NormPoint(0.92, 0.08),
        bottomRight: NormPoint(0.95, 0.91),
        bottomLeft: NormPoint(0.05, 0.89),
      );
      expect(quad.isFullFrame, isFalse);
      expect(QuadPoints.fullFrame.isFullFrame, isTrue);

      const params = EnhancementParams(
        filter: FilterPreset.color,
        brightness: 0.15,
        contrast: 1.25,
        rotationQuarterTurns: 1,
        fineSkewDegrees: -2.5,
        autoDeskew: false,
        shadowRemoval: true,
        cropQuad: quad,
      );
      final restored = EnhancementParams.fromJson(params.toJson());
      expect(restored, params);
      expect(
        restored.copyWith(rotationQuarterTurns: 5).rotationQuarterTurns,
        1,
      );
      expect(
        restored.copyWith(filter: FilterPreset.bw).filter,
        FilterPreset.bw,
      );
    });
  });

  group('Document, Folder, Page, OCR & Asset Models', () {
    test('Folder JSON roundtrip and copyWith', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final folder = Folder(
        id: 'f1',
        name: 'Invoices',
        parentId: 'root',
        colorHex: 0xFF0B6B63,
        createdAt: now,
        updatedAt: now,
      );
      expect(Folder.fromJson(folder.toJson()), folder);
      expect(folder.copyWith(clearParentId: true).parentId, isNull);
    });

    test('ScanDocument JSON roundtrip including importedPdf', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final doc = ScanDocument(
        id: 'd1',
        title: 'Contract',
        folderId: 'f1',
        sourceType: DocumentSourceType.importedPdf,
        importedPdfRelPath: 'docs/d1/source.pdf',
        pageCount: 4,
        byteSize: 204800,
        thumbnailRelPath: 'docs/d1/thumb.jpg',
        ocrTextCache: 'Sample اردو text',
        createdAt: now,
        updatedAt: now,
      );
      expect(ScanDocument.fromJson(doc.toJson()), doc);
      expect(doc.copyWith(clearFolderId: true).folderId, isNull);
    });

    test('ScanPage JSON roundtrip', () {
      const page = ScanPage(
        id: 'p1',
        documentId: 'd1',
        pageIndex: 0,
        originalRelPath: 'docs/d1/pages/p1_orig.jpg',
        processedRelPath: 'docs/d1/pages/p1_proc.jpg',
        thumbnailRelPath: 'docs/d1/pages/p1_thumb.jpg',
        width: 1200,
        height: 1600,
        enhancement: EnhancementParams(filter: FilterPreset.magic),
        ocrJsonRelPath: 'docs/d1/ocr/p1.json',
        ocrPlainText: 'Hello World',
        annotationsJson: '[]',
      );
      expect(ScanPage.fromJson(page.toJson()), page);
    });

    test('OcrPageResult JSON roundtrip with English and Urdu boxes', () {
      const ocr = OcrPageResult(
        language: OcrLanguage.engUrd,
        fullText: 'Invoice\nرسید',
        words: [
          OcrWordBox(
            text: 'Invoice',
            left: 0.1,
            top: 0.1,
            right: 0.3,
            bottom: 0.15,
            confidence: 96.5,
          ),
          OcrWordBox(
            text: 'رسید',
            left: 0.6,
            top: 0.2,
            right: 0.85,
            bottom: 0.28,
            confidence: 91.0,
            isRtl: true,
          ),
        ],
        durationMs: 840,
      );
      final roundtrip = OcrPageResult.fromJson(ocr.toJson());
      expect(roundtrip, ocr);
      expect(roundtrip.words.first.width, closeTo(0.2, 1e-6));
      expect(roundtrip.words.last.isRtl, isTrue);
    });

    test('PageAnnotation polymorphic serialization roundtrip', () {
      const annotations = <PageAnnotation>[
        HighlightAnnotation(
          id: 'a1',
          rects: [NormRect(left: 0.1, top: 0.2, right: 0.5, bottom: 0.25)],
          colorHex: 0xFFFACC15,
          opacity: 0.42,
        ),
        InkAnnotation(
          id: 'a2',
          strokes: [
            InkStroke([NormPoint(0.1, 0.1), NormPoint(0.4, 0.3)]),
          ],
          colorHex: 0xFF0B6B63,
          strokeWidth: 4.0,
        ),
        TextAnnotation(
          id: 'a3',
          text: 'دستخط',
          x: 0.5,
          y: 0.6,
          fontSize: 16,
          colorHex: 0xFF0F172A,
          isRtl: true,
        ),
        ShapeAnnotation(
          id: 'a4',
          shapeType: AnnotationShapeType.arrow,
          rect: NormRect(left: 0.2, top: 0.3, right: 0.6, bottom: 0.5),
          colorHex: 0xFFB91C1C,
        ),
        SignatureAnnotation(
          id: 'a5',
          signatureAssetId: 'sig1',
          rect: NormRect(left: 0.5, top: 0.7, right: 0.85, bottom: 0.85),
        ),
      ];

      final raw = PageAnnotation.listToJsonString(annotations);
      final decoded = PageAnnotation.listFromJsonString(raw);
      expect(decoded, annotations);

      expect(
        () => PageAnnotation.fromJson({'type': 'unknown', 'id': 'x'}),
        throwsFormatException,
      );
    });

    test('WatermarkConfig, SignatureAsset, and AppSettings roundtrip', () {
      const wm = WatermarkConfig(
        enabled: true,
        text: 'DRAFT',
        opacity: 0.3,
        angleDegrees: -45,
        fontSize: 40,
        tiled: true,
        colorHex: 0xFF0B6B63,
      );
      expect(WatermarkConfig.fromJson(wm.toJson()), wm);

      final sig = SignatureAsset(
        id: 's1',
        name: 'Primary',
        imageRelPath: 'signatures/s1.png',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      expect(SignatureAsset.fromJson(sig.toJson()), sig);

      const settings = AppSettings(
        themeMode: AppThemeMode.dark,
        localeCode: 'ur',
        defaultQuality: ScanQuality.medium,
        defaultOcrLanguage: OcrLanguage.engUrd,
        autoEdgeDetect: false,
        autoSaveToGallery: true,
      );
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored, settings);
      expect(restored.isRtl, isTrue);
      expect(restored.locale, const Locale('ur'));
      expect(restored.themeMode.toFlutterThemeMode(), ThemeMode.dark);
    });
  });
}
