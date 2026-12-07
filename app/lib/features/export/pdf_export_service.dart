import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:arabic_reshaper/arabic_reshaper.dart';
import 'package:bidi/bidi.dart' as bidi;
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
  }) {
    final payload = _InjectOcrPayload(
      sourcePdfBytes: sourcePdfBytes,
      ocrByPageIndex: ocrByPageIndex,
      fonts: fonts,
    );
    return Isolate.run(() => _injectOcrLayerInIsolate(payload));
  }

  Future<File> injectOcrLayerToPdfFile({
    required String sourcePdfPath,
    required String outputPath,
    required Map<int, OcrPageResult> ocrByPageIndex,
    required PdfExportFontBundle fonts,
  }) async {
    final sourceBytes = await File(sourcePdfPath).readAsBytes();
    final updatedBytes = await injectOcrLayerToPdfBytes(
      sourcePdfBytes: sourceBytes,
      ocrByPageIndex: ocrByPageIndex,
      fonts: fonts,
    );
    return _writeFileAtomic(outputPath, updatedBytes);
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
  static String shapeVisibleUrdu(String logicalText) {
    if (!containsArabicOrUrdu(logicalText)) return logicalText;
    final reshaped = ArabicReshaper.instance.reshape(logicalText);
    final visualCodes = bidi.logicalToVisual(reshaped);
    return String.fromCharCodes(visualCodes);
  }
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
        ? pdoc.pdfVisualText(text, pdoc.PdfTextDirection.auto)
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
    final streamText = isUrdu
        ? pdoc.pdfVisualText(raw, pdoc.PdfTextDirection.auto)
        : raw;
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
    final pageW = box.width;
    final pageH = box.height;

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

      final wordW = (word.right - word.left).clamp(0.001, 1.0) * pageW;
      final wordH = (word.bottom - word.top).clamp(0.001, 1.0) * pageH;
      final x = box.left + word.left.clamp(0.0, 1.0) * pageW;
      final y = box.bottom + (1.0 - word.bottom.clamp(0.0, 1.0)) * pageH;

      final streamText = isUrdu
          ? pdoc.pdfVisualText(raw, pdoc.PdfTextDirection.auto)
          : raw;
      final fontSize = wordH.clamp(4.0, pageH);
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
        ..textAt(x, y)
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

Future<File> _writeFileAtomic(String outputPath, Uint8List bytes) async {
  final target = File(outputPath);
  await target.parent.create(recursive: true);
  final tmp = File(
    '${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
  );
  await tmp.writeAsBytes(bytes, flush: true);
  if (target.existsSync()) {
    await target.delete();
  }
  return tmp.rename(target.path);
}

String _joinPosix(String rootPath, String relPath) {
  final parts = relPath.split('/').where((s) => s.isNotEmpty).toList();
  return p.joinAll([rootPath, ...parts]);
}

final pdfExportServiceProvider = Provider<PdfExportService>(
  (ref) => const PdfExportService(),
);
