import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:arabic_reshaper/arabic_reshaper.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../../core/models/models.dart';

/// Preloaded TTF font bytes passed from the main isolate into `Isolate.run`
/// so background workers never touch `rootBundle`.
class PdfExportFontBundle {
  const PdfExportFontBundle({
    required this.interRegularBytes,
    required this.notoNaskhArabicBytes,
  });

  final Uint8List interRegularBytes;
  final Uint8List notoNaskhArabicBytes;

  static Future<PdfExportFontBundle> loadFromAssets() async {
    final interData = await rootBundle.load('assets/fonts/Inter-Regular.ttf');
    final notoData = await rootBundle.load(
      'assets/fonts/NotoNaskhArabic-Regular.ttf',
    );
    return PdfExportFontBundle(
      interRegularBytes: interData.buffer.asUint8List(
        interData.offsetInBytes,
        interData.lengthInBytes,
      ),
      notoNaskhArabicBytes: notoData.buffer.asUint8List(
        notoData.offsetInBytes,
        notoData.lengthInBytes,
      ),
    );
  }
}

/// Configuration for PDF export.
class PdfExportOptions {
  const PdfExportOptions({
    this.searchableOcr = true,
    this.aspectMatched = true,
    this.watermark,
  });

  final bool searchableOcr;
  final bool aspectMatched;
  final WatermarkConfig? watermark;
}

class _BuildPdfPayload {
  const _BuildPdfPayload({
    required this.title,
    required this.pages,
    required this.pageImageBytes,
    required this.ocrResults,
    required this.signaturePngs,
    required this.fonts,
    required this.options,
  });

  final String title;
  final List<ScanPage> pages;
  final Map<String, Uint8List> pageImageBytes;
  final Map<String, OcrPageResult> ocrResults;
  final Map<String, Uint8List> signaturePngs;
  final PdfExportFontBundle fonts;
  final PdfExportOptions options;
}

class _InjectOcrPayload {
  const _InjectOcrPayload({
    required this.sourcePdfBytes,
    required this.ocrByPageIndex,
    required this.fonts,
  });

  final Uint8List sourcePdfBytes;
  final Map<int, OcrPageResult> ocrByPageIndex;
  final PdfExportFontBundle fonts;
}

class _ExistingPdfAnnotatePayload {
  const _ExistingPdfAnnotatePayload({
    required this.sourcePdfBytes,
    required this.annotations,
    required this.watermark,
    required this.signaturePngs,
    required this.fonts,
  });

  final Uint8List sourcePdfBytes;
  final Map<int, List<PageAnnotation>> annotations;
  final WatermarkConfig? watermark;
  final Map<String, Uint8List> signaturePngs;
  final PdfExportFontBundle fonts;
}

/// Generates searchable PDFs from scanned pages and injects invisible Unicode
/// OCR layers (`Tr 3`) onto existing PDFs inside a background `Isolate`.
class PdfExportService {
  const PdfExportService();

  /// Exports [document] and its [pages] into a PDF byte buffer inside
  /// `Isolate.run(...)`.
  ///
  /// When [pageImages] is omitted, images are loaded from disk by resolving
  /// each page's `processedRelPath` (or `originalRelPath`) against
  /// [vaultRootPath].
  Future<Uint8List> exportToBytes({
    required ScanDocument document,
    required List<ScanPage> pages,
    required PdfExportFontBundle fonts,
    Map<String, OcrPageResult> ocrResults = const {},
    Map<String, Uint8List>? pageImages,
    Map<String, Uint8List> signaturePngs = const {},
    String? vaultRootPath,
    PdfExportOptions options = const PdfExportOptions(),
    bool useIsolate = true,
  }) async {
    final resolvedImages = <String, Uint8List>{...?pageImages};
    if (vaultRootPath != null) {
      for (final page in pages) {
        if (resolvedImages.containsKey(page.id)) continue;
        final rel = page.processedRelPath.isNotEmpty
            ? page.processedRelPath
            : page.originalRelPath;
        if (rel.isEmpty) continue;
        final file = File(_joinPosix(vaultRootPath, rel));
        if (file.existsSync()) {
          resolvedImages[page.id] = await file.readAsBytes();
        }
      }
    }

    final payload = _BuildPdfPayload(
      title: document.title,
      pages: pages,
      pageImageBytes: resolvedImages,
      ocrResults: ocrResults,
      signaturePngs: signaturePngs,
      fonts: fonts,
      options: options,
    );

    if (!useIsolate) {
      return _buildSearchablePdf(payload);
    }
    return Isolate.run(() => _buildSearchablePdf(payload));
  }

  /// Exports [document] and writes the result atomically to [outputPath].
  Future<File> exportToFile({
    required ScanDocument document,
    required List<ScanPage> pages,
    required PdfExportFontBundle fonts,
    required String outputPath,
    Map<String, OcrPageResult> ocrResults = const {},
    Map<String, Uint8List>? pageImages,
    Map<String, Uint8List> signaturePngs = const {},
    String? vaultRootPath,
    PdfExportOptions options = const PdfExportOptions(),
    bool useIsolate = true,
  }) async {
    final bytes = await exportToBytes(
      document: document,
      pages: pages,
      fonts: fonts,
      ocrResults: ocrResults,
      pageImages: pageImages,
      signaturePngs: signaturePngs,
      vaultRootPath: vaultRootPath,
      options: options,
      useIsolate: useIsolate,
    );
    return _writeFileAtomic(outputPath, bytes);
  }

