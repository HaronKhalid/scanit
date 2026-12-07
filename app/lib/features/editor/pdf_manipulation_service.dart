import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:arabic_reshaper/arabic_reshaper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart' as pdoc;

import '../../core/models/models.dart';

/// Page selection and clockwise quarter-turn rotation applied by
/// [PdfManipulationService.reorderAndRotatePages].
@immutable
class PageTransform {
  const PageTransform({required this.pageIndex, this.quarterTurns = 0});

  /// Zero-based index of the page in the source PDF.
  final int pageIndex;

  /// Additional clockwise 90-degree turns to apply to this page.
  final int quarterTurns;

  PageTransform copyWith({int? pageIndex, int? quarterTurns}) {
    return PageTransform(
      pageIndex: pageIndex ?? this.pageIndex,
      quarterTurns: quarterTurns ?? this.quarterTurns,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PageTransform &&
          pageIndex == other.pageIndex &&
          quarterTurns == other.quarterTurns;

  @override
  int get hashCode => Object.hash(pageIndex, quarterTurns);
}

/// Preloaded font bytes passed into background isolates for visible Latin/Urdu
/// annotation and watermark rendering.
@immutable
class EditorFontBundle {
  const EditorFontBundle({
    required this.latinFontBytes,
    required this.urduFontBytes,
  });

  final Uint8List latinFontBytes;
  final Uint8List urduFontBytes;

  static Future<EditorFontBundle> loadFromAssets() async {
    final latinData = await rootBundle.load('assets/fonts/Inter-Regular.ttf');
    final urduData = await rootBundle.load(
      'assets/fonts/NotoNaskhArabic-Regular.ttf',
    );
    return EditorFontBundle(
      latinFontBytes: latinData.buffer.asUint8List(
        latinData.offsetInBytes,
        latinData.lengthInBytes,
      ),
      urduFontBytes: urduData.buffer.asUint8List(
        urduData.offsetInBytes,
        urduData.lengthInBytes,
      ),
    );
  }
}

class _MergePayload {
  const _MergePayload({required this.pdfBytesList});

  final List<Uint8List> pdfBytesList;
}

class _SplitPayload {
  const _SplitPayload({required this.pdfBytes, required this.pageRanges});

  final Uint8List pdfBytes;
  final List<List<int>> pageRanges;
}

class _ReorderRotatePayload {
  const _ReorderRotatePayload({
    required this.pdfBytes,
    required this.transforms,
  });

  final Uint8List pdfBytes;
  final List<PageTransform> transforms;
}

class _AnnotatePayload {
  const _AnnotatePayload({
    required this.pdfBytes,
    required this.annotations,
    required this.watermark,
    required this.signaturePngs,
    this.latinFontBytes,
    this.urduFontBytes,
  });

  final Uint8List pdfBytes;
  final Map<int, List<PageAnnotation>> annotations;
  final WatermarkConfig? watermark;
  final Map<String, Uint8List> signaturePngs;
  final Uint8List? latinFontBytes;
  final Uint8List? urduFontBytes;
}

/// Pure-Dart PDF manipulation service executing heavy COS/page/stream work in
/// `Isolate.run(...)` with atomic file writes.
class PdfManipulationService {
  const PdfManipulationService();

  /// Merges [pdfPaths] in order and writes the combined PDF atomically to
  /// [outputPath].
  Future<File> mergePdfs(
    List<String> pdfPaths,
    String outputPath, {
    bool useIsolate = true,
  }) async {
    if (pdfPaths.isEmpty) {
      throw ArgumentError.value(
        pdfPaths,
        'pdfPaths',
        'Provide at least one PDF',
      );
    }
    final bytesList = <Uint8List>[];
    for (final path in pdfPaths) {
      bytesList.add(await File(path).readAsBytes());
    }
    final payload = _MergePayload(pdfBytesList: bytesList);
    final merged = useIsolate
        ? await Isolate.run(() => _mergeInIsolate(payload))
        : _mergeInIsolate(payload);
    return _writeFileAtomic(outputPath, merged);
  }

  /// Splits [pdfPath] according to 1-based [pageRanges] into [outputDir].
  ///
  /// Each entry in [pageRanges] may be:
  /// - `[page]`: single 1-based page
  /// - `[start, end]`: inclusive 1-based range (`start <= end`)
  /// - `[p1, p2, p3, ...]`: explicit 1-based page list (length > 2)
  Future<List<File>> splitPdf(
    String pdfPath,
    List<List<int>> pageRanges,
    String outputDir, {
    bool useIsolate = true,
  }) async {
    if (pageRanges.isEmpty) {
      throw ArgumentError.value(
        pageRanges,
        'pageRanges',
        'Provide at least one page range',
      );
    }
    final pdfBytes = await File(pdfPath).readAsBytes();
    final payload = _SplitPayload(pdfBytes: pdfBytes, pageRanges: pageRanges);
    final splitParts = useIsolate
        ? await Isolate.run(() => _splitInIsolate(payload))
        : _splitInIsolate(payload);
    final dir = Directory(outputDir);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final baseName = p.basenameWithoutExtension(pdfPath);
    final outputFiles = <File>[];
    for (var i = 0; i < splitParts.length; i++) {
      final outPath = p.join(outputDir, '${baseName}_part_${i + 1}.pdf');
      outputFiles.add(await _writeFileAtomic(outPath, splitParts[i]));
    }
    return outputFiles;
  }

  /// Reorders, optionally filters (by omitting deleted pages), and rotates
  /// pages of [pdfPath] according to [transforms], writing atomically to
  /// [outputPath].
  Future<File> reorderAndRotatePages(
    String pdfPath,
    List<PageTransform> transforms,
    String outputPath, {
    bool useIsolate = true,
  }) async {
    if (transforms.isEmpty) {
      throw ArgumentError.value(
        transforms,
        'transforms',
        'At least one page transform is required',
      );
    }
    final pdfBytes = await File(pdfPath).readAsBytes();
    final payload = _ReorderRotatePayload(
      pdfBytes: pdfBytes,
      transforms: transforms,
    );
    final updated = useIsolate
        ? await Isolate.run(() => _reorderAndRotateInIsolate(payload))
        : _reorderAndRotateInIsolate(payload);
    return _writeFileAtomic(outputPath, updated);
  }

  /// Flattens page [annotations] and optional [watermark] onto [pdfPath] and
  /// writes the resulting PDF atomically to [outputPath].
  ///
  /// Visible Urdu text (and RTL [TextAnnotation] / Urdu [WatermarkConfig]) uses
  /// `PdfEmbeddedFont.parse` (`urduFontBytes`) + `ArabicReshaper` + BiDi run
  /// ordering wrapped in `/Span << /ActualText ... >>` so both glyph shaping and
  /// logical copy/search extraction work cleanly.
  Future<File> applyAnnotationsAndWatermark(
    String pdfPath,
    Map<int, List<PageAnnotation>> annotations,
    WatermarkConfig? watermark,
    Map<String, Uint8List> signaturePngs,
    String outputPath, {
    Uint8List? latinFontBytes,
    Uint8List? urduFontBytes,
    bool useIsolate = true,
  }) async {
    final pdfBytes = await File(pdfPath).readAsBytes();
    final payload = _AnnotatePayload(
      pdfBytes: pdfBytes,
      annotations: annotations,
      watermark: watermark,
      signaturePngs: signaturePngs,
      latinFontBytes: latinFontBytes,
      urduFontBytes: urduFontBytes,
    );
    final updated = useIsolate
        ? await Isolate.run(
            () => _applyAnnotationsAndWatermarkInIsolate(payload),
          )
        : _applyAnnotationsAndWatermarkInIsolate(payload);
    return _writeFileAtomic(outputPath, updated);
  }

  /// Returns true when [text] contains Arabic/Urdu script characters.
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

  /// Shapes logical Arabic/Urdu text into visual glyph presentation order for
  /// visible PDF rendering without passing presentation forms (`U+FB50..U+FEFF`,
  /// such as Lam-Alef `U+FEFB`) into `package:bidi`.
  static String shapeVisibleUrdu(String logicalText) {
    if (logicalText.isEmpty || !containsArabicOrUrdu(logicalText)) {
      return logicalText;
    }
    final lines = logicalText.split('\n');
    final formattedLines = <String>[
      for (final line in lines) _shapeVisibleLine(line),
    ];
    return formattedLines.join('\n');
  }

  static String _shapeVisibleLine(String line) {
    if (line.isEmpty || !containsArabicOrUrdu(line)) return line;

    final rawRuns = <_BidiSegment>[];
    _SegmentDir? currentDir;
    final buf = StringBuffer();

    void flush() {
      if (currentDir == null) return;
      rawRuns.add(_BidiSegment(currentDir!, buf.toString()));
      buf.clear();
      currentDir = null;
    }

    for (final rune in line.runes) {
      final dir = _classifyRune(rune);
      if (currentDir != null && dir != currentDir) {
        flush();
      }
      currentDir = dir;
      buf.writeCharCode(rune);
    }
    flush();

    if (rawRuns.isEmpty) return line;

    // Determine paragraph base direction from first strong directional run.
    var baseRtl = true;
    for (final run in rawRuns) {
      if (run.dir == _SegmentDir.rtl) {
        baseRtl = true;
        break;
      }
      if (run.dir == _SegmentDir.ltr) {
        baseRtl = false;
        break;
      }
    }

    // Merge neutral runs sitting between two same-direction runs so multi-word
    // RTL phrases and multi-word LTR phrases stay cohesive.
    final merged = <_BidiSegment>[];
    for (var i = 0; i < rawRuns.length; i++) {
      final curr = rawRuns[i];
      if (curr.dir == _SegmentDir.neutral &&
          merged.isNotEmpty &&
          i + 1 < rawRuns.length &&
          merged.last.dir == rawRuns[i + 1].dir &&
          merged.last.dir != _SegmentDir.neutral) {
        final prev = merged.removeLast();
        final next = rawRuns[++i];
        merged.add(
          _BidiSegment(prev.dir, '${prev.text}${curr.text}${next.text}'),
        );
      } else {
        merged.add(curr);
      }
    }

    final ordered = baseRtl ? merged.reversed.toList() : merged;
    final out = StringBuffer();
    for (final seg in ordered) {
      if (seg.dir == _SegmentDir.rtl) {
        final reshaped = ArabicReshaper.instance.reshape(seg.text);
        final mirrored = _reverseAndMirrorRunes(reshaped);
        out.write(mirrored);
      } else if (baseRtl && seg.dir == _SegmentDir.neutral) {
        out.write(_reverseAndMirrorRunes(seg.text));
      } else {
        out.write(seg.text);
      }
    }
    return out.toString();
  }

  static _SegmentDir _classifyRune(int rune) {
    if (_isRtlLetterRune(rune)) return _SegmentDir.rtl;
    if (_isLtrOrDigitRune(rune)) return _SegmentDir.ltr;
    return _SegmentDir.neutral;
  }

  static bool _isRtlLetterRune(int rune) =>
      (rune >= 0x0600 && rune <= 0x065F) ||
      (rune >= 0x066E && rune <= 0x06EF) ||
      (rune >= 0x06FA && rune <= 0x06FF) ||
      (rune >= 0x0750 && rune <= 0x077F) ||
      (rune >= 0x08A0 && rune <= 0x08FF) ||
      (rune >= 0xFB50 && rune <= 0xFDFF) ||
      (rune >= 0xFE70 && rune <= 0xFEFF);

  static bool _isLtrOrDigitRune(int rune) =>
      (rune >= 0x0030 && rune <= 0x0039) ||
      (rune >= 0x0041 && rune <= 0x005A) ||
      (rune >= 0x0061 && rune <= 0x007A) ||
      (rune >= 0x00C0 && rune <= 0x02AF) ||
      (rune >= 0x0660 && rune <= 0x0669) ||
      (rune >= 0x06F0 && rune <= 0x06F9);

  static String _reverseAndMirrorRunes(String text) {
    final runes = text.runes.toList(growable: false);
    final out = StringBuffer();
    for (var i = runes.length - 1; i >= 0; i--) {
      final r = runes[i];
      out.writeCharCode(switch (r) {
        0x0028 => 0x0029, // ( -> )
        0x0029 => 0x0028, // ) -> (
        0x005B => 0x005D, // [ -> ]
        0x005D => 0x005B, // ] -> [
        0x007B => 0x007D, // { -> }
        0x007D => 0x007B, // } -> {
        _ => r,
      });
    }
    return out.toString();
  }
}

enum _SegmentDir { rtl, ltr, neutral }

class _BidiSegment {
  const _BidiSegment(this.dir, this.text);

  final _SegmentDir dir;
  final String text;
}

Uint8List _mergeInIsolate(_MergePayload payload) {
  return pdoc.PdfMerger.merge(payload.pdfBytesList);
}

List<Uint8List> _splitInIsolate(_SplitPayload payload) {
  final doc = pdoc.PdfDocument.open(payload.pdfBytes);
  final pageCount = doc.pageCount;
  final outputs = <Uint8List>[];

  for (final range in payload.pageRanges) {
    final indices = _resolveZeroBasedIndices(range, pageCount);
    outputs.add(doc.extractPages(indices));
  }
  return outputs;
}

List<int> _resolveZeroBasedIndices(List<int> range, int pageCount) {
  if (range.isEmpty) {
    throw ArgumentError('Split range cannot be empty');
  }
  if (range.length == 1) {
    final oneBased = range.single;
    _checkOneBasedPage(oneBased, pageCount);
    return [oneBased - 1];
  }
  if (range.length == 2) {
    final start = range[0];
    final end = range[1];
    _checkOneBasedPage(start, pageCount);
    _checkOneBasedPage(end, pageCount);
    if (end < start) {
      throw ArgumentError('Split range end ($end) is before start ($start)');
    }
    return [for (var p = start; p <= end; p++) p - 1];
  }
  return [
    for (final oneBased in range)
      () {
        _checkOneBasedPage(oneBased, pageCount);
        return oneBased - 1;
      }(),
  ];
}

void _checkOneBasedPage(int oneBased, int pageCount) {
  if (oneBased < 1 || oneBased > pageCount) {
    throw RangeError.range(oneBased, 1, pageCount, 'page');
  }
}

Uint8List _reorderAndRotateInIsolate(_ReorderRotatePayload payload) {
  final source = pdoc.PdfDocument.open(payload.pdfBytes);
  for (final t in payload.transforms) {
    RangeError.checkValidIndex(
      t.pageIndex,
      null,
      'pageIndex',
      source.pageCount,
    );
  }
  final extracted = source.extractPages([
    for (final t in payload.transforms) t.pageIndex,
  ]);
  final reordered = pdoc.PdfDocument.open(extracted);
  final editor = pdoc.PdfEditor(reordered);

  for (var i = 0; i < payload.transforms.length; i++) {
    final turns = ((payload.transforms[i].quarterTurns % 4) + 4) % 4;
    if (turns != 0) {
      editor.rotatePages([i], turns * 90);
    }
  }
  return Uint8List.fromList(editor.hasChanges ? editor.save() : extracted);
}

Uint8List _applyAnnotationsAndWatermarkInIsolate(_AnnotatePayload payload) {
  final doc = pdoc.PdfDocument.open(payload.pdfBytes);
  final updater = CosIncrementalUpdater(doc.cos);
  final wm = payload.watermark;
  final hasWatermark = wm != null && wm.enabled && wm.text.trim().isNotEmpty;

  final pageIndices = <int>{
    for (final entry in payload.annotations.entries)
      if (entry.value.isNotEmpty) entry.key,
    if (hasWatermark)
      for (var i = 0; i < doc.pageCount; i++) i,
  };

  if (pageIndices.isEmpty) {
    return payload.pdfBytes;
  }

  for (final pageIndex in pageIndices) {
    if (pageIndex < 0 || pageIndex >= doc.pageCount) continue;
    final page = doc.page(pageIndex);
    final pageAnns = payload.annotations[pageIndex] ?? const [];
    if (pageAnns.isEmpty && !hasWatermark) continue;

    final resDict = _ownPageResources(doc, updater, page);
    final fontDict = _subDictionary(doc.cos, resDict, 'Font');
    final extGStateDict = _subDictionary(doc.cos, resDict, 'ExtGState');
    final xobjectDict = _subDictionary(doc.cos, resDict, 'XObject');

    final latinEmbedded = payload.latinFontBytes != null
        ? pdoc.PdfEmbeddedFont.parse(
            payload.latinFontBytes!,
            resourceName: _freeName(fontDict, 'ScanLat'),
          )
        : null;
    final urduEmbedded = payload.urduFontBytes != null
        ? pdoc.PdfEmbeddedFont.parse(
            payload.urduFontBytes!,
            resourceName: _freeName(fontDict, 'ScanUrd'),
          )
        : null;

    var usedLatin = false;
    var usedUrdu = false;

    final crop = page.cropBox;
    final rot = ((page.rotation % 360) + 360) % 360;
    final visualW = (rot == 90 || rot == 270) ? crop.height : crop.width;
    final visualH = (rot == 90 || rot == 270) ? crop.width : crop.height;

    final writer = pdoc.ContentWriter();
    writer.save();
    // Map visual (0..visualW, 0..visualH) origin bottom-left onto page cropBox.
    switch (rot) {
      case 90:
        writer.concatMatrix(0, 1, -1, 0, crop.right, crop.bottom);
      case 180:
        writer.concatMatrix(-1, 0, 0, -1, crop.right, crop.top);
      case 270:
        writer.concatMatrix(0, -1, 1, 0, crop.left, crop.top);
      default:
        writer.concatMatrix(1, 0, 0, 1, crop.left, crop.bottom);
    }

    String addExtGState(double opacity) {
      final name = _freeName(extGStateDict, 'ScanGs');
      final alpha = opacity.clamp(0.05, 1.0);
      extGStateDict[name] = updater.addObject(
        CosDictionary({
          'Type': const CosName('ExtGState'),
          'ca': CosReal(alpha),
          'CA': CosReal(alpha),
        }),
      );
      return name;
    }

    String ensureStandardHelvetica() {
      for (final entry in fontDict.entries.entries) {
        final f = doc.cos.resolve(entry.value);
        if (f is CosDictionary &&
            f['BaseFont'] == const CosName('Helvetica') &&
            f['Encoding'] == const CosName('WinAnsiEncoding')) {
          return entry.key;
        }
      }
      final name = _freeName(fontDict, 'ScanHelv');
      fontDict[name] = updater.addObject(
        CosDictionary({
          'Type': const CosName('Font'),
          'Subtype': const CosName('Type1'),
          'BaseFont': const CosName('Helvetica'),
          'Encoding': const CosName('WinAnsiEncoding'),
        }),
      );
      return name;
    }

    for (final ann in pageAnns) {
      switch (ann) {
        case HighlightAnnotation():
          if (ann.rects.isEmpty) continue;
          final gsName = addExtGState(ann.opacity);
          writer
            ..save()
            ..extGState(gsName)
            ..fillColor(ann.colorHex & 0xFFFFFF);
          for (final r in ann.rects) {
            final x = r.left.clamp(0.0, 1.0) * visualW;
            final y = (1.0 - r.bottom.clamp(0.0, 1.0)) * visualH;
            final w = (r.right - r.left).clamp(0.0, 1.0) * visualW;
            final h = (r.bottom - r.top).clamp(0.0, 1.0) * visualH;
            if (w > 0 && h > 0) {
              writer.rect(x, y, w, h);
            }
          }
          writer
            ..fill()
            ..restore();

        case InkAnnotation():
          if (ann.strokes.isEmpty) continue;
          writer
            ..save()
            ..roundLines()
            ..strokeColor(ann.colorHex & 0xFFFFFF)
            ..lineWidth(ann.strokeWidth.clamp(0.5, 24.0));
          for (final stroke in ann.strokes) {
            if (stroke.points.isEmpty) continue;
            final first = stroke.points.first;
            writer.moveTo(
              first.x.clamp(0.0, 1.0) * visualW,
              (1.0 - first.y.clamp(0.0, 1.0)) * visualH,
            );
            if (stroke.points.length == 1) {
              writer.lineTo(
                first.x.clamp(0.0, 1.0) * visualW + 0.1,
                (1.0 - first.y.clamp(0.0, 1.0)) * visualH,
              );
            } else {
              for (var i = 1; i < stroke.points.length; i++) {
                final pt = stroke.points[i];
                writer.lineTo(
                  pt.x.clamp(0.0, 1.0) * visualW,
                  (1.0 - pt.y.clamp(0.0, 1.0)) * visualH,
                );
              }
            }
            writer.stroke();
          }
          writer.restore();

        case TextAnnotation():
          final text = ann.text;
          if (text.trim().isEmpty) continue;
          final isUrdu =
              ann.isRtl || PdfManipulationService.containsArabicOrUrdu(text);
          final x = ann.x.clamp(0.0, 1.0) * visualW;
          final y = (1.0 - ann.y.clamp(0.0, 1.0)) * visualH;
          final fontSize = ann.fontSize.clamp(6.0, 96.0);

          if (isUrdu) {
            if (urduEmbedded == null) {
              throw ArgumentError(
                'urduFontBytes must be supplied to render Urdu TextAnnotation',
              );
            }
            usedUrdu = true;
            final shaped = PdfManipulationService.shapeVisibleUrdu(text);
            final hex = urduEmbedded.encodeHex(shaped);
            writer
              ..save()
              ..beginActualText(text)
              ..beginText()
              ..font(urduEmbedded.resourceName, fontSize)
              ..fillColor(ann.colorHex & 0xFFFFFF)
              ..textAt(x, y)
              ..showGlyphHex(hex)
              ..endText()
              ..endMarkedContent()
              ..restore();
          } else if (latinEmbedded != null) {
            usedLatin = true;
            final hex = latinEmbedded.encodeHex(text);
            writer
              ..save()
              ..beginActualText(text)
              ..beginText()
              ..font(latinEmbedded.resourceName, fontSize)
              ..fillColor(ann.colorHex & 0xFFFFFF)
              ..textAt(x, y)
              ..showGlyphHex(hex)
              ..endText()
              ..endMarkedContent()
              ..restore();
          } else {
            final helv = ensureStandardHelvetica();
            writer
              ..save()
              ..beginText()
              ..font(helv, fontSize)
              ..fillColor(ann.colorHex & 0xFFFFFF)
              ..textAt(x, y)
              ..showText(text)
              ..endText()
              ..restore();
          }

        case ShapeAnnotation():
          final x = ann.rect.left.clamp(0.0, 1.0) * visualW;
          final y = (1.0 - ann.rect.bottom.clamp(0.0, 1.0)) * visualH;
          final w = (ann.rect.right - ann.rect.left).clamp(0.0, 1.0) * visualW;
          final h = (ann.rect.bottom - ann.rect.top).clamp(0.0, 1.0) * visualH;
          writer
            ..save()
            ..roundLines()
            ..strokeColor(ann.colorHex & 0xFFFFFF)
            ..lineWidth(ann.strokeWidth.clamp(0.5, 24.0));
          if (ann.shapeType == AnnotationShapeType.rectangle) {
            writer
              ..rect(x, y, w, h)
              ..stroke();
          } else {
            final x1 = x;
            final y1 = y + h;
            final x2 = x + w;
            final y2 = y;
            writer
              ..moveTo(x1, y1)
              ..lineTo(x2, y2);
            final angle = math.atan2(y2 - y1, x2 - x1);
            const headLen = 10.0;
            const headAngle = math.pi / 6;
            writer
              ..moveTo(x2, y2)
              ..lineTo(
                x2 - headLen * math.cos(angle - headAngle),
                y2 - headLen * math.sin(angle - headAngle),
              )
              ..moveTo(x2, y2)
              ..lineTo(
                x2 - headLen * math.cos(angle + headAngle),
                y2 - headLen * math.sin(angle + headAngle),
              )
              ..stroke();
          }
          writer.restore();

        case SignatureAnnotation():
          final pngBytes = payload.signaturePngs[ann.signatureAssetId];
          if (pngBytes == null || pngBytes.isEmpty) continue;
          final img = pdoc.PdfEmbeddableImage.decode(pngBytes);
          final x = ann.rect.left.clamp(0.0, 1.0) * visualW;
          final y = (1.0 - ann.rect.bottom.clamp(0.0, 1.0)) * visualH;
          final w = (ann.rect.right - ann.rect.left).clamp(0.0, 1.0) * visualW;
          final h = (ann.rect.bottom - ann.rect.top).clamp(0.0, 1.0) * visualH;
          if (w > 0 && h > 0) {
            final imName = _freeName(xobjectDict, 'ScanSig');
            xobjectDict[imName] = updater.addObject(
              img.toXObject((smask) => updater.addObject(smask)),
            );
            writer
              ..save()
              ..concatMatrix(w, 0, 0, h, x, y)
              ..drawXObject(imName)
              ..restore();
          }
      }
    }

    if (hasWatermark) {
      final wmText = wm.text.trim();
      final isUrdu = PdfManipulationService.containsArabicOrUrdu(wmText);
      final gsName = addExtGState(wm.opacity);
      final rad = wm.angleDegrees * math.pi / 180.0;
      final cosA = math.cos(rad);
      final sinA = math.sin(rad);
      final fontSize = wm.fontSize.clamp(8.0, 120.0);
      final rgb = wm.colorHex & 0xFFFFFF;

      if (isUrdu && urduEmbedded == null) {
        throw ArgumentError(
          'urduFontBytes must be supplied to render Urdu watermark',
        );
      }

      final String displayText;
      final double textW;
      if (isUrdu) {
        usedUrdu = true;
        displayText = PdfManipulationService.shapeVisibleUrdu(wmText);
        textW = urduEmbedded!.measure(displayText, fontSize);
      } else if (latinEmbedded != null) {
        usedLatin = true;
        displayText = wmText;
        textW = latinEmbedded.measure(displayText, fontSize);
      } else {
        displayText = wmText;
        textW = pdoc.measureStandardText(
          displayText,
          fontSize,
          font: pdoc.PdfStandardFont.helvetica,
        );
      }

      final helvFallback = (!isUrdu && latinEmbedded == null)
          ? ensureStandardHelvetica()
          : null;

      void drawWmAt(double cx, double cy) {
        writer
          ..save()
          ..extGState(gsName)
          ..concatMatrix(cosA, sinA, -sinA, cosA, cx, cy);

        if (isUrdu) {
          final hex = urduEmbedded!.encodeHex(displayText);
          writer
            ..beginActualText(wmText)
            ..beginText()
            ..font(urduEmbedded.resourceName, fontSize)
            ..fillColor(rgb)
            ..textAt(-textW / 2, -fontSize / 4)
            ..showGlyphHex(hex)
            ..endText()
            ..endMarkedContent();
        } else if (latinEmbedded != null) {
          final hex = latinEmbedded.encodeHex(displayText);
          writer
            ..beginActualText(wmText)
            ..beginText()
            ..font(latinEmbedded.resourceName, fontSize)
            ..fillColor(rgb)
            ..textAt(-textW / 2, -fontSize / 4)
            ..showGlyphHex(hex)
            ..endText()
            ..endMarkedContent();
        } else {
          writer
            ..beginText()
            ..font(helvFallback!, fontSize)
            ..fillColor(rgb)
            ..textAt(-textW / 2, -fontSize / 4)
            ..showText(displayText)
            ..endText();
        }
        writer.restore();
      }

      if (wm.tiled) {
        final stepX = math.max(textW * 1.6, 160.0);
        final stepY = math.max(fontSize * 3.5, 140.0);
        for (var cy = stepY * 0.5; cy < visualH; cy += stepY) {
          for (var cx = stepX * 0.5; cx < visualW; cx += stepX) {
            drawWmAt(cx, cy);
          }
        }
      } else {
        drawWmAt(visualW / 2, visualH / 2);
      }
    }

    writer.restore();

    if (usedLatin && latinEmbedded != null) {
      final built = latinEmbedded.buildResource(updater.addObject);
      for (final e in built.entries.entries) {
        fontDict[e.key] = updater.addObject(e.value);
      }
    }
    if (usedUrdu && urduEmbedded != null) {
      final built = urduEmbedded.buildResource(updater.addObject);
      for (final e in built.entries.entries) {
        fontDict[e.key] = updater.addObject(e.value);
      }
    }

    _appendPageContentStream(doc, updater, page, writer.takeBytes());
  }

  return updater.hasChanges ? updater.save() : payload.pdfBytes;
}

CosDictionary _ownPageResources(
  pdoc.PdfDocument doc,
  CosIncrementalUpdater updater,
  pdoc.PdfPage page,
) {
  final cos = doc.cos;
  final direct = page.dict['Resources'];
  if (direct != null) {
    final resolved = cos.resolve(direct);
    if (resolved is CosDictionary) {
      if (direct is CosReference) {
        final copy = CosDictionary({...resolved.entries});
        page.dict['Resources'] = copy;
        updater.markChanged(page.dict);
        return copy;
      }
      return resolved;
    }
  }
  final copy = CosDictionary({...page.resources.entries});
  page.dict['Resources'] = copy;
  updater.markChanged(page.dict);
  return copy;
}

CosDictionary _subDictionary(
  CosDocument cos,
  CosDictionary resources,
  String key,
) {
  final existing = cos.resolve(resources[key]);
  if (existing is CosDictionary && resources[key] is! CosReference) {
    return existing;
  }
  final copy = CosDictionary({
    if (existing is CosDictionary) ...existing.entries,
  });
  resources[key] = copy;
  return copy;
}

String _freeName(CosDictionary dict, String prefix) {
  var i = 1;
  while (dict.containsKey('$prefix$i')) {
    i++;
  }
  return '$prefix$i';
}

void _appendPageContentStream(
  pdoc.PdfDocument doc,
  CosIncrementalUpdater updater,
  pdoc.PdfPage page,
  Uint8List bytes,
) {
  final cos = doc.cos;
  final dict = page.dict;
  final existing = dict['Contents'];
  final items = switch (cos.resolve(existing)) {
    CosArray(:final items) => List<CosObject>.of(items),
    CosStream() => <CosObject>[existing!],
    _ => <CosObject>[],
  };

  CosStream makeStream(Uint8List raw) =>
      CosStream(CosDictionary({'Length': CosInteger(raw.length)}), raw);

  dict['Contents'] = CosArray([
    updater.addObject(makeStream(Uint8List.fromList(latin1.encode('q\n')))),
    ...items,
    updater.addObject(makeStream(Uint8List.fromList(latin1.encode('Q\n')))),
    updater.addObject(makeStream(bytes)),
  ]);
  updater.markChanged(dict);
}

int _pdfManipTmpSeq = 0;

Future<File> _writeFileAtomic(String outputPath, Uint8List bytes) async {
  final target = File(outputPath);
  await target.parent.create(recursive: true);
  final tmp = File(
    '${target.path}.tmp.$pid.${_pdfManipTmpSeq++}.${DateTime.now().microsecondsSinceEpoch}',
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

final pdfManipulationServiceProvider = Provider<PdfManipulationService>(
  (ref) => const PdfManipulationService(),
);
