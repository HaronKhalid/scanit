import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'office_model.dart';
import 'office_parser.dart';

/// Converts office/text documents (docx, xlsx, pptx, txt, csv, ...) to PDF
/// fully on-device. Implemented by the viewer feature.
abstract class OfficeToPdfConverter {
  /// Lower-case extensions (without dot) this converter accepts.
  Set<String> get supportedExtensions;

  bool supports(String extension) =>
      supportedExtensions.contains(extension.toLowerCase().replaceAll('.', ''));

  /// Writes a PDF rendition of [inputPath] to [outputPath].
  Future<void> convert({required String inputPath, required String outputPath});
}

/// Font bytes used when laying out PDFs (Latin + Urdu/Arabic fallback).
class OfficePdfFonts {
  const OfficePdfFonts({
    required this.regular,
    required this.bold,
    required this.arabic,
    this.mono,
  });

  final Uint8List regular;
  final Uint8List bold;
  final Uint8List arabic;
  final Uint8List? mono;

  static Future<OfficePdfFonts> loadFromAssets() async {
    Future<Uint8List> load(String path) async {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }

    return OfficePdfFonts(
      regular: await load('assets/fonts/Inter-Regular.ttf'),
      bold: await load('assets/fonts/Inter-Bold.ttf'),
      arabic: await load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
    );
  }
}

/// Default on-device implementation built on [OfficeParser] and `package:pdf`.
class LocalOfficeToPdfConverter extends OfficeToPdfConverter {
  LocalOfficeToPdfConverter({Future<OfficePdfFonts> Function()? fontLoader})
    : _fontLoader = fontLoader ?? OfficePdfFonts.loadFromAssets;

  final Future<OfficePdfFonts> Function() _fontLoader;

  @override
  Set<String> get supportedExtensions => kOfficeExtensions;

  @override
  Future<void> convert({
    required String inputPath,
    required String outputPath,
  }) async {
    final format = OfficeFormat.fromPath(inputPath);
    if (format == OfficeFormat.pdf) {
      await File(inputPath).copy(outputPath);
      return;
    }
    if (!supports(_ext(inputPath))) {
      throw UnsupportedError('This file type cannot be converted to PDF.');
    }
    final fonts = await _fontLoader();
    final title = _baseName(inputPath);
    final bytes = await _convertInBackground(inputPath, format, fonts, title);
    final out = File(outputPath);
    await out.parent.create(recursive: true);
    await out.writeAsBytes(bytes, flush: true);
  }

  static String _ext(String path) {
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot + 1);
  }

  static String _baseName(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }
}

Future<Uint8List> _convertInBackground(
  String inputPath,
  OfficeFormat format,
  OfficePdfFonts fonts,
  String title,
) => Isolate.run(() {
  final input = File(inputPath).readAsBytesSync();
  final parsed = OfficeParser.parse(input, format);
  return buildOfficePdf(parsed, fonts, title: title);
});

final officeToPdfConverterProvider = Provider<OfficeToPdfConverter>(
  (ref) => LocalOfficeToPdfConverter(),
);

// ---------------------------------------------------------------------------
// PDF layout (pure Dart; runs inside an isolate)
// ---------------------------------------------------------------------------

final RegExp _rtlChars = RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

bool isRtlText(String text) {
  final rtl = _rtlChars.allMatches(text).length;
  if (rtl == 0) return false;
  final latin = RegExp(r'[A-Za-z]').allMatches(text).length;
  return rtl >= latin;
}

