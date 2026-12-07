import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf_document/pdf_document.dart' as pdf_doc;
import 'package:pdf_graphics/pdf_graphics.dart';

import '../../core/models/ocr_result.dart';

/// Normalized `[0.0, 1.0]` rectangle in top-left display coordinates.
@immutable
class NormalizedRect {
  const NormalizedRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => (right - left).clamp(0.0, 1.0);
  double get height => (bottom - top).clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NormalizedRect &&
          left == other.left &&
          top == other.top &&
          right == other.right &&
          bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'NormalizedRect($left, $top, $right, $bottom)';
}

/// A search hit on a specific page with display-space highlight boxes.
@immutable
class ReaderSearchMatch {
  const ReaderSearchMatch({
    required this.pageIndex,
    required this.matchIndex,
    required this.boxes,
    required this.matchedText,
  });

  final int pageIndex;
  final int matchIndex;
  final List<NormalizedRect> boxes;
  final String matchedText;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderSearchMatch &&
          pageIndex == other.pageIndex &&
          matchIndex == other.matchIndex &&
          listEquals(boxes, other.boxes) &&
          matchedText == other.matchedText;

  @override
  int get hashCode =>
      Object.hash(pageIndex, matchIndex, Object.hashAll(boxes), matchedText);
}

/// Strips Unicode BiDi formatting/isolate controls and maps Arabic Presentation
/// Forms-A/B (`U+FB50..U+FEFC`) back to canonical `U+0600..U+06FF` codepoints,
/// while lowercasing Latin text for case-insensitive matching.
String normalizeForSearch(String input) {
  if (input.isEmpty) return '';
  return _normalizeWithIndexMap(input).normalized;
}

class _NormalizedTextMap {
  const _NormalizedTextMap({
    required this.normalized,
    required this.origStarts,
    required this.origEnds,
  });

  final String normalized;
  final List<int> origStarts;
  final List<int> origEnds;
}

bool _isBidiControl(int rune) {
  return rune == 0x061C ||
      rune == 0x200E ||
      rune == 0x200F ||
      (rune >= 0x202A && rune <= 0x202E) ||
      (rune >= 0x2066 && rune <= 0x2069) ||
      rune == 0xFEFF;
}

_NormalizedTextMap _normalizeWithIndexMap(String input) {
  final buffer = StringBuffer();
  final origStarts = <int>[];
  final origEnds = <int>[];

  var index = 0;
  while (index < input.length) {
    final unit = input.codeUnitAt(index);
    int rune;
    int codeUnitLen;
    if ((unit & 0xFC00) == 0xD800 && index + 1 < input.length) {
      final low = input.codeUnitAt(index + 1);
      if ((low & 0xFC00) == 0xDC00) {
        rune = 0x10000 + ((unit & 0x3FF) << 10) + (low & 0x3FF);
        codeUnitLen = 2;
      } else {
        rune = unit;
        codeUnitLen = 1;
      }
    } else {
      rune = unit;
      codeUnitLen = 1;
    }

    final end = index + codeUnitLen;
    if (!_isBidiControl(rune)) {
      final mapped = _arabicPresentationFormMap[rune];
      if (mapped != null) {
        for (var j = 0; j < mapped.length; j++) {
          buffer.writeCharCode(mapped.codeUnitAt(j));
          origStarts.add(index);
          origEnds.add(end);
        }
      } else {
        final piece = String.fromCharCode(rune).toLowerCase();
        for (var j = 0; j < piece.length; j++) {
          buffer.writeCharCode(piece.codeUnitAt(j));
          origStarts.add(index);
          origEnds.add(end);
        }
      }
    }
    index = end;
  }

  return _NormalizedTextMap(
    normalized: buffer.toString(),
    origStarts: origStarts,
    origEnds: origEnds,
  );
}

