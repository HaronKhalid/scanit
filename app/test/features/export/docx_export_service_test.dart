import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/export/docx_export_service.dart';
import 'package:xml/xml.dart';

Uint8List _makeJpeg({int width = 200, int height = 300}) {
  final img = im.Image(width: width, height: height);
  im.fill(img, color: im.ColorRgb8(240, 244, 248));
  return Uint8List.fromList(im.encodeJpg(img, quality: 75));
}

void main() {
  const service = DocxExportService();

  group('DocxExportService', () {
    test('generates valid OOXML .docx ZIP with media and omits bidi/rtl for English-only', () async {
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final doc = ScanDocument(
        id: 'doc-en',
        title: 'English Memo',
        sourceType: DocumentSourceType.scan,
        pageCount: 1,
        byteSize: 1024,
        createdAt: now,
        updatedAt: now,
      );
      const page = ScanPage(
        id: 'p1',
        documentId: 'doc-en',
        pageIndex: 0,
        originalRelPath: 'o.jpg',
        processedRelPath: 'p.jpg',
        thumbnailRelPath: 't.jpg',
        width: 200,
        height: 300,
      );
      const ocr = OcrPageResult(
        language: OcrLanguage.eng,
        fullText: 'Quarterly Report\nRevenue increased by 18%',
        words: [],
        durationMs: 90,
      );

      final bytes = await service.exportToBytes(
        document: doc,
        pages: [page],
        ocrResults: {'p1': ocr},
        pageImages: {'p1': _makeJpeg()},
      );

      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();

      expect(
        names,
        containsAll([
          '[Content_Types].xml',
          '_rels/.rels',
          'word/_rels/document.xml.rels',
          'word/styles.xml',
          'word/document.xml',
          'word/media/page_1.jpg',
        ]),
      );

      for (final file in archive.files) {
        if (file.name.endsWith('.xml') || file.name.endsWith('.rels')) {
          final xmlText = utf8.decode(file.content as List<int>);
          expect(() => XmlDocument.parse(xmlText), returnsNormally);
        }
      }

      final docXml = utf8.decode(
        archive.findFile('word/document.xml')!.content as List<int>,
      );
      expect(docXml, contains('<w:drawing>'));
      expect(docXml, contains('<wp:inline'));
      expect(docXml, contains('<a:blip'));
      expect(docXml, contains('<pic:pic>'));
      expect(docXml, contains('Quarterly Report'));
      expect(docXml, contains('Revenue increased by 18%'));
      expect(docXml, isNot(contains('<w:bidi')));
      expect(docXml, isNot(contains('<w:rtl')));
    });

    test(
      'emits <w:bidi/> and <w:rtl/> for Urdu paragraphs in multi-page .docx',
      () async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final doc = ScanDocument(
          id: 'doc-ur',
          title: 'Urdu Contract',
          sourceType: DocumentSourceType.scan,
          pageCount: 2,
          byteSize: 2048,
          createdAt: now,
          updatedAt: now,
        );
        const p1 = ScanPage(
          id: 'p1',
          documentId: 'doc-ur',
          pageIndex: 0,
          originalRelPath: 'o1.jpg',
          processedRelPath: 'p1.jpg',
          thumbnailRelPath: 't1.jpg',
          width: 200,
          height: 300,
        );
        const p2 = ScanPage(
          id: 'p2',
          documentId: 'doc-ur',
          pageIndex: 1,
          originalRelPath: 'o2.jpg',
          processedRelPath: 'p2.jpg',
          thumbnailRelPath: 't2.jpg',
          width: 200,
          height: 300,
        );

        final bytes = await service.exportToBytes(
          document: doc,
          pages: [p1, p2],
          ocrResults: {
            'p1': const OcrPageResult(
              language: OcrLanguage.urd,
              fullText: 'معاہدہ کرایہ نامہ',
              words: [],
              durationMs: 110,
            ),
            'p2': const OcrPageResult(
              language: OcrLanguage.engUrd,
              fullText: 'English Clause\nدوسرا صفحہ',
              words: [],
              durationMs: 130,
            ),
          },
          pageImages: {'p1': _makeJpeg(), 'p2': _makeJpeg()},
        );

        final archive = ZipDecoder().decodeBytes(bytes);
        expect(archive.findFile('word/media/page_1.jpg'), isNotNull);
        expect(archive.findFile('word/media/page_2.jpg'), isNotNull);

        final docXml = utf8.decode(
          archive.findFile('word/document.xml')!.content as List<int>,
        );
        final parsed = XmlDocument.parse(docXml);
        final paragraphs = parsed.findAllElements('w:p').toList();

        // Find the English-only paragraph and Urdu paragraphs.
        final enPara = paragraphs.firstWhere(
          (p) => p.innerText.contains('English Clause'),
        );
        expect(enPara.findAllElements('w:bidi'), isEmpty);
        expect(enPara.findAllElements('w:rtl'), isEmpty);

        final urPara1 = paragraphs.firstWhere(
          (p) => p.innerText.contains('معاہدہ کرایہ نامہ'),
        );
        expect(urPara1.findAllElements('w:bidi'), isNotEmpty);
        expect(urPara1.findAllElements('w:rtl'), isNotEmpty);

        final urPara2 = paragraphs.firstWhere(
          (p) => p.innerText.contains('دوسرا صفحہ'),
        );
        expect(urPara2.findAllElements('w:bidi'), isNotEmpty);
        expect(urPara2.findAllElements('w:rtl'), isNotEmpty);
      },
    );
  });
}
