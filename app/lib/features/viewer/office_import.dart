import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'office_model.dart';
import 'office_parser.dart';

/// Result of inspecting an office file for the library.
class OfficeSummary {
  const OfficeSummary({
    required this.unitCount,
    required this.searchText,
    this.thumbnailJpeg,
  });

  /// Pages, slides or sheets.
  final int unitCount;

  /// Text kept in the library's search cache.
  final String searchText;
  final Uint8List? thumbnailJpeg;
}

/// Max characters of document text stored for library search.
const int kOfficeSearchTextLimit = 200000;

/// Parses [path] in a background isolate and returns page count, searchable
/// text and a preview thumbnail. Never throws: damaged files get a generic
/// thumbnail and a page count of 1.
Future<OfficeSummary> summarizeOfficeFile(String path, OfficeFormat format) {
  return Isolate.run(() {
    ParsedDocument? parsed;
    try {
      parsed = OfficeParser.parse(File(path).readAsBytesSync(), format);
    } catch (_) {
      parsed = null;
    }
    final text = parsed?.plainText ?? '';
    return OfficeSummary(
      unitCount: math.max(1, parsed?.unitCount ?? 1),
      searchText: text.length > kOfficeSearchTextLimit
          ? text.substring(0, kOfficeSearchTextLimit)
          : text,
      thumbnailJpeg: renderOfficeThumbnail(parsed, format),
    );
  });
}

/// Draws a small paper-style preview: a coloured type band, the first lines of
/// text (or a slide/sheet sketch) on white.
Uint8List? renderOfficeThumbnail(ParsedDocument? doc, OfficeFormat format) {
  try {
    final slides = format.layout == OfficeLayout.slides;
    const w = 300;
    final h = slides ? 200 : 400;
    final image = img.Image(width: w, height: h);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    final (r, g, b) = switch (format.layout) {
      OfficeLayout.slides => (0xD0, 0x5A, 0x1E),
      OfficeLayout.sheets => (0x13, 0x8A, 0x52),
      _ => (0x23, 0x50, 0xE6),
    };
    final ink = img.ColorRgb8(r, g, b);
    final grey = img.ColorRgb8(0x5F, 0x68, 0x7C);
    final dark = img.ColorRgb8(0x0E, 0x15, 0x26);

    if (slides) {
      final slide = (doc?.slides.isNotEmpty ?? false)
          ? doc!.slides.first
          : null;
      if (slide?.background != null) {
        final c = slide!.background!;
        img.fill(
          image,
          color: img.ColorRgb8((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF),
        );
      }
      final sx = w / (doc?.slideWidth ?? 960);
      final sy = h / (doc?.slideHeight ?? 540);
      for (final s in slide?.shapes ?? const <SlideShape>[]) {
        final x1 = (s.x * sx).round();
        final y1 = (s.y * sy).round();
        final x2 = ((s.x + s.width) * sx).round();
        final y2 = ((s.y + s.height) * sy).round();
        if (s.image != null) {
          final decoded = img.decodeImage(s.image!);
          if (decoded != null && x2 > x1 && y2 > y1) {
            final resized = img.copyResize(
              decoded,
              width: x2 - x1,
              height: y2 - y1,
            );
            img.compositeImage(image, resized, dstX: x1, dstY: y1);
          }
          continue;
        }
        if (s.fill != null) {
          final c = s.fill!;
          img.fillRect(
            image,
            x1: x1,
            y1: y1,
            x2: x2,
            y2: y2,
            color: img.ColorRgb8((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF),
          );
        }
        var ty = y1 + 2;
        for (final p in s.paragraphs) {
          final line = p.text.trim();
          if (line.isEmpty) continue;
          if (ty > y2 || ty > h - 14) break;
          final big = p.headingLevel > 0;
          img.drawString(
            image,
            _fit(line, ((x2 - x1) / (big ? 8 : 7)).floor()),
            font: img.arial14,
            x: x1 + 2,
            y: ty,
            color: _textColor(p, dark),
          );
          ty += 16;
        }
      }
    } else {
      img.fillRect(image, x1: 0, y1: 0, x2: w, y2: 8, color: ink);
      var y = 26;
      if (format.layout == OfficeLayout.sheets) {
        final sheet = (doc?.sheets.isNotEmpty ?? false)
            ? doc!.sheets.first
            : null;
        final rows = sheet?.rows ?? const <List<String>>[];
        const cellW = 70;
        const cellH = 20;
        for (var ri = 0; ri < 17; ri++) {
          for (var ci = 0; ci < 4; ci++) {
            final x = 10 + ci * cellW;
            final cy = y + ri * cellH;
            img.drawRect(
              image,
              x1: x,
              y1: cy,
              x2: x + cellW,
              y2: cy + cellH,
              color: img.ColorRgb8(0xD5, 0xDB, 0xE7),
            );
            if (ri < rows.length && ci < rows[ri].length) {
              img.drawString(
                image,
                _fit(rows[ri][ci], 8),
                font: img.arial14,
                x: x + 3,
                y: cy + 3,
                color: ri == 0 ? dark : grey,
              );
            }
          }
        }
      } else {
        for (final block in doc?.blocks ?? const <DocBlock>[]) {
          if (y > h - 24) break;
          final text = blockText(block).replaceAll('\t', ' ').trim();
          if (text.isEmpty) continue;
          final heading =
              block is ParagraphBlock && block.paragraph.headingLevel > 0;
          for (final line in _wrap(text, heading ? 30 : 38)) {
            if (y > h - 24) break;
            img.drawString(
              image,
              line,
              font: img.arial14,
              x: 14,
              y: y,
              color: heading ? dark : grey,
            );
            y += heading ? 20 : 17;
          }
          y += 4;
        }
      }
      img.drawString(
        image,
        format.label,
        font: img.arial24,
        x: w - 18 - format.label.length * 14,
        y: h - 34,
        color: ink,
      );
    }
    img.drawRect(
      image,
      x1: 0,
      y1: 0,
      x2: w - 1,
      y2: h - 1,
      color: img.ColorRgb8(0xE3, 0xE7, 0xEF),
    );
    return Uint8List.fromList(img.encodeJpg(image, quality: 82));
  } catch (_) {
    return null;
  }
}

img.Color _textColor(DocParagraph p, img.Color fallback) {
  for (final r in p.runs) {
    final c = r.color;
    if (c != null) {
      return img.ColorRgb8((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF);
    }
  }
  return fallback;
}

String _fit(String text, int maxChars) {
  // Bitmap fonts only cover Latin-1; replace other characters.
  final safe = String.fromCharCodes(
    text.runes.map((c) => c < 0x20 || c > 0xFF ? 0x3F : c),
  );
  if (maxChars <= 1) return '';
  return safe.length <= maxChars
      ? safe
      : '${safe.substring(0, maxChars - 2)}..';
}

List<String> _wrap(String text, int width) {
  final words = text.split(RegExp(r'\s+'));
  final lines = <String>[];
  var cur = '';
  for (final w in words) {
    if (cur.isEmpty) {
      cur = w;
    } else if (cur.length + 1 + w.length <= width) {
      cur = '$cur $w';
    } else {
      lines.add(_fit(cur, width));
      cur = w;
      if (lines.length >= 4) break;
    }
  }
  if (cur.isNotEmpty && lines.length < 4) lines.add(_fit(cur, width));
  return lines;
}