/// Transforms a PDF user-space [pdf_doc.PdfRect] (origin bottom-left, Y upward) into
/// normalized `[0.0, 1.0]` top-left display coordinates for a page with
/// [cropBox] and clockwise [rotationDegrees] (`0`, `90`, `180`, or `270`).
NormalizedRect transformPdfRectToNormalized(
  pdf_doc.PdfRect rect, {
  required pdf_doc.PdfRect cropBox,
  int rotationDegrees = 0,
}) {
  final cropW = cropBox.width > 0 ? cropBox.width : 1.0;
  final cropH = cropBox.height > 0 ? cropBox.height : 1.0;

  final nx0 = (rect.left - cropBox.left) / cropW;
  final nx1 = (rect.right - cropBox.left) / cropW;
  final ny0Bl = (rect.bottom - cropBox.bottom) / cropH;
  final ny1Bl = (rect.top - cropBox.bottom) / cropH;

  final uLeft = math.min(nx0, nx1);
  final uRight = math.max(nx0, nx1);
  final uTop = math.min(1.0 - ny1Bl, 1.0 - ny0Bl);
  final uBottom = math.max(1.0 - ny1Bl, 1.0 - ny0Bl);

  final normalizedRotation = ((rotationDegrees % 360) + 360) % 360;
  final rot = normalizedRotation - normalizedRotation % 90;

  double left;
  double top;
  double right;
  double bottom;

  switch (rot) {
    case 90:
      left = 1.0 - uBottom;
      top = uLeft;
      right = 1.0 - uTop;
      bottom = uRight;
    case 180:
      left = 1.0 - uRight;
      top = 1.0 - uBottom;
      right = 1.0 - uLeft;
      bottom = 1.0 - uTop;
    case 270:
      left = uTop;
      top = 1.0 - uRight;
      right = uBottom;
      bottom = 1.0 - uLeft;
    default:
      left = uLeft;
      top = uTop;
      right = uRight;
      bottom = uBottom;
  }

  final clampedLeft = left.clamp(0.0, 1.0);
  final clampedTop = top.clamp(0.0, 1.0);
  final clampedRight = right.clamp(0.0, 1.0);
  final clampedBottom = bottom.clamp(0.0, 1.0);

  return NormalizedRect(
    left: math.min(clampedLeft, clampedRight),
    top: math.min(clampedTop, clampedBottom),
    right: math.max(clampedLeft, clampedRight),
    bottom: math.max(clampedTop, clampedBottom),
  );
}

/// Offline full-text search across scanned OCR pages and imported/exported PDFs
/// with Urdu BiDi / Presentation-Form normalization and PDF coordinate mapping.
class PdfSearchService {
  const PdfSearchService();

  /// Searches [pageOcrResults] (indexed by 0-based page index) for [query].
  List<ReaderSearchMatch> searchScannedPages(
    List<OcrPageResult?> pageOcrResults,
    String query,
  ) {
    final normQuery = normalizeForSearch(query).trim();
    if (normQuery.isEmpty) return const [];

    final matches = <ReaderSearchMatch>[];
    var globalIndex = 0;

    for (var pageIdx = 0; pageIdx < pageOcrResults.length; pageIdx++) {
      final ocr = pageOcrResults[pageIdx];
      if (ocr == null) continue;

      if (ocr.words.isNotEmpty) {
        final wordSpans = <_WordSpan>[];
        final buffer = StringBuffer();
        for (final word in ocr.words) {
          final normWord = normalizeForSearch(word.text).trim();
          if (normWord.isEmpty) continue;
          if (buffer.isNotEmpty) {
            buffer.write(' ');
          }
          final start = buffer.length;
          buffer.write(normWord);
          final end = buffer.length;
          wordSpans.add(_WordSpan(word: word, start: start, end: end));
        }

        final haystack = buffer.toString();
        if (haystack.isEmpty) continue;

        var from = 0;
        while (true) {
          final idx = haystack.indexOf(normQuery, from);
          if (idx < 0) break;
          final matchEnd = idx + normQuery.length;
          final boxes = <NormalizedRect>[];
          for (final span in wordSpans) {
            if (span.end > idx && span.start < matchEnd) {
              boxes.add(
                NormalizedRect(
                  left: span.word.left.clamp(0.0, 1.0),
                  top: span.word.top.clamp(0.0, 1.0),
                  right: span.word.right.clamp(0.0, 1.0),
                  bottom: span.word.bottom.clamp(0.0, 1.0),
                ),
              );
            }
          }
          if (boxes.isNotEmpty) {
            matches.add(
              ReaderSearchMatch(
                pageIndex: pageIdx,
                matchIndex: globalIndex++,
                boxes: boxes,
                matchedText: haystack.substring(idx, matchEnd),
              ),
            );
          }
          from = matchEnd;
        }
      } else if (ocr.fullText.isNotEmpty) {
        final normFull = normalizeForSearch(ocr.fullText);
        var from = 0;
        while (true) {
          final idx = normFull.indexOf(normQuery, from);
          if (idx < 0) break;
          final matchEnd = idx + normQuery.length;
          matches.add(
            ReaderSearchMatch(
              pageIndex: pageIdx,
              matchIndex: globalIndex++,
              boxes: const [],
              matchedText: normFull.substring(idx, matchEnd),
            ),
          );
          from = matchEnd;
        }
      }
    }

    return matches;
  }