/// Builds the PDF bytes for a parsed document.
Future<Uint8List> buildOfficePdf(
  ParsedDocument doc,
  OfficePdfFonts fonts, {
  String title = 'Document',
}) async {
  final regular = pw.Font.ttf(fonts.regular.buffer.asByteData());
  final bold = pw.Font.ttf(fonts.bold.buffer.asByteData());
  final arabic = pw.Font.ttf(fonts.arabic.buffer.asByteData());
  final theme = pw.ThemeData.withFont(
    base: regular,
    bold: bold,
    italic: regular,
    boldItalic: bold,
    fontFallback: [arabic],
  );
  final pdf = pw.Document(title: title, creator: 'ScanIt', theme: theme);
  final ctx = _PdfCtx(regular, bold, arabic);

  switch (doc.layout) {
    case OfficeLayout.slides:
      if (doc.slides.isEmpty) {
        _addEmpty(pdf, 'This presentation has no slides.');
      }
      final format = PdfPageFormat(doc.slideWidth, doc.slideHeight);
      for (final slide in doc.slides) {
        pdf.addPage(
          pw.Page(
            pageFormat: format,
            margin: pw.EdgeInsets.zero,
            build: (_) => _slide(slide, doc, ctx),
          ),
        );
      }
    case OfficeLayout.sheets:
      var any = false;
      for (final sheet in doc.sheets) {
        if (sheet.rowCount == 0) continue;
        any = true;
        _addSheet(pdf, sheet, ctx, multiSheet: doc.sheets.length > 1);
      }
      if (!any) _addEmpty(pdf, 'This spreadsheet is empty.');
    case OfficeLayout.pages:
    case OfficeLayout.pdf:
      final widgets = <pw.Widget>[
        if (doc.notice != null)
          pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 12),
            padding: const pw.EdgeInsets.all(8),
            color: const PdfColor.fromInt(0xFFFFF4E5),
            child: pw.Text(doc.notice!, style: const pw.TextStyle(fontSize: 9)),
          ),
      ];
      for (final block in doc.blocks) {
        final w = _block(block, ctx);
        if (w != null) widgets.add(w);
      }
      if (widgets.isEmpty) {
        widgets.add(pw.Text(' '));
      }
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(56, 56, 56, 56),
          maxPages: 2000,
          build: (_) => widgets,
          footer: (context) => pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              '${context.pageNumber} / ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
            ),
          ),
        ),
      );
  }
  return pdf.save();
}

class _PdfCtx {
  _PdfCtx(this.regular, this.bold, this.arabic);
  final pw.Font regular;
  final pw.Font bold;
  final pw.Font arabic;
}

void _addEmpty(pw.Document pdf, String message) {
  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (_) => pw.Center(child: pw.Text(message)),
    ),
  );
}

pw.Widget? _block(DocBlock block, _PdfCtx ctx) {
  switch (block) {
    case ParagraphBlock(:final paragraph):
      return _paragraph(paragraph, ctx);
    case TableBlock(:final rows):
      if (rows.isEmpty) return null;
      final cols = rows.fold<int>(
        0,
        (m, r) => math.max(m, r.fold<int>(0, (a, c) => a + c.colSpan)),
      );
      if (cols == 0) return null;
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 6),
        child: pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
          children: [
            for (final row in rows)
              pw.TableRow(
                children: [
                  for (var i = 0; i < cols; i++)
                    i < row.length
                        ? pw.Container(
                            color: row[i].shade == null
                                ? null
                                : PdfColor.fromInt(row[i].shade!),
                            padding: const pw.EdgeInsets.all(4),
                            child: pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                for (final p in row[i].paragraphs)
                                  _paragraph(p, ctx, inTable: true),
                              ],
                            ),
                          )
                        : pw.SizedBox(),
                ],
              ),
          ],
        ),
      );
    case ImageBlock(:final bytes, :final widthPt, :final heightPt):
      try {
        final image = pw.MemoryImage(bytes);
        final maxW = PdfPageFormat.a4.width - 112;
        var w = widthPt ?? maxW;
        var h = heightPt;
        if (w > maxW) {
          if (h != null) h = h * maxW / w;
          w = maxW;
        }
        if (h != null && h > 600) {
          w = w * 600 / h;
          h = 600;
        }
        return pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 6),
          child: pw.Image(image, width: w, height: h, fit: pw.BoxFit.contain),
        );
      } catch (_) {
        return null;
      }
    case PageBreakBlock():
      return pw.NewPage();
  }
}

pw.Widget _paragraph(DocParagraph p, _PdfCtx ctx, {bool inTable = false}) {
  final text = p.text;
  final rtl = isRtlText(text);
  const headingSize = [0.0, 22.0, 18.0, 15.0, 13.0, 12.0, 11.0];
  final baseSize = p.headingLevel > 0
      ? headingSize[p.headingLevel.clamp(1, 6)]
      : (inTable ? 9.5 : 11.0);
  final spans = <pw.InlineSpan>[];
  if (p.listMarker != null) {
    spans.add(pw.TextSpan(text: '${p.listMarker}  '));
  }
  for (final r in p.runs) {
    if (r.text.isEmpty) continue;
    spans.add(
      pw.TextSpan(
        text: r.text,
        style: pw.TextStyle(
          font: (r.bold || p.headingLevel > 0) ? ctx.bold : ctx.regular,
          fontSize: (r.size ?? baseSize).clamp(5, 72).toDouble(),
          color: r.color == null ? null : PdfColor.fromInt(r.color!),
          decoration: r.underline
              ? pw.TextDecoration.underline
              : (r.strike ? pw.TextDecoration.lineThrough : null),
          fontStyle: r.italic ? pw.FontStyle.italic : pw.FontStyle.normal,
        ),
      ),
    );
  }
  if (spans.isEmpty) {
    return pw.SizedBox(height: inTable ? 2 : baseSize * 0.9);
  }
  final align = switch (p.align) {
    DocAlign.center => pw.TextAlign.center,
    DocAlign.end => rtl ? pw.TextAlign.left : pw.TextAlign.right,
    DocAlign.justify => pw.TextAlign.justify,
    DocAlign.start => rtl ? pw.TextAlign.right : pw.TextAlign.left,
  };
  return pw.Padding(
    padding: pw.EdgeInsets.only(
      left: (p.listMarker != null ? 14.0 : 0) + p.indentLevel * 14.0,
      top: p.headingLevel > 0 ? 8 : 0,
      bottom: inTable ? 1 : (p.headingLevel > 0 ? 6 : 4),
    ),
    child: pw.RichText(
      text: pw.TextSpan(
        children: spans,
        style: pw.TextStyle(
          fontSize: baseSize,
          font: p.headingLevel > 0 ? ctx.bold : ctx.regular,
          fontFallback: [ctx.arabic],
        ),
      ),
      textAlign: align,
      textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
    ),
  );
}

