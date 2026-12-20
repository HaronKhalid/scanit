import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:pdfx/pdfx.dart' as pdfx;

import '../scanner/document_importer.dart' show pdfRenderingSupported;

/// One rasterized PDF page.
class RenderedPage {
  const RenderedPage({
    required this.jpeg,
    required this.widthPt,
    required this.heightPt,
  });

  final Uint8List jpeg;

  /// Original page size in PDF points.
  final double widthPt;
  final double heightPt;
}

/// Renders PDF pages to JPEG. Abstracted so tests can run without the
/// native renderer.
abstract interface class PdfPageRasterizer {
  Future<int> pageCount(String pdfPath);

  /// Renders the given zero-based [pages] (all pages when null) at [dpi].
  Future<List<RenderedPage>> render(
    String pdfPath, {
    required double dpi,
    int jpegQuality = 80,
    List<int>? pages,
    void Function(int done, int total)? onProgress,
  });
}

/// Default rasterizer backed by `pdfx` (PDFium on Android).
class PdfxPageRasterizer implements PdfPageRasterizer {
  const PdfxPageRasterizer();

  void _ensureSupported() {
    if (!pdfRenderingSupported) {
      throw UnsupportedError('PDF rendering is not available on this device.');
    }
  }

  @override
  Future<int> pageCount(String pdfPath) async {
    _ensureSupported();
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    try {
      return doc.pagesCount;
    } finally {
      await doc.close();
    }
  }

  @override
  Future<List<RenderedPage>> render(
    String pdfPath, {
    required double dpi,
    int jpegQuality = 80,
    List<int>? pages,
    void Function(int done, int total)? onProgress,
  }) async {
    _ensureSupported();
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    try {
      final indices = pages ?? List.generate(doc.pagesCount, (i) => i);
      final out = <RenderedPage>[];
      for (var k = 0; k < indices.length; k++) {
        final page = await doc.getPage(indices[k] + 1);
        try {
          final scale = dpi / 72;
          // Cap the longest side to keep memory bounded on huge pages.
          final longest = math.max(page.width, page.height) * scale;
          final capped = longest > 4000 ? scale * 4000 / longest : scale;
          final rendered = await page.render(
            width: math.max(1, page.width * capped),
            height: math.max(1, page.height * capped),
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: jpegQuality,
          );
          if (rendered == null) {
            throw StateError('Page ${indices[k] + 1} could not be rendered.');
          }
          out.add(
            RenderedPage(
              jpeg: rendered.bytes,
              widthPt: page.width,
              heightPt: page.height,
            ),
          );
        } finally {
          await page.close();
        }
        onProgress?.call(k + 1, indices.length);
      }
      return out;
    } finally {
      await doc.close();
    }
  }
}

final pdfPageRasterizerProvider = Provider<PdfPageRasterizer>(
  (ref) => const PdfxPageRasterizer(),
);

/// Compression presets for the Compress tool.
enum CompressionLevel {
  light('Light', 'Best quality, smaller file', 150, 78),
  recommended('Recommended', 'Good quality, much smaller', 110, 62),
  extreme('Extreme', 'Smallest file, lower quality', 80, 45);

  const CompressionLevel(this.label, this.description, this.dpi, this.quality);

  final String label;
  final String description;
  final double dpi;
  final int quality;
}

/// Page sizes for Image to PDF.
enum ImagePageSize {
  a4('A4'),
  letter('Letter'),
  fit('Fit image');

  const ImagePageSize(this.label);
  final String label;
}