  /// Opens [pdfBytes] via `pdf_document` and searches all pages using
  /// `PdfTextExtractor.extract`.
  List<ReaderSearchMatch> searchPdfBytes(Uint8List pdfBytes, String query) {
    final normQuery = normalizeForSearch(query).trim();
    if (normQuery.isEmpty) return const [];
    final doc = pdf_doc.PdfDocument.open(pdfBytes);
    return searchPdfDocument(doc, query);
  }

  /// Searches an already-open [pdf_doc.PdfDocument] across all pages.
  List<ReaderSearchMatch> searchPdfDocument(
    pdf_doc.PdfDocument doc,
    String query,
  ) {
    final normQuery = normalizeForSearch(query).trim();
    if (normQuery.isEmpty) return const [];

    final matches = <ReaderSearchMatch>[];
    var globalIndex = 0;

    for (var pageIdx = 0; pageIdx < doc.pageCount; pageIdx++) {
      final page = doc.page(pageIdx);
      final pageText = PdfTextExtractor.extract(doc, pageIdx);
      if (pageText.text.isEmpty) continue;

      final mapped = _normalizeWithIndexMap(pageText.text);
      final haystack = mapped.normalized;
      if (haystack.isEmpty) continue;

      final cropBox = page.cropBox;
      final rotation = page.rotation;

      var from = 0;
      while (true) {
        final idx = haystack.indexOf(normQuery, from);
        if (idx < 0) break;
        final matchEnd = idx + normQuery.length;

        final origStart = mapped.origStarts[idx];
        final origEnd = mapped.origEnds[matchEnd - 1];
        final pdfRects = pageText.rectsFor(origStart, origEnd);
        final boxes = pdfRects
            .map(
              (r) => transformPdfRectToNormalized(
                r,
                cropBox: cropBox,
                rotationDegrees: rotation,
              ),
            )
            .toList(growable: false);

        matches.add(
          ReaderSearchMatch(
            pageIndex: pageIdx,
            matchIndex: globalIndex++,
            boxes: boxes,
            matchedText: haystack.substring(idx, matchEnd),
          ),
        );
        from = matchEnd;
      }
    }

    return matches;
  }
}

class _WordSpan {
  const _WordSpan({required this.word, required this.start, required this.end});

  final OcrWordBox word;
  final int start;
  final int end;
}

final pdfSearchServiceProvider = Provider<PdfSearchService>(
  (ref) => const PdfSearchService(),
);