pw.Widget _slide(DocSlide slide, ParsedDocument doc, _PdfCtx ctx) {
  return pw.Container(
    width: doc.slideWidth,
    height: doc.slideHeight,
    color: PdfColor.fromInt(slide.background ?? 0xFFFFFFFF),
    child: pw.Stack(
      children: [
        for (final s in slide.shapes)
          pw.Positioned(
            left: s.x,
            top: s.y,
            child: pw.SizedBox(
              width: math.max(s.width, 1),
              height: math.max(s.height, 1),
              child: _slideShape(s, ctx),
            ),
          ),
      ],
    ),
  );
}

pw.Widget _slideShape(SlideShape s, _PdfCtx ctx) {
  if (s.image != null) {
    try {
      return pw.Image(pw.MemoryImage(s.image!), fit: pw.BoxFit.fill);
    } catch (_) {
      return pw.SizedBox();
    }
  }
  if (s.table != null) {
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
      children: [
        for (final row in s.table!)
          pw.TableRow(
            children: [
              for (final cell in row)
                pw.Padding(
                  padding: const pw.EdgeInsets.all(3),
                  child: pw.Text(cell, style: const pw.TextStyle(fontSize: 10)),
                ),
            ],
          ),
      ],
    );
  }
  return pw.Container(
    decoration: pw.BoxDecoration(
      color: s.fill == null ? null : PdfColor.fromInt(s.fill!),
      border: s.border == null
          ? null
          : pw.Border.all(color: PdfColor.fromInt(s.border!), width: 1),
    ),
    padding: const pw.EdgeInsets.all(4),
    alignment: s.verticalCenter
        ? pw.Alignment.centerLeft
        : pw.Alignment.topLeft,
    child: pw.ClipRect(
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        mainAxisSize: pw.MainAxisSize.min,
        children: [for (final p in s.paragraphs) _paragraph(p, ctx)],
      ),
    ),
  );
}

void _addSheet(
  pw.Document pdf,
  SheetData sheet,
  _PdfCtx ctx, {
  required bool multiSheet,
}) {
  const maxRows = 3000;
  const colsPerChunk = 8;
  final rows = sheet.rows.length > maxRows
      ? sheet.rows.sublist(0, maxRows)
      : sheet.rows;
  final cols = sheet.columnCount;
  for (var start = 0; start < cols; start += colsPerChunk) {
    final end = math.min(start + colsPerChunk, cols);
    final header = [for (var c = start; c < end; c++) columnName(c)];
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(28),
        maxPages: 1000,
        header: (_) => pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 6),
          child: pw.Text(
            [
              if (multiSheet) sheet.name,
              if (cols > colsPerChunk) 'Columns ${header.first}–${header.last}',
            ].join('  ·  '),
            style: pw.TextStyle(font: ctx.bold, fontSize: 10),
          ),
        ),
        build: (_) => [
          pw.TableHelper.fromTextArray(
            headers: header,
            data: [
              for (final r in rows) [for (var c = start; c < end; c++) r[c]],
            ],
            headerStyle: pw.TextStyle(font: ctx.bold, fontSize: 8),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
            cellAlignment: pw.Alignment.centerLeft,
            border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 3,
              vertical: 2,
            ),
          ),
          if (sheet.rows.length > maxRows || sheet.truncated)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6),
              child: pw.Text(
                'Large sheet: only the first ${rows.length} rows are included.',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ),
        ],
      ),
    );
  }
}