/// Parses page selections such as `1-3, 5, 8-` into sorted 1-based pages.
///
/// Throws [FormatException] with a user-facing message on bad input.
List<int> parsePageSelection(String input, int pageCount) {
  final text = input.replaceAll(' ', '');
  if (text.isEmpty) throw const FormatException('Enter the pages to use.');
  final pages = <int>{};
  for (final part in text.split(',')) {
    if (part.isEmpty) continue;
    final m = RegExp(r'^(\d*)(-?)(\d*)$').firstMatch(part);
    if (m == null) throw FormatException('"$part" is not a valid page range.');
    final hasDash = m.group(2) == '-';
    final a = m.group(1)!.isEmpty ? null : int.parse(m.group(1)!);
    final b = m.group(3)!.isEmpty ? null : int.parse(m.group(3)!);
    final start = a ?? (hasDash ? 1 : null);
    final end = hasDash ? (b ?? pageCount) : a;
    if (start == null || end == null) {
      throw FormatException('"$part" is not a valid page range.');
    }
    if (start < 1 || end > pageCount || start > end) {
      throw FormatException('"$part" is outside this document (1–$pageCount).');
    }
    for (var p = start; p <= end; p++) {
      pages.add(p);
    }
  }
  if (pages.isEmpty) throw const FormatException('Enter the pages to use.');
  return pages.toList()..sort();
}

/// Splits [pageCount] pages into chunks of [every] pages (1-based ranges).
List<List<int>> chunkPages(int pageCount, int every) {
  final n = math.max(1, every);
  return [
    for (var s = 1; s <= pageCount; s += n) [s, math.min(s + n - 1, pageCount)],
  ];
}

/// Reads the number of pages of a PDF on disk (off the UI thread).
Future<int> readPdfPageCount(String path) => Isolate.run(
  () => pdoc.PdfDocument.open(File(path).readAsBytesSync()).pageCount,
);

/// Builds a PDF from already rendered JPEG pages, keeping each page's
/// original size. Runs in an isolate.
Future<Uint8List> buildPdfFromRenderedPages(
  List<RenderedPage> pages, {
  String title = 'Document',
}) {
  return Isolate.run(() async {
    final doc = pw.Document(title: title, creator: 'ScanIt', compress: true);
    for (final p in pages) {
      final image = pw.MemoryImage(p.jpeg);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(p.widthPt, p.heightPt),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(image, fit: pw.BoxFit.fill),
        ),
      );
    }
    return doc.save();
  });
}

/// Builds a PDF from image files (JPEG/PNG/WebP...). Each image is decoded,
/// orientation-corrected and re-encoded as JPEG. Runs in an isolate.
Future<Uint8List> buildPdfFromImages(
  List<String> imagePaths, {
  ImagePageSize pageSize = ImagePageSize.a4,
  double marginPt = 24,
  String title = 'Images',
}) {
  return Isolate.run(() async {
    final doc = pw.Document(title: title, creator: 'ScanIt', compress: true);
    var added = 0;
    for (final path in imagePaths) {
      final raw = File(path).readAsBytesSync();
      var decoded = img.decodeImage(raw);
      if (decoded == null) continue;
      decoded = img.bakeOrientation(decoded);
      const maxSide = 3000;
      if (math.max(decoded.width, decoded.height) > maxSide) {
        decoded = decoded.width >= decoded.height
            ? img.copyResize(decoded, width: maxSide)
            : img.copyResize(decoded, height: maxSide);
      }
      final jpeg = Uint8List.fromList(img.encodeJpg(decoded, quality: 85));
      final image = pw.MemoryImage(jpeg);
      final landscape = decoded.width > decoded.height;
      final PdfPageFormat format;
      double margin = marginPt;
      switch (pageSize) {
        case ImagePageSize.a4:
          format = landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
        case ImagePageSize.letter:
          format = landscape
              ? PdfPageFormat.letter.landscape
              : PdfPageFormat.letter;
        case ImagePageSize.fit:
          // 1 px = 0.75 pt (96 dpi), capped to a sensible page size.
          final scale = math.min(
            1.0,
            1400 / math.max(decoded.width, decoded.height),
          );
          format = PdfPageFormat(
            decoded.width * 0.75 * scale,
            decoded.height * 0.75 * scale,
          );
          margin = 0;
      }
      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.all(margin),
          build: (_) =>
              pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
        ),
      );
      added++;
    }
    if (added == 0) {
      throw const FormatException('None of the selected images could be read.');
    }
    return doc.save();
  });
}

/// Human-readable size (e.g. "1.4 MB").
String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