/// Canonical NFKC mapping for Arabic Presentation Forms-A (`U+FB50..U+FDFF`)
/// and Presentation Forms-B (`U+FE70..U+FEFC`) back to `U+0600..U+06FF`.
const Map<int, String> _arabicPresentationFormMap = {
  // Presentation Forms-A
  0xFB50: '\u0671', 0xFB51: '\u0671', // Alef Wasla
  0xFB52: '\u067B', 0xFB53: '\u067B', 0xFB54: '\u067B', 0xFB55: '\u067B',
  0xFB56: '\u067E', 0xFB57: '\u067E', 0xFB58: '\u067E', 0xFB59: '\u067E', // Peh
  0xFB5A: '\u0680', 0xFB5B: '\u0680', 0xFB5C: '\u0680', 0xFB5D: '\u0680',
  0xFB5E: '\u067A', 0xFB5F: '\u067A', 0xFB60: '\u067A', 0xFB61: '\u067A',
  0xFB62: '\u067F', 0xFB63: '\u067F', 0xFB64: '\u067F', 0xFB65: '\u067F',
  0xFB66: '\u0679',
  0xFB67: '\u0679',
  0xFB68: '\u0679',
  0xFB69: '\u0679', // Tteh
  0xFB6A: '\u06A4', 0xFB6B: '\u06A4', 0xFB6C: '\u06A4', 0xFB6D: '\u06A4',
  0xFB6E: '\u06A6', 0xFB6F: '\u06A6', 0xFB70: '\u06A6', 0xFB71: '\u06A6',
  0xFB72: '\u0684', 0xFB73: '\u0684', 0xFB74: '\u0684', 0xFB75: '\u0684',
  0xFB76: '\u0683', 0xFB77: '\u0683', 0xFB78: '\u0683', 0xFB79: '\u0683',
  0xFB7A: '\u0686',
  0xFB7B: '\u0686',
  0xFB7C: '\u0686',
  0xFB7D: '\u0686', // Tcheh
  0xFB7E: '\u0687', 0xFB7F: '\u0687', 0xFB80: '\u0687', 0xFB81: '\u0687',
  0xFB82: '\u068D', 0xFB83: '\u068D',
  0xFB84: '\u068C', 0xFB85: '\u068C',
  0xFB86: '\u068E', 0xFB87: '\u068E',
  0xFB88: '\u0688', 0xFB89: '\u0688', // Ddal
  0xFB8A: '\u0698', 0xFB8B: '\u0698', // Jeh
  0xFB8C: '\u0691', 0xFB8D: '\u0691', // Rreh
  0xFB8E: '\u06A9',
  0xFB8F: '\u06A9',
  0xFB90: '\u06A9',
  0xFB91: '\u06A9', // Keheh
  0xFB92: '\u06AF', 0xFB93: '\u06AF', 0xFB94: '\u06AF', 0xFB95: '\u06AF', // Gaf
  0xFB96: '\u06B3', 0xFB97: '\u06B3', 0xFB98: '\u06B3', 0xFB99: '\u06B3',
  0xFB9A: '\u06B1', 0xFB9B: '\u06B1', 0xFB9C: '\u06B1', 0xFB9D: '\u06B1',
  0xFB9E: '\u06BA', 0xFB9F: '\u06BA', // Noon Ghunna
  0xFBA0: '\u06BB', 0xFBA1: '\u06BB', 0xFBA2: '\u06BB', 0xFBA3: '\u06BB',
  0xFBA4: '\u06C0', 0xFBA5: '\u06C0',
  0xFBA6: '\u06C1',
  0xFBA7: '\u06C1',
  0xFBA8: '\u06C1',
  0xFBA9: '\u06C1', // Heh Goal
  0xFBAA: '\u06BE',
  0xFBAB: '\u06BE',
  0xFBAC: '\u06BE',
  0xFBAD: '\u06BE', // Heh Doachashmee
  0xFBAE: '\u06D2', 0xFBAF: '\u06D2', // Yeh Barree
  0xFBB0: '\u06D3', 0xFBB1: '\u06D3',
  0xFBD3: '\u06AD', 0xFBD4: '\u06AD', 0xFBD5: '\u06AD', 0xFBD6: '\u06AD',
  0xFBD7: '\u06C7', 0xFBD8: '\u06C7',
  0xFBD9: '\u06C6', 0xFBDA: '\u06C6',
  0xFBDB: '\u06C8', 0xFBDC: '\u06C8',
  0xFBDD: '\u0677',
  0xFBDE: '\u06CB', 0xFBDF: '\u06CB',
  0xFBE0: '\u06C5', 0xFBE1: '\u06C5',
  0xFBE2: '\u06C9', 0xFBE3: '\u06C9',
  0xFBE4: '\u06D0', 0xFBE5: '\u06D0', 0xFBE6: '\u06D0', 0xFBE7: '\u06D0',
  0xFBE8: '\u0649', 0xFBE9: '\u0649',
  0xFBFC: '\u06CC',
  0xFBFD: '\u06CC',
  0xFBFE: '\u06CC',
  0xFBFF: '\u06CC', // Farsi Yeh
  0xFDF2: '\u0627\u0644\u0644\u0647', // Allah
  // Presentation Forms-B
  0xFE70: '\u064B',
  0xFE71: '\u0640\u064B',
  0xFE72: '\u064C',
  0xFE74: '\u064D',
  0xFE76: '\u064E', 0xFE77: '\u064E',
  0xFE78: '\u064F', 0xFE79: '\u064F',
  0xFE7A: '\u0650', 0xFE7B: '\u0650',
  0xFE7C: '\u0651', 0xFE7D: '\u0651',
  0xFE7E: '\u0652', 0xFE7F: '\u0652',
  0xFE80: '\u0621', // Hamza
  0xFE81: '\u0622', 0xFE82: '\u0622', // Alef Madda
  0xFE83: '\u0623', 0xFE84: '\u0623', // Alef Hamza Above
  0xFE85: '\u0624', 0xFE86: '\u0624', // Waw Hamza
  0xFE87: '\u0625', 0xFE88: '\u0625', // Alef Hamza Below
  0xFE89: '\u0626',
  0xFE8A: '\u0626',
  0xFE8B: '\u0626',
  0xFE8C: '\u0626', // Yeh Hamza
  0xFE8D: '\u0627', 0xFE8E: '\u0627', // Alef
  0xFE8F: '\u0628', 0xFE90: '\u0628', 0xFE91: '\u0628', 0xFE92: '\u0628', // Beh
  0xFE93: '\u0629', 0xFE94: '\u0629', // Teh Marbuta
  0xFE95: '\u062A', 0xFE96: '\u062A', 0xFE97: '\u062A', 0xFE98: '\u062A', // Teh
  0xFE99: '\u062B',
  0xFE9A: '\u062B',
  0xFE9B: '\u062B',
  0xFE9C: '\u062B', // Theh
  0xFE9D: '\u062C',
  0xFE9E: '\u062C',
  0xFE9F: '\u062C',
  0xFEA0: '\u062C', // Jeem
  0xFEA1: '\u062D', 0xFEA2: '\u062D', 0xFEA3: '\u062D', 0xFEA4: '\u062D', // Hah
  0xFEA5: '\u062E',
  0xFEA6: '\u062E',
  0xFEA7: '\u062E',
  0xFEA8: '\u062E', // Khah
  0xFEA9: '\u062F', 0xFEAA: '\u062F', // Dal
  0xFEAB: '\u0630', 0xFEAC: '\u0630', // Thal
  0xFEAD: '\u0631', 0xFEAE: '\u0631', // Reh
  0xFEAF: '\u0632', 0xFEB0: '\u0632', // Zain
  0xFEB1: '\u0633',
  0xFEB2: '\u0633',
  0xFEB3: '\u0633',
  0xFEB4: '\u0633', // Seen
  0xFEB5: '\u0634',
  0xFEB6: '\u0634',
  0xFEB7: '\u0634',
  0xFEB8: '\u0634', // Sheen
  0xFEB9: '\u0635', 0xFEBA: '\u0635', 0xFEBB: '\u0635', 0xFEBC: '\u0635', // Sad
  0xFEBD: '\u0636', 0xFEBE: '\u0636', 0xFEBF: '\u0636', 0xFEC0: '\u0636', // Dad
  0xFEC1: '\u0637', 0xFEC2: '\u0637', 0xFEC3: '\u0637', 0xFEC4: '\u0637', // Tah
  0xFEC5: '\u0638', 0xFEC6: '\u0638', 0xFEC7: '\u0638', 0xFEC8: '\u0638', // Zah
  0xFEC9: '\u0639', 0xFECA: '\u0639', 0xFECB: '\u0639', 0xFECC: '\u0639', // Ain
  0xFECD: '\u063A',
  0xFECE: '\u063A',
  0xFECF: '\u063A',
  0xFED0: '\u063A', // Ghain
  0xFED1: '\u0641', 0xFED2: '\u0641', 0xFED3: '\u0641', 0xFED4: '\u0641', // Feh
  0xFED5: '\u0642', 0xFED6: '\u0642', 0xFED7: '\u0642', 0xFED8: '\u0642', // Qaf
  0xFED9: '\u0643', 0xFEDA: '\u0643', 0xFEDB: '\u0643', 0xFEDC: '\u0643', // Kaf
  0xFEDD: '\u0644', 0xFEDE: '\u0644', 0xFEDF: '\u0644', 0xFEE0: '\u0644', // Lam
  0xFEE1: '\u0645',
  0xFEE2: '\u0645',
  0xFEE3: '\u0645',
  0xFEE4: '\u0645', // Meem
  0xFEE5: '\u0646',
  0xFEE6: '\u0646',
  0xFEE7: '\u0646',
  0xFEE8: '\u0646', // Noon
  0xFEE9: '\u0647', 0xFEEA: '\u0647', 0xFEEB: '\u0647', 0xFEEC: '\u0647', // Heh
  0xFEED: '\u0648', 0xFEEE: '\u0648', // Waw
  0xFEEF: '\u0649', 0xFEF0: '\u0649', // Alef Maksura
  0xFEF1: '\u064A', 0xFEF2: '\u064A', 0xFEF3: '\u064A', 0xFEF4: '\u064A', // Yeh
  0xFEF5: '\u0644\u0622', 0xFEF6: '\u0644\u0622', // Lam-Alef Madda
  0xFEF7: '\u0644\u0623', 0xFEF8: '\u0644\u0623', // Lam-Alef Hamza Above
  0xFEF9: '\u0644\u0625', 0xFEFA: '\u0644\u0625', // Lam-Alef Hamza Below
  0xFEFB: '\u0644\u0627', 0xFEFC: '\u0644\u0627', // Lam-Alef
};