  /// Injects an invisible Unicode `Tr 3` OCR text layer onto an existing PDF
  /// using `pdf_document`'s `PdfEmbeddedFont.parse` + `ContentWriter`
  /// (never `PdfEditor.injectTextLayer`, which degrades non-Latin-1 to `?`).
  Future<Uint8List> injectOcrLayerToPdfBytes({
    required Uint8List sourcePdfBytes,
    required Map<int, OcrPageResult> ocrByPageIndex,
    required PdfExportFontBundle fonts,
    bool useIsolate = true,
  }) {
    final payload = _InjectOcrPayload(
      sourcePdfBytes: sourcePdfBytes,
      ocrByPageIndex: ocrByPageIndex,
      fonts: fonts,
    );
    if (!useIsolate) {
      return _injectOcrLayerInIsolate(payload);
    }
    return Isolate.run(() => _injectOcrLayerInIsolate(payload));
  }

  Future<File> injectOcrLayerToPdfFile({
    required String sourcePdfPath,
    required String outputPath,
    required Map<int, OcrPageResult> ocrByPageIndex,
    required PdfExportFontBundle fonts,
    bool useIsolate = true,
  }) async {
    final sourceBytes = await File(sourcePdfPath).readAsBytes();
    final updatedBytes = await injectOcrLayerToPdfBytes(
      sourcePdfBytes: sourceBytes,
      ocrByPageIndex: ocrByPageIndex,
      fonts: fonts,
      useIsolate: useIsolate,
    );
    return _writeFileAtomic(outputPath, updatedBytes);
  }

  /// Flattens [annotations] and optional [watermark] onto existing PDF bytes
  /// using `pdf_document` + `CosIncrementalUpdater`.
  Future<Uint8List> applyAnnotationsAndWatermarkToPdfBytes({
    required Uint8List sourcePdfBytes,
    required Map<int, List<PageAnnotation>> annotations,
    required PdfExportFontBundle fonts,
    WatermarkConfig? watermark,
    Map<String, Uint8List> signaturePngs = const {},
    bool useIsolate = true,
  }) {
    final payload = _ExistingPdfAnnotatePayload(
      sourcePdfBytes: sourcePdfBytes,
      annotations: annotations,
      watermark: watermark,
      signaturePngs: signaturePngs,
      fonts: fonts,
    );
    if (!useIsolate) {
      return _applyAnnotationsAndWatermarkToPdf(payload);
    }
    return Isolate.run(() => _applyAnnotationsAndWatermarkToPdf(payload));
  }

  /// Returns true when [text] contains characters from Arabic/Urdu blocks.
  static bool containsArabicOrUrdu(String text) {
    for (final rune in text.runes) {
      if ((rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F) ||
          (rune >= 0x08A0 && rune <= 0x08FF) ||
          (rune >= 0xFB50 && rune <= 0xFDFF) ||
          (rune >= 0xFE70 && rune <= 0xFEFF)) {
        return true;
      }
    }
    return false;
  }

  /// Shapes logical Urdu/Arabic text for **visible** PDF rendering only
  /// (annotations and watermarks). Never apply this to `Tr 3` invisible OCR
  /// text layers.
  ///
  /// Reorders bidirectional runs on unshaped runes and applies `ArabicReshaper`
  /// per RTL run before cluster reversal, avoiding `package:bidi`'s
  /// `Normalization._compose` `RangeError` on ligatures such as Lam-Alef
  /// (`U+FEFB`).
  static String shapeVisibleUrdu(String logicalText) {
    if (!containsArabicOrUrdu(logicalText)) return logicalText;
    return _reorderBidiRuns(logicalText, reshapeRtl: true);
  }

  /// Prepares logical Unicode text for invisible `Tr 3` embedded-font PDF
  /// streams using canonical `U+0600..U+06FF` codepoints (no `arabic_reshaper`
  /// presentation forms) while preserving left-to-right digit order for ASCII,
  /// Arabic-Indic (`U+0660..U+0669`), and Extended Arabic-Indic
  /// (`U+06F0..U+06F9`) numerals.
  static String invisibleStreamText(String logicalText) {
    if (!containsArabicOrUrdu(logicalText)) return logicalText;
    return _reorderBidiRuns(logicalText, reshapeRtl: false);
  }
}

enum _BidiRunKind { ltr, rtl, neutral }

bool _isRtlLetterRune(int rune) {
  // Keep Arabic-Indic (U+0660..U+0669) and Extended Arabic-Indic
  // (U+06F0..U+06F9) numerals LTR so digit sequences like "۱۲۳" are not
  // reversed.
  if ((rune >= 0x0660 && rune <= 0x0669) ||
      (rune >= 0x06F0 && rune <= 0x06F9)) {
    return false;
  }
  return (rune >= 0x0590 && rune <= 0x08FF) ||
      (rune >= 0xFB1D && rune <= 0xFDFF) ||
      (rune >= 0xFE70 && rune <= 0xFEFF);
}

bool _isLtrOrNumberRune(int rune) {
  if ((rune >= 0x0030 && rune <= 0x0039) ||
      (rune >= 0x0660 && rune <= 0x0669) ||
      (rune >= 0x06F0 && rune <= 0x06F9)) {
    return true;
  }
  return (rune >= 0x0041 && rune <= 0x005A) ||
      (rune >= 0x0061 && rune <= 0x007A) ||
      (rune >= 0x00C0 && rune <= 0x02AF) ||
      (rune >= 0x0370 && rune <= 0x052F);
}

bool _isArabicCombiningMark(int rune) {
  return (rune >= 0x0610 && rune <= 0x061A) ||
      (rune >= 0x064B && rune <= 0x065F) ||
      rune == 0x0670 ||
      (rune >= 0x06D6 && rune <= 0x06ED);
}

