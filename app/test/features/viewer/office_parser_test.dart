import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart' as pdf_doc;
import 'package:scanit/features/viewer/office_import.dart';
import 'package:scanit/features/viewer/office_model.dart';
import 'package:scanit/features/viewer/office_parser.dart';
import 'package:scanit/features/viewer/office_to_pdf.dart';

import 'office_fixtures.dart';

OfficePdfFonts _fonts() => OfficePdfFonts(
  regular: File('assets/fonts/Inter-Regular.ttf').readAsBytesSync(),
  bold: File('assets/fonts/Inter-Bold.ttf').readAsBytesSync(),
  arabic: File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync(),
);

int _pdfPages(Uint8List bytes) => pdf_doc.PdfDocument.open(bytes).pageCount;

void main() {
  group('format detection', () {
    test('maps extensions to formats and layouts', () {
      expect(OfficeFormat.fromPath('/a/b/Report.DOCX'), OfficeFormat.docx);
      expect(OfficeFormat.fromPath('deck.pptx').layout, OfficeLayout.slides);
      expect(OfficeFormat.fromPath('x.xls'), OfficeFormat.legacyXls);
      expect(OfficeFormat.fromPath('data.csv').layout, OfficeLayout.sheets);
      expect(OfficeFormat.fromPath('notes.md'), OfficeFormat.text);
      expect(OfficeFormat.fromPath('scan.pdf').layout, OfficeLayout.pdf);
      expect(OfficeFormat.fromPath('archive.zip'), OfficeFormat.unknown);
      expect(kOfficeExtensions, isNot(contains('pdf')));
      expect(kViewerExtensions, containsAll(['pdf', 'docx', 'pptx', 'xlsx']));
    });
  });

  group('DOCX', () {
    late ParsedDocument doc;
    setUpAll(() => doc = OfficeParser.parse(buildDocx(), OfficeFormat.docx));

    test('reads headings, run formatting and lists', () {
      final paras = doc.blocks.whereType<ParagraphBlock>().toList();
      expect(paras.first.paragraph.text, 'Quarterly report');
      expect(paras.first.paragraph.headingLevel, 1);

      final formatted = paras[1].paragraph.runs;
      expect(formatted[0].bold, isTrue);
      expect(formatted[1].italic, isTrue);
      expect(formatted[1].color, 0xFFFF0000);
      expect(formatted[1].size, 14);

      expect(paras[2].paragraph.listMarker, '1.');
      expect(paras[2].paragraph.align, DocAlign.center);
      expect(paras[3].paragraph.listMarker, '2.');
    });

    test('reads tables with column spans, links, images and page breaks', () {
      final table = doc.blocks.whereType<TableBlock>().single;
      expect(table.rows.first.map((c) => c.text), ['Name', 'Score']);
      expect(table.rows[1].single.colSpan, 2);

      final link = doc.blocks.whereType<ParagraphBlock>().firstWhere(
        (b) => b.paragraph.text == 'A link',
      );
      expect(link.paragraph.runs.single.link, isTrue);

      final image = doc.blocks.whereType<ImageBlock>().single;
      expect(image.widthPt, closeTo(100, 0.01));
      expect(image.heightPt, closeTo(50, 0.01));

      expect(doc.blocks.whereType<PageBreakBlock>(), isNotEmpty);
      expect(doc.pages.length, 2);
      expect(doc.plainText, contains('اردو متن'));
    });

    test('converts to a valid multi-page PDF', () async {
      final bytes = await buildOfficePdf(doc, _fonts(), title: 'Report');
      expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
      expect(_pdfPages(bytes), greaterThanOrEqualTo(2));
    });
  });

  group('PPTX', () {
    late ParsedDocument doc;
    setUpAll(() => doc = OfficeParser.parse(buildPptx(), OfficeFormat.pptx));

    test('keeps presentation order, slide size and shapes', () {
      expect(doc.slides, hasLength(2));
      expect(doc.slideWidth, closeTo(960, 0.01));
      expect(doc.slideHeight, closeTo(540, 0.01));
      // sldIdLst lists slide2.xml first.
      expect(doc.slides.first.text, contains('Opening title'));
      expect(doc.slides.last.text, contains('Second title'));

      final first = doc.slides.first;
      expect(first.background, 0xFFFFF0E0);
      final title = first.shapes.firstWhere(
        (s) => s.text.contains('Opening title'),
      );
      // Placeholder position inherited from the layout.
      expect(title.x, closeTo(50, 0.01));
      expect(title.y, closeTo(25, 0.01));
      final body = first.shapes.firstWhere((s) => s.text == 'Hello slides');
      expect(body.fill, 0xFF2350E6);
      expect(body.paragraphs.single.align, DocAlign.center);
      expect(body.paragraphs.single.runs.single.color, 0xFFFFFFFF);
      expect(first.shapes.where((s) => s.image != null), hasLength(1));
    });

    test('converts each slide to one PDF page', () async {
      final bytes = await buildOfficePdf(doc, _fonts());
      expect(_pdfPages(bytes), 2);
    });
  });

  group('XLSX', () {
    late ParsedDocument doc;
    setUpAll(() => doc = OfficeParser.parse(buildXlsx(), OfficeFormat.xlsx));

    test('reads visible sheets, strings, numbers, dates and merges', () {
      expect(doc.sheets.map((s) => s.name), ['Budget', 'Notes']);
      final s = doc.sheets.first;
      expect(s.rows[0], ['Item', 'Cost', 'Due', '']);
      expect(s.rows[1], ['Rent (May)', '1250.5', '2024-01-01', '12.5%']);
      expect(s.rows[2], ['', '', '', '']);
      expect(s.rows[3].take(2), ['TRUE', 'formula text']);
      expect(s.frozenRows, 1);
      expect(s.columnWidths[0], 20);
      expect(s.merges.single, (3, 0, 3, 1));
      expect(doc.sheets.last.rows.single.single, 'Second sheet');
      expect(columnName(0), 'A');
      expect(columnName(27), 'AB');
    });

    test('converts to PDF', () async {
      final bytes = await buildOfficePdf(doc, _fonts());
      expect(_pdfPages(bytes), greaterThanOrEqualTo(2));
    });
  });

  group('other formats', () {
    test('CSV with quotes, embedded delimiters and newlines', () {
      final doc = OfficeParser.parse(
        Uint8List.fromList(utf8.encode('a,b\n"x, y","multi\nline"\n"q""q",3')),
        OfficeFormat.csv,
      );
      final rows = doc.sheets.single.rows;
      expect(rows[0], ['a', 'b']);
      expect(rows[1], ['x, y', 'multi\nline']);
      expect(rows[2], ['q"q', '3']);
    });

    test('semicolon CSV is detected', () {
      final doc = OfficeParser.parse(
        Uint8List.fromList(utf8.encode('a;b;c\n1;2;3')),
        OfficeFormat.csv,
      );
      expect(doc.sheets.single.rows[1], ['1', '2', '3']);
    });

    test('text files keep lines and decode UTF-16', () {
      final utf16 = <int>[0xFF, 0xFE];
      for (final c in 'Hi\nthere'.codeUnits) {
        utf16
          ..add(c & 0xFF)
          ..add(c >> 8);
      }
      final doc = OfficeParser.parse(
        Uint8List.fromList(utf16),
        OfficeFormat.text,
      );
      expect(doc.plainText, 'Hi\nthere');
    });

    test('RTF control words are stripped', () {
      const rtf =
          r"{\rtf1\ansi{\fonttbl{\f0 Arial;}}\f0\b Hello \b0 world\par Caf\'e9 \u1575?x}";
      final doc = OfficeParser.parse(
        Uint8List.fromList(latin1.encode(rtf)),
        OfficeFormat.rtf,
      );
      expect(doc.plainText, contains('Hello world'));
      expect(doc.plainText, contains('Café'));
      expect(doc.plainText, contains('اx'));
      expect(doc.plainText, isNot(contains('Arial')));
    });

    test('OpenDocument text', () {
      final doc = OfficeParser.parse(buildOdt(), OfficeFormat.odt);
      final paras = doc.blocks.whereType<ParagraphBlock>().toList();
      expect(paras.first.paragraph.headingLevel, 1);
      expect(paras[1].paragraph.text, 'Plain  paragraph');
      expect(paras[2].paragraph.listMarker, '•');
      final table = doc.blocks.whereType<TableBlock>().single;
      expect(table.rows.single.map((c) => c.text), ['a', 'b', 'b']);
    });

    test('legacy binary files fall back to extracted text', () {
      final bytes = BytesBuilder();
      bytes.add(List.filled(64, 0));
      for (final c in 'Legacy document text here'.codeUnits) {
        bytes.add([c, 0]);
      }
      bytes.add(List.filled(64, 0xFF));
      final doc = OfficeParser.parse(bytes.toBytes(), OfficeFormat.legacyDoc);
      expect(doc.plainText, contains('Legacy document text here'));
      expect(doc.notice, isNotNull);
    });
  });

  group('robustness', () {
    test('damaged packages throw a friendly OfficeParseException', () {
      for (final format in [
        OfficeFormat.docx,
        OfficeFormat.pptx,
        OfficeFormat.xlsx,
      ]) {
        expect(
          () => OfficeParser.parse(
            Uint8List.fromList(utf8.encode('not a zip')),
            format,
          ),
          throwsA(isA<OfficeParseException>()),
        );
      }
      expect(
        () => OfficeParser.parse(Uint8List(0), OfficeFormat.docx),
        throwsA(isA<OfficeParseException>()),
      );
      // A zip without the main part.
      expect(
        () => OfficeParser.parse(zipOf({'a.txt': 'x'}), OfficeFormat.docx),
        throwsA(isA<OfficeParseException>()),
      );
    });

    test('thumbnails render for every layout and for damaged files', () {
      expect(
        renderOfficeThumbnail(
          OfficeParser.parse(buildDocx(), OfficeFormat.docx),
          OfficeFormat.docx,
        ),
        isNotNull,
      );
      expect(
        renderOfficeThumbnail(
          OfficeParser.parse(buildPptx(), OfficeFormat.pptx),
          OfficeFormat.pptx,
        ),
        isNotNull,
      );
      expect(
        renderOfficeThumbnail(
          OfficeParser.parse(buildXlsx(), OfficeFormat.xlsx),
          OfficeFormat.xlsx,
        ),
        isNotNull,
      );
      expect(renderOfficeThumbnail(null, OfficeFormat.docx), isNotNull);
    });

    test('summarizeOfficeFile never throws', () async {
      final dir = await Directory.systemTemp.createTemp('office_sum');
      addTearDown(() => dir.delete(recursive: true));
      final good = File('${dir.path}/deck.pptx')..writeAsBytesSync(buildPptx());
      final bad = File('${dir.path}/bad.docx')..writeAsStringSync('garbage');
      final ok = await summarizeOfficeFile(good.path, OfficeFormat.pptx);
      expect(ok.unitCount, 2);
      expect(ok.searchText, contains('Hello slides'));
      final broken = await summarizeOfficeFile(bad.path, OfficeFormat.docx);
      expect(broken.unitCount, 1);
      expect(broken.thumbnailJpeg, isNotNull);
    });

    test('LocalOfficeToPdfConverter writes a PDF file', () async {
      final dir = await Directory.systemTemp.createTemp('office_pdf');
      addTearDown(() => dir.delete(recursive: true));
      final input = File('${dir.path}/sheet.xlsx')
        ..writeAsBytesSync(buildXlsx());
      final converter = LocalOfficeToPdfConverter(
        fontLoader: () async => _fonts(),
      );
      expect(converter.supports('XLSX'), isTrue);
      expect(converter.supports('pdf'), isFalse);
      final out = '${dir.path}/out/sheet.pdf';
      await converter.convert(inputPath: input.path, outputPath: out);
      expect(_pdfPages(File(out).readAsBytesSync()), greaterThan(0));
    });
  });
}