String _reverseGraphemeClusters(String input) {
  final runes = input.runes.toList(growable: false);
  if (runes.length <= 1) return input;
  final clusters = <String>[];
  for (var i = 0; i < runes.length; i++) {
    final buf = StringBuffer()..writeCharCode(runes[i]);
    while (i + 1 < runes.length && _isArabicCombiningMark(runes[i + 1])) {
      i++;
      buf.writeCharCode(runes[i]);
    }
    clusters.add(buf.toString());
  }
  return clusters.reversed.join();
}

String _reorderBidiRuns(String text, {required bool reshapeRtl}) {
  if (text.isEmpty) return text;
  final lines = text.split('\n');
  final outLines = <String>[];

  for (final line in lines) {
    if (line.isEmpty) {
      outLines.add('');
      continue;
    }

    var hasRtl = false;
    var sawStrong = false;
    var firstStrongIsRtl = false;

    final runs = <({_BidiRunKind kind, String text})>[];
    final buf = StringBuffer();
    _BidiRunKind? currentKind;

    void flush() {
      if (currentKind == null || buf.isEmpty) return;
      runs.add((kind: currentKind!, text: buf.toString()));
      buf.clear();
      currentKind = null;
    }

    for (final rune in line.runes) {
      final _BidiRunKind kind;
      if (_isRtlLetterRune(rune)) {
        kind = _BidiRunKind.rtl;
        hasRtl = true;
        if (!sawStrong) {
          sawStrong = true;
          firstStrongIsRtl = true;
        }
      } else if (_isLtrOrNumberRune(rune)) {
        kind = _BidiRunKind.ltr;
        if (!sawStrong) {
          sawStrong = true;
          firstStrongIsRtl = false;
        }
      } else {
        kind = _BidiRunKind.neutral;
      }

      if (currentKind != null && currentKind != kind) {
        flush();
      }
      currentKind = kind;
      buf.writeCharCode(rune);
    }
    flush();

    if (!hasRtl) {
      outLines.add(line);
      continue;
    }

    // Coalesce neutral runs (spaces/punctuation) between two RTL runs so
    // contextual shaping and visual reversal keep RTL phrases together without
    // swallowing spaces adjacent to LTR/number runs.
    final coalesced = <({_BidiRunKind kind, String text})>[];
    for (var i = 0; i < runs.length; i++) {
      final run = runs[i];
      if (run.kind == _BidiRunKind.neutral &&
          coalesced.isNotEmpty &&
          coalesced.last.kind == _BidiRunKind.rtl &&
          i + 1 < runs.length &&
          runs[i + 1].kind == _BidiRunKind.rtl) {
        final prev = coalesced.removeLast();
        coalesced.add((
          kind: _BidiRunKind.rtl,
          text: '${prev.text}${run.text}${runs[i + 1].text}',
        ));
        i++;
      } else {
        coalesced.add(run);
      }
    }

    final orderedRuns = firstStrongIsRtl
        ? coalesced.reversed.toList(growable: false)
        : coalesced;
    final lineBuf = StringBuffer();
    for (final run in orderedRuns) {
      if (run.kind == _BidiRunKind.rtl) {
        final processed = reshapeRtl
            ? ArabicReshaper.instance.reshape(run.text)
            : run.text;
        lineBuf.write(_reverseGraphemeClusters(processed));
      } else {
        lineBuf.write(run.text);
      }
    }
    outLines.add(lineBuf.toString());
  }

  return outLines.join('\n');
}

Future<Uint8List> _buildSearchablePdf(_BuildPdfPayload payload) async {
  final doc = pw.Document(title: payload.title);
  final interFont = pw.Font.ttf(
    ByteData.sublistView(payload.fonts.interRegularBytes),
  );
  final notoFont = pw.Font.ttf(
    ByteData.sublistView(payload.fonts.notoNaskhArabicBytes),
  );

  for (final page in payload.pages) {
    final imgBytes = payload.pageImageBytes[page.id];
    final ocr = payload.options.searchableOcr
        ? payload.ocrResults[page.id]
        : null;
    final annotations = PageAnnotation.listFromJsonString(page.annotationsJson);
    final format = _resolvePageFormat(
      page: page,
      aspectMatched: payload.options.aspectMatched,
    );

    final memImage = imgBytes != null && imgBytes.isNotEmpty
        ? pw.MemoryImage(imgBytes)
        : null;

    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (pwContext) {
          final pdfInter = interFont.getFont(pwContext);
          final pdfNoto = notoFont.getFont(pwContext);
          return pw.Stack(
            children: [
              if (memImage != null)
                pw.Positioned.fill(
                  child: pw.Image(memImage, fit: pw.BoxFit.fill),
                ),
              pw.Positioned.fill(
                child: pw.CustomPaint(
                  painter: (canvas, size) {
                    final pageW = size.x;
                    final pageH = size.y;

                    // 1. Invisible searchable OCR text layer (Tr 3).
                    if (ocr != null) {
                      _paintInvisibleOcrLayer(
                        canvas: canvas,
                        pageW: pageW,
                        pageH: pageH,
                        ocr: ocr,
                        interFont: pdfInter,
                        notoFont: pdfNoto,
                      );
                    }

                    // 2. Flattened annotations.
                    _paintAnnotations(
                      canvas: canvas,
                      pdfDoc: pwContext.document,
                      pageW: pageW,
                      pageH: pageH,
                      annotations: annotations,
                      signaturePngs: payload.signaturePngs,
                      interFont: pdfInter,
                      notoFont: pdfNoto,
                    );

                    // 3. Watermark.
                    final wm = payload.options.watermark;
                    if (wm != null && wm.enabled && wm.text.trim().isNotEmpty) {
                      _paintWatermark(
                        canvas: canvas,
                        pageW: pageW,
                        pageH: pageH,
                        watermark: wm,
                        interFont: pdfInter,
                        notoFont: pdfNoto,
                      );
                    }
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  return doc.save();
}

pdf.PdfPageFormat _resolvePageFormat({
  required ScanPage page,
  required bool aspectMatched,
}) {
  const a4 = pdf.PdfPageFormat.a4;
  if (!aspectMatched || page.width <= 0 || page.height <= 0) {
    return a4;
  }
  final aspect = page.width / page.height;
  if (aspect >= 1.0) {
    // Landscape or square: keep A4 long side or width fitted.
    final w = a4.height;
    final h = w / aspect;
    return pdf.PdfPageFormat(w, h);
  }
  final w = a4.width;
  final h = w / aspect;
  return pdf.PdfPageFormat(w, h);
}

void _paintInvisibleOcrLayer({
  required pdf.PdfGraphics canvas,
  required double pageW,
  required double pageH,
  required OcrPageResult ocr,
  required pdf.PdfFont interFont,
  required pdf.PdfFont notoFont,
}) {
  final words = ocr.words;
  if (words.isEmpty && ocr.fullText.trim().isNotEmpty) {
    final text = ocr.fullText.trim();
    final isUrdu = PdfExportService.containsArabicOrUrdu(text);
    final font = isUrdu ? notoFont : interFont;
    // Canonical U+0600..U+06FF visual glyph order (no arabic_reshaper
    // presentation forms) so /ToUnicode emits canonical codepoints and
    // PdfTextExtractor reconstructs exact logical Unicode.
    final streamText = isUrdu
        ? PdfExportService.invisibleStreamText(text)
        : text;
    canvas.drawString(
      font,
      10,
      streamText,
      12,
      pageH - 24,
      mode: pdf.PdfTextRenderingMode.invisible,
    );
    return;
  }

  for (final word in words) {
    final raw = word.text.trim();
    if (raw.isEmpty) continue;

    final boxW = (word.right - word.left).clamp(0.001, 1.0) * pageW;
    final boxH = (word.bottom - word.top).clamp(0.001, 1.0) * pageH;
    final x = word.left.clamp(0.0, 1.0) * pageW;
    final y = (1.0 - word.bottom.clamp(0.0, 1.0)) * pageH;

    final isUrdu = word.isRtl || PdfExportService.containsArabicOrUrdu(raw);
    final font = isUrdu ? notoFont : interFont;
    final streamText = isUrdu ? PdfExportService.invisibleStreamText(raw) : raw;
    final fontSize = boxH.clamp(4.0, pageH);
    final metrics = font.stringMetrics(streamText) * fontSize;
    final scale = metrics.width > 0
        ? (boxW / metrics.width).clamp(0.1, 10.0)
        : 1.0;

    // Canonical U+0600..U+06FF codepoints only — never apply arabic_reshaper
    // presentation forms inside the invisible Tr 3 search layer.
    canvas.drawString(
      font,
      fontSize,
      streamText,
      x,
      y,
      scale: scale,
      mode: pdf.PdfTextRenderingMode.invisible,
    );
  }
}

void _paintAnnotations({
  required pdf.PdfGraphics canvas,
  required pdf.PdfDocument pdfDoc,
  required double pageW,
  required double pageH,
  required List<PageAnnotation> annotations,
  required Map<String, Uint8List> signaturePngs,
  required pdf.PdfFont interFont,
  required pdf.PdfFont notoFont,
}) {
  for (final ann in annotations) {
    switch (ann) {
      case HighlightAnnotation():
        canvas.saveContext();
        canvas.setGraphicState(
          pdf.PdfGraphicState(fillOpacity: ann.opacity.clamp(0.05, 1.0)),
        );
        canvas.setFillColor(_pdfColorFromArgb(ann.colorHex));
        for (final r in ann.rects) {
          final x = r.left * pageW;
          final y = (1.0 - r.bottom) * pageH;
          final w = r.width * pageW;
          final h = r.height * pageH;
          if (w > 0 && h > 0) {
            canvas.drawRect(x, y, w, h);
          }
        }
        canvas.fillPath();
        canvas.restoreContext();
      case InkAnnotation():
        canvas.saveContext();
        canvas
          ..setStrokeColor(_pdfColorFromArgb(ann.colorHex))
          ..setLineWidth(ann.strokeWidth)
          ..setLineCap(pdf.PdfLineCap.round)
          ..setLineJoin(pdf.PdfLineJoin.round);
        for (final stroke in ann.strokes) {
          if (stroke.points.isEmpty) continue;
          final first = stroke.points.first;
          canvas.moveTo(first.x * pageW, (1.0 - first.y) * pageH);
          if (stroke.points.length == 1) {
            canvas.lineTo(first.x * pageW + 0.1, (1.0 - first.y) * pageH);
          } else {
            for (var i = 1; i < stroke.points.length; i++) {
              final pt = stroke.points[i];
              canvas.lineTo(pt.x * pageW, (1.0 - pt.y) * pageH);
            }
          }
          canvas.strokePath();
        }
        canvas.restoreContext();
      case TextAnnotation():
        final isUrdu =
            ann.isRtl || PdfExportService.containsArabicOrUrdu(ann.text);
        final font = isUrdu ? notoFont : interFont;
        final textToDraw = isUrdu
            ? PdfExportService.shapeVisibleUrdu(ann.text)
            : ann.text;
        final x = ann.x.clamp(0.0, 1.0) * pageW;
        final y = (1.0 - ann.y.clamp(0.0, 1.0)) * pageH;
        canvas.saveContext();
        canvas.setFillColor(_pdfColorFromArgb(ann.colorHex));
        canvas.drawString(font, ann.fontSize, textToDraw, x, y);
        canvas.restoreContext();
      case ShapeAnnotation():
        final x = ann.rect.left * pageW;
        final y = (1.0 - ann.rect.bottom) * pageH;
        final w = ann.rect.width * pageW;
        final h = ann.rect.height * pageH;
        canvas.saveContext();
        canvas
          ..setStrokeColor(_pdfColorFromArgb(ann.colorHex))
          ..setLineWidth(ann.strokeWidth);
        if (ann.shapeType == AnnotationShapeType.rectangle) {
          canvas.drawRect(x, y, w, h);
          canvas.strokePath();
        } else {
          // Arrow from top-left (x, y + h) to bottom-right (x + w, y).
          final x1 = x;
          final y1 = y + h;
          final x2 = x + w;
          final y2 = y;
          canvas.drawLine(x1, y1, x2, y2);
          final angle = math.atan2(y2 - y1, x2 - x1);
          const headLen = 10.0;
          const headAngle = math.pi / 6;
          canvas.drawLine(
            x2,
            y2,
            x2 - headLen * math.cos(angle - headAngle),
            y2 - headLen * math.sin(angle - headAngle),
          );
          canvas.drawLine(
            x2,
            y2,
            x2 - headLen * math.cos(angle + headAngle),
            y2 - headLen * math.sin(angle + headAngle),
          );
          canvas.strokePath();
        }
        canvas.restoreContext();
      case SignatureAnnotation():
        final pngBytes = signaturePngs[ann.signatureAssetId];
        if (pngBytes == null || pngBytes.isEmpty) continue;
        final pdfImg = pdf.PdfImage.file(pdfDoc, bytes: pngBytes);
        final x = ann.rect.left * pageW;
        final y = (1.0 - ann.rect.bottom) * pageH;
        final w = ann.rect.width * pageW;
        final h = ann.rect.height * pageH;
        if (w > 0 && h > 0) {
          canvas.drawImage(pdfImg, x, y, w, h);
        }
    }
  }
}

void _paintWatermark({
  required pdf.PdfGraphics canvas,
  required double pageW,
  required double pageH,
  required WatermarkConfig watermark,
  required pdf.PdfFont interFont,
  required pdf.PdfFont notoFont,
}) {
  final isUrdu = PdfExportService.containsArabicOrUrdu(watermark.text);
  final font = isUrdu ? notoFont : interFont;
  final display = isUrdu
      ? PdfExportService.shapeVisibleUrdu(watermark.text)
      : watermark.text;
  final metrics = font.stringMetrics(display) * watermark.fontSize;
  final textW = metrics.width;
  final textH = watermark.fontSize;
  final rad = watermark.angleDegrees * math.pi / 180.0;

  canvas.saveContext();
  canvas.setGraphicState(
    pdf.PdfGraphicState(fillOpacity: watermark.opacity.clamp(0.05, 0.85)),
  );
  canvas.setFillColor(_pdfColorFromArgb(watermark.colorHex));

  void drawAtCenter(double cx, double cy) {
    canvas.saveContext();
    final m = Matrix4.identity()
      ..translateByDouble(cx, cy, 0, 1)
      ..rotateZ(rad);
    canvas.setTransform(m);
    canvas.drawString(
      font,
      watermark.fontSize,
      display,
      -textW / 2,
      -textH / 4,
    );
    canvas.restoreContext();
  }

  if (watermark.tiled) {
    final stepX = math.max(textW * 1.6, 160.0);
    final stepY = math.max(textH * 3.5, 140.0);
    for (var cy = stepY * 0.5; cy < pageH; cy += stepY) {
      for (var cx = stepX * 0.5; cx < pageW; cx += stepX) {
        drawAtCenter(cx, cy);
      }
    }
  } else {
    drawAtCenter(pageW / 2, pageH / 2);
  }

  canvas.restoreContext();
}

pdf.PdfColor _pdfColorFromArgb(int argb) {
  final r = ((argb >> 16) & 0xFF) / 255.0;
  final g = ((argb >> 8) & 0xFF) / 255.0;
  final b = (argb & 0xFF) / 255.0;
  return pdf.PdfColor(r, g, b);
}

Future<Uint8List> _injectOcrLayerInIsolate(_InjectOcrPayload payload) async {
  final doc = pdoc.PdfDocument.open(payload.sourcePdfBytes);
  final updater = CosIncrementalUpdater(doc.cos);

  for (final entry in payload.ocrByPageIndex.entries) {
    final pageIndex = entry.key;
    if (pageIndex < 0 || pageIndex >= doc.pageCount) continue;
    final ocr = entry.value;
    if (ocr.words.isEmpty && ocr.fullText.trim().isEmpty) continue;

    final page = doc.page(pageIndex);
    final box = page.cropBox;
    final rot = ((page.rotation % 360) + 360) % 360;
    final visualW = (rot == 90 || rot == 270) ? box.height : box.width;
    final visualH = (rot == 90 || rot == 270) ? box.width : box.height;

    final resObj = page.dict['Resources'];
    final resolvedRes = resObj == null ? null : doc.cos.resolve(resObj);
    final CosDictionary resDict;
    if (resolvedRes is CosDictionary && resObj is! CosReference) {
      resDict = resolvedRes;
    } else {
      resDict = CosDictionary({
        if (resolvedRes is CosDictionary) ...resolvedRes.entries,
        if (resolvedRes is! CosDictionary) ...page.resources.entries,
      });
      page.dict['Resources'] = resDict;
    }

    final fontsObj = resDict['Font'];
    final resolvedFonts = doc.cos.resolve(fontsObj);
    final CosDictionary fontDict;
    if (resolvedFonts is CosDictionary && fontsObj is! CosReference) {
      fontDict = resolvedFonts;
    } else {
      fontDict = CosDictionary({
        if (resolvedFonts is CosDictionary) ...resolvedFonts.entries,
      });
      resDict['Font'] = fontDict;
    }

    String pickFreeFontName(String base) {
      var idx = 0;
      while (fontDict.containsKey('$base$idx')) {
        idx++;
      }
      return '$base$idx';
    }

    final inter = pdoc.PdfEmbeddedFont.parse(
      payload.fonts.interRegularBytes,
      resourceName: pickFreeFontName('OcrInter'),
    );
    final noto = pdoc.PdfEmbeddedFont.parse(
      payload.fonts.notoNaskhArabicBytes,
      resourceName: pickFreeFontName('OcrNoto'),
    );

    var usedInter = false;
    var usedNoto = false;

    final w = pdoc.ContentWriter()..save();
    // Map visual (0..visualW, 0..visualH) origin bottom-left onto rotated
    // page cropBox (exact inverse of PdfSearchService.transformPdfRectToNormalized).
    switch (rot) {
      case 90:
        w.concatMatrix(0, 1, -1, 0, box.right, box.bottom);
      case 180:
        w.concatMatrix(-1, 0, 0, -1, box.right, box.top);
      case 270:
        w.concatMatrix(0, -1, 1, 0, box.left, box.top);
      default:
        w.concatMatrix(1, 0, 0, 1, box.left, box.bottom);
    }

    final words = ocr.words.isNotEmpty
        ? ocr.words
        : [
            OcrWordBox(
              text: ocr.fullText.trim(),
              left: 0.05,
              top: 0.05,
              right: 0.95,
              bottom: 0.10,
              confidence: 100,
              isRtl: PdfExportService.containsArabicOrUrdu(ocr.fullText),
            ),
          ];

    for (final word in words) {
      final raw = word.text.trim();
      if (raw.isEmpty) continue;

      final isUrdu = word.isRtl || PdfExportService.containsArabicOrUrdu(raw);
      final font = isUrdu ? noto : inter;
      if (isUrdu) {
        usedNoto = true;
      } else {
        usedInter = true;
      }

      final wordW = (word.right - word.left).clamp(0.001, 1.0) * visualW;
      final wordH = (word.bottom - word.top).clamp(0.001, 1.0) * visualH;
      final x = word.left.clamp(0.0, 1.0) * visualW;
      final y = (1.0 - word.bottom.clamp(0.0, 1.0)) * visualH;

      final streamText = isUrdu
          ? PdfExportService.invisibleStreamText(raw)
          : raw;
      final fontSize = wordH.clamp(4.0, visualH);
      final baselineY = y + fontSize * 0.25;
      final naturalW = font.measure(streamText, fontSize);
      final tz = naturalW > 0
          ? (wordW / naturalW * 100.0).clamp(10.0, 1000.0)
          : 100.0;

      // Canonical U+0600..U+06FF in Tr 3 + /ActualText span so copy/search
      // extracts logical Unicode cleanly.
      final hex = font.encodeHex(streamText);
      w
        ..beginActualText(raw)
        ..beginText()
        ..op('Tr', [3])
        ..font(font.resourceName, fontSize)
        ..horizontalScale(tz)
        ..textAt(x, baselineY)
        ..showGlyphHex(hex)
        ..endText()
        ..endMarkedContent();
    }
    w.restore();

    if (usedInter) {
      final built = inter.buildResource(updater.addObject);
      fontDict.entries.addAll(built.entries);
    }
    if (usedNoto) {
      final built = noto.buildResource(updater.addObject);
      fontDict.entries.addAll(built.entries);
    }

    final contentBytes = w.takeBytes();
    final qOpenBytes = Uint8List.fromList('q\n'.codeUnits);
    final qCloseBytes = Uint8List.fromList('Q\n'.codeUnits);
    final existing = page.dict['Contents'];
    final existingItems = switch (doc.cos.resolve(existing)) {
      CosArray(:final items) => List<CosObject>.of(items),
      CosStream() => <CosObject>[existing!],
      _ => <CosObject>[],
    };
    page.dict['Contents'] = CosArray([
      updater.addObject(
        CosStream(
          CosDictionary({'Length': CosInteger(qOpenBytes.length)}),
          qOpenBytes,
        ),
      ),
      ...existingItems,
      updater.addObject(
        CosStream(
          CosDictionary({'Length': CosInteger(qCloseBytes.length)}),
          qCloseBytes,
        ),
      ),
      updater.addObject(
        CosStream(
          CosDictionary({'Length': CosInteger(contentBytes.length)}),
          contentBytes,
        ),
      ),
    ]);
    updater.markChanged(page.dict);
  }

  return updater.hasChanges ? updater.save() : payload.sourcePdfBytes;
}

Future<Uint8List> _applyAnnotationsAndWatermarkToPdf(
  _ExistingPdfAnnotatePayload payload,
) async {
  final doc = pdoc.PdfDocument.open(payload.sourcePdfBytes);
  final updater = CosIncrementalUpdater(doc.cos);
  final wm = payload.watermark;
  final hasWatermark = wm != null && wm.enabled && wm.text.trim().isNotEmpty;

  final pageIndices = <int>{
    for (final entry in payload.annotations.entries)
      if (entry.value.isNotEmpty) entry.key,
    if (hasWatermark)
      for (var i = 0; i < doc.pageCount; i++) i,
  };
  if (pageIndices.isEmpty) return payload.sourcePdfBytes;

  for (final pageIndex in pageIndices) {
    if (pageIndex < 0 || pageIndex >= doc.pageCount) continue;
    final page = doc.page(pageIndex);
    final pageAnns = payload.annotations[pageIndex] ?? const [];
    if (pageAnns.isEmpty && !hasWatermark) continue;

    final resObj = page.dict['Resources'];
    final resolvedRes = resObj == null ? null : doc.cos.resolve(resObj);
    final CosDictionary resDict;
    if (resolvedRes is CosDictionary && resObj is! CosReference) {
      resDict = resolvedRes;
    } else {
      resDict = CosDictionary({
        if (resolvedRes is CosDictionary) ...resolvedRes.entries,
        if (resolvedRes is! CosDictionary) ...page.resources.entries,
      });
      page.dict['Resources'] = resDict;
    }

    CosDictionary subDict(String key) {
      final obj = resDict[key];
      final existing = obj == null ? null : doc.cos.resolve(obj);
      if (existing is CosDictionary && obj is! CosReference) {
        return existing;
      }
      final copy = CosDictionary({
        if (existing is CosDictionary) ...existing.entries,
      });
      resDict[key] = copy;
      return copy;
    }

    String freeName(CosDictionary dict, String prefix) {
      var idx = 0;
      while (dict.containsKey('$prefix$idx')) {
        idx++;
      }
      return '$prefix$idx';
    }

    final fontDict = subDict('Font');
    final gsDict = subDict('ExtGState');
    final xobjDict = subDict('XObject');

    final inter = pdoc.PdfEmbeddedFont.parse(
      payload.fonts.interRegularBytes,
      resourceName: freeName(fontDict, 'WmInter'),
    );
    final noto = pdoc.PdfEmbeddedFont.parse(
      payload.fonts.notoNaskhArabicBytes,
      resourceName: freeName(fontDict, 'WmNoto'),
    );
    var usedInter = false;
    var usedNoto = false;

    final crop = page.cropBox;
    final rot = ((page.rotation % 360) + 360) % 360;
    final visualW = (rot == 90 || rot == 270) ? crop.height : crop.width;
    final visualH = (rot == 90 || rot == 270) ? crop.width : crop.height;

    final w = pdoc.ContentWriter()..save();
    switch (rot) {
      case 90:
        w.concatMatrix(0, 1, -1, 0, crop.right, crop.bottom);
      case 180:
        w.concatMatrix(-1, 0, 0, -1, crop.right, crop.top);
      case 270:
        w.concatMatrix(0, -1, 1, 0, crop.left, crop.top);
      default:
        w.concatMatrix(1, 0, 0, 1, crop.left, crop.bottom);
    }

    String addAlpha(double opacity) {
      final name = freeName(gsDict, 'WmGs');
      final a = opacity.clamp(0.05, 1.0);
      gsDict[name] = updater.addObject(
        CosDictionary({
          'Type': const CosName('ExtGState'),
          'ca': CosReal(a),
          'CA': CosReal(a),
        }),
      );
      return name;
    }

    for (final ann in pageAnns) {
      switch (ann) {
        case HighlightAnnotation():
          if (ann.rects.isEmpty) continue;
          w
            ..save()
            ..extGState(addAlpha(ann.opacity))
            ..fillColor(ann.colorHex & 0xFFFFFF);
          for (final r in ann.rects) {
            final rw = r.width * visualW;
            final rh = r.height * visualH;
            if (rw > 0 && rh > 0) {
              w.rect(r.left * visualW, (1.0 - r.bottom) * visualH, rw, rh);
            }
          }
          w
            ..fill()
            ..restore();
        case InkAnnotation():
          w
            ..save()
            ..roundLines()
            ..strokeColor(ann.colorHex & 0xFFFFFF)
            ..lineWidth(ann.strokeWidth.clamp(0.5, 24.0));
          for (final stroke in ann.strokes) {
            if (stroke.points.isEmpty) continue;
            final f = stroke.points.first;
            w.moveTo(f.x * visualW, (1.0 - f.y) * visualH);
            if (stroke.points.length == 1) {
              w.lineTo(f.x * visualW + 0.1, (1.0 - f.y) * visualH);
            } else {
              for (var i = 1; i < stroke.points.length; i++) {
                final pt = stroke.points[i];
                w.lineTo(pt.x * visualW, (1.0 - pt.y) * visualH);
              }
            }
            w.stroke();
          }
          w.restore();
        case TextAnnotation():
          final text = ann.text;
          if (text.trim().isEmpty) continue;
          final isUrdu =
              ann.isRtl || PdfExportService.containsArabicOrUrdu(text);
          final font = isUrdu ? noto : inter;
          if (isUrdu) {
            usedNoto = true;
          } else {
            usedInter = true;
          }
          final display = isUrdu
              ? PdfExportService.shapeVisibleUrdu(text)
              : text;
          final hex = font.encodeHex(display);
          w
            ..save()
            ..beginActualText(text)
            ..beginText()
            ..font(font.resourceName, ann.fontSize.clamp(6.0, 96.0))
            ..fillColor(ann.colorHex & 0xFFFFFF)
            ..textAt(ann.x * visualW, (1.0 - ann.y) * visualH)
            ..showGlyphHex(hex)
            ..endText()
            ..endMarkedContent()
            ..restore();
        case ShapeAnnotation():
          final sx = ann.rect.left * visualW;
          final sy = (1.0 - ann.rect.bottom) * visualH;
          final sw = ann.rect.width * visualW;
          final sh = ann.rect.height * visualH;
          w
            ..save()
            ..roundLines()
            ..strokeColor(ann.colorHex & 0xFFFFFF)
            ..lineWidth(ann.strokeWidth.clamp(0.5, 24.0));
          if (ann.shapeType == AnnotationShapeType.rectangle) {
            w
              ..rect(sx, sy, sw, sh)
              ..stroke();
          } else {
            w
              ..moveTo(sx, sy + sh)
              ..lineTo(sx + sw, sy)
              ..stroke();
          }
          w.restore();
        case SignatureAnnotation():
          final png = payload.signaturePngs[ann.signatureAssetId];
          if (png == null || png.isEmpty) continue;
          final img = pdoc.PdfEmbeddableImage.decode(png);
          final sx = ann.rect.left * visualW;
          final sy = (1.0 - ann.rect.bottom) * visualH;
          final sw = ann.rect.width * visualW;
          final sh = ann.rect.height * visualH;
          if (sw > 0 && sh > 0) {
            final imName = freeName(xobjDict, 'WmSig');
            xobjDict[imName] = updater.addObject(
              img.toXObject((s) => updater.addObject(s)),
            );
            w
              ..save()
              ..concatMatrix(sw, 0, 0, sh, sx, sy)
              ..drawXObject(imName)
              ..restore();
          }
      }
    }

    if (hasWatermark) {
      final wmText = wm.text.trim();
      final isUrdu = PdfExportService.containsArabicOrUrdu(wmText);
      final font = isUrdu ? noto : inter;
      if (isUrdu) {
        usedNoto = true;
      } else {
        usedInter = true;
      }
      final display = isUrdu
          ? PdfExportService.shapeVisibleUrdu(wmText)
          : wmText;
      final fontSize = wm.fontSize.clamp(8.0, 120.0);
      final textW = font.measure(display, fontSize);
      final gsName = addAlpha(wm.opacity);
      final rad = wm.angleDegrees * math.pi / 180.0;
      final cosA = math.cos(rad);
      final sinA = math.sin(rad);
      final rgb = wm.colorHex & 0xFFFFFF;
      final hex = font.encodeHex(display);

      void drawAt(double cx, double cy) {
        w
          ..save()
          ..extGState(gsName)
          ..concatMatrix(cosA, sinA, -sinA, cosA, cx, cy)
          ..beginActualText(wmText)
          ..beginText()
          ..font(font.resourceName, fontSize)
          ..fillColor(rgb)
          ..textAt(-textW / 2, -fontSize / 4)
          ..showGlyphHex(hex)
          ..endText()
          ..endMarkedContent()
          ..restore();
      }

      if (wm.tiled) {
        final stepX = math.max(textW * 1.6, 160.0);
        final stepY = math.max(fontSize * 3.5, 140.0);
        for (var cy = stepY * 0.5; cy < visualH; cy += stepY) {
          for (var cx = stepX * 0.5; cx < visualW; cx += stepX) {
            drawAt(cx, cy);
          }
        }
      } else {
        drawAt(visualW / 2, visualH / 2);
      }
    }

    w.restore();

    if (usedInter) {
      fontDict.entries.addAll(inter.buildResource(updater.addObject).entries);
    }
    if (usedNoto) {
      fontDict.entries.addAll(noto.buildResource(updater.addObject).entries);
    }

    final contentBytes = w.takeBytes();
    final qOpenBytes = Uint8List.fromList('q\n'.codeUnits);
    final qCloseBytes = Uint8List.fromList('Q\n'.codeUnits);
    final existing = page.dict['Contents'];
    final existingItems = switch (doc.cos.resolve(existing)) {
      CosArray(:final items) => List<CosObject>.of(items),
      CosStream() => <CosObject>[existing!],
      _ => <CosObject>[],
    };
    page.dict['Contents'] = CosArray([
      updater.addObject(
        CosStream(
          CosDictionary({'Length': CosInteger(qOpenBytes.length)}),
          qOpenBytes,
        ),
      ),
      ...existingItems,
      updater.addObject(
        CosStream(
          CosDictionary({'Length': CosInteger(qCloseBytes.length)}),
          qCloseBytes,
        ),
      ),
      updater.addObject(
        CosStream(
          CosDictionary({'Length': CosInteger(contentBytes.length)}),
          contentBytes,
        ),
      ),
    ]);
    updater.markChanged(page.dict);
  }

  return updater.hasChanges ? updater.save() : payload.sourcePdfBytes;
}

int _pdfTmpSeq = 0;

Future<File> _writeFileAtomic(String outputPath, Uint8List bytes) async {
  final target = File(outputPath);
  await target.parent.create(recursive: true);
  final tmp = File(
    '${target.path}.tmp.$pid.${_pdfTmpSeq++}.${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    const maxAttempts = 8;
    for (var attempt = 1; ; attempt++) {
      try {
        if (target.existsSync()) {
          await target.delete();
        }
        return await tmp.rename(target.path);
      } on FileSystemException catch (e) {
        final code = e.osError?.errorCode;
        if ((code != 5 && code != 32) || attempt >= maxAttempts) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 5 * attempt));
      }
    }
  } catch (_) {
    if (tmp.existsSync()) {
      try {
        await tmp.delete();
      } catch (_) {}
    }
    rethrow;
  }
}

String _joinPosix(String rootPath, String relPath) {
  final parts = relPath.split('/').where((s) => s.isNotEmpty).toList();
  return p.joinAll([rootPath, ...parts]);
}

final pdfExportServiceProvider = Provider<PdfExportService>(
  (ref) => const PdfExportService(),
);
