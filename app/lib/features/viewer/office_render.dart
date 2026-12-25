import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'office_model.dart';
import 'office_parser.dart' show columnName;

/// Natural width of a rendered paper page in logical pixels (A4 at 72 dpi).
const double kPaperWidth = 595;
const Color _ink = Color(0xFF1B2333);
const Color _highlight = Color(0xFFFFE08A);

final RegExp _rtl = RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

TextDirection _directionOf(String text) {
  final rtl = _rtl.allMatches(text).length;
  if (rtl == 0) return TextDirection.ltr;
  final latin = RegExp(r'[A-Za-z]').allMatches(text).length;
  return rtl >= latin ? TextDirection.rtl : TextDirection.ltr;
}

/// Counts case-insensitive occurrences of [query] in [text].
int countMatches(String text, String query) {
  if (query.isEmpty || text.isEmpty) return 0;
  final hay = text.toLowerCase();
  final needle = query.toLowerCase();
  var count = 0;
  var from = 0;
  while (true) {
    final i = hay.indexOf(needle, from);
    if (i < 0) return count;
    count++;
    from = i + needle.length;
  }
}

/// Splits [text] into spans, highlighting every match of [query].
List<InlineSpan> highlightSpans(String text, TextStyle style, String query) {
  if (query.isEmpty) return [TextSpan(text: text, style: style)];
  final lower = text.toLowerCase();
  final needle = query.toLowerCase();
  final spans = <InlineSpan>[];
  var start = 0;
  while (true) {
    final i = lower.indexOf(needle, start);
    if (i < 0) break;
    if (i > start) {
      spans.add(TextSpan(text: text.substring(start, i), style: style));
    }
    spans.add(
      TextSpan(
        text: text.substring(i, i + needle.length),
        style: style.copyWith(backgroundColor: _highlight),
      ),
    );
    start = i + needle.length;
  }
  if (start < text.length) {
    spans.add(TextSpan(text: text.substring(start), style: style));
  }
  return spans;
}

/// Scales a fixed-size natural layout to [width], keeping proportions.
class ScaledBox extends StatelessWidget {
  const ScaledBox({
    super.key,
    required this.naturalWidth,
    required this.width,
    required this.child,
  });

  final double naturalWidth;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: FittedBox(
        fit: BoxFit.fitWidth,
        alignment: Alignment.topCenter,
        child: SizedBox(width: naturalWidth, child: child),
      ),
    );
  }
}

/// One paragraph rendered with run formatting and search highlights.
class DocParagraphView extends StatelessWidget {
  const DocParagraphView({
    super.key,
    required this.paragraph,
    this.query = '',
    this.baseSize = 11,
    this.compact = false,
    this.ink,
    this.wrap = true,
  });

  final DocParagraph paragraph;
  final String query;
  final double baseSize;
  final bool compact;

  /// Text colour for runs that don't set one.
  final Color? ink;
  final bool wrap;

  static const _headingSizes = [0.0, 22.0, 18.0, 15.0, 13.0, 12.0, 11.0];

  @override
  Widget build(BuildContext context) {
    final p = paragraph;
    final heading = p.headingLevel.clamp(0, 6);
    final size = heading > 0 ? _headingSizes[heading] : baseSize;
    final base = TextStyle(
      fontSize: size,
      height: p.lineSpacing == null
          ? (compact ? 1.2 : 1.35)
          : 1.2 * p.lineSpacing!,
      color: ink ?? _ink,
      fontWeight: heading > 0 ? FontWeight.w700 : FontWeight.w400,
      fontFamily: p.monospace ? 'monospace' : null,
      fontFamilyFallback: const ['Noto Naskh Arabic'],
    );
    final spans = <InlineSpan>[];
    if (p.listMarker != null) {
      // The bullet follows the size and colour of the text it introduces.
      final first = p.runs.where((r) => r.text.isNotEmpty).firstOrNull;
      spans.add(
        TextSpan(
          text: '${p.listMarker}  ',
          style: base.copyWith(
            fontSize: first?.size?.clamp(4, 96).toDouble() ?? size,
            color: first?.color == null ? base.color : Color(first!.color!),
          ),
        ),
      );
    }
    for (final r in p.runs) {
      if (r.text.isEmpty) continue;
      final style = base.copyWith(
        fontSize: r.size?.clamp(4, 96).toDouble() ?? size,
        fontWeight: r.bold || heading > 0 ? FontWeight.w700 : FontWeight.w400,
        fontStyle: r.italic ? FontStyle.italic : FontStyle.normal,
        color: r.color != null ? Color(r.color!) : base.color,
        decoration: TextDecoration.combine([
          if (r.underline) TextDecoration.underline,
          if (r.strike) TextDecoration.lineThrough,
        ]),
      );
      spans.addAll(highlightSpans(r.text, style, query));
    }
    final text = p.text;
    if (spans.isEmpty || (text.trim().isEmpty && p.listMarker == null)) {
      return SizedBox(height: compact ? 2 : size * 0.9);
    }
    final dir = _directionOf(text);
    final align = switch (p.align) {
      DocAlign.center => TextAlign.center,
      DocAlign.end => TextAlign.end,
      DocAlign.justify => TextAlign.justify,
      DocAlign.start => TextAlign.start,
    };
    Widget body = Text.rich(
      TextSpan(children: spans),
      textAlign: align,
      textDirection: dir,
      softWrap: wrap,
    );
    if (!wrap) {
      // Keep the author's line breaks; shrink only if a substitute font is
      // wider than the box.
      body = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: switch (p.align) {
          DocAlign.center => Alignment.center,
          DocAlign.end => Alignment.centerRight,
          _ =>
            dir == TextDirection.rtl
                ? Alignment.centerRight
                : Alignment.centerLeft,
        },
        child: body,
      );
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: (p.listMarker != null ? 14.0 : 0) + p.indentLevel * 14.0,
        top: heading > 0 && !compact ? 8 : 0,
        bottom: compact ? 1 : (heading > 0 ? 6 : 4),
      ),
      child: body,
    );
  }
}

/// A white A4-like sheet with flow content.
class PaperPage extends StatelessWidget {
  const PaperPage({super.key, required this.blocks, this.query = ''});

  final List<DocBlock> blocks;
  final String query;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: kPaperWidth * 1.414),
      padding: const EdgeInsets.fromLTRB(48, 48, 48, 48),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F0E1526),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final b in blocks) _block(b)],
      ),
    );
  }

  Widget _block(DocBlock block) {
    switch (block) {
      case ParagraphBlock(:final paragraph):
        return DocParagraphView(paragraph: paragraph, query: query);
      case TableBlock(:final rows):
        return _DocTable(rows: rows, query: query);
      case ImageBlock(:final bytes, :final widthPt, :final heightPt):
        const maxW = kPaperWidth - 96;
        var w = widthPt ?? maxW;
        var h = heightPt;
        if (w > maxW) {
          if (h != null) h = h * maxW / w;
          w = maxW;
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: Image.memory(
              bytes,
              width: w,
              height: h,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        );
      case PageBreakBlock():
        return const SizedBox.shrink();
    }
  }
}

class _DocTable extends StatelessWidget {
  const _DocTable({required this.rows, required this.query});

  final List<List<DocCell>> rows;
  final String query;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    var cols = 0;
    for (final r in rows) {
      cols = math.max(cols, r.fold<int>(0, (a, c) => a + c.colSpan));
    }
    if (cols == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Table(
        border: TableBorder.all(color: const Color(0xFFBFC6D4), width: 0.6),
        defaultVerticalAlignment: TableCellVerticalAlignment.top,
        children: [
          for (final row in rows)
            TableRow(
              children: [
                for (var i = 0; i < cols; i++)
                  if (i < row.length)
                    Container(
                      color: row[i].shade == null ? null : Color(row[i].shade!),
                      padding: const EdgeInsets.all(4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final p in row[i].paragraphs)
                            DocParagraphView(
                              paragraph: p,
                              query: query,
                              baseSize: 9.5,
                              compact: true,
                            ),
                        ],
                      ),
                    )
                  else
                    const SizedBox.shrink(),
              ],
            ),
        ],
      ),
    );
  }
}

/// A slide rendered at its natural size in points.
class SlideView extends StatelessWidget {
  const SlideView({
    super.key,
    required this.slide,
    required this.width,
    required this.height,
    this.query = '',
  });

  final DocSlide slide;
  final double width;
  final double height;
  final String query;

  @override
  Widget build(BuildContext context) {
    // Slides are fixed-size artwork: the system font size must not reflow them.
    return MediaQuery.withNoTextScaling(
      child: Container(
        width: width,
        height: height,
        color: Color(slide.background ?? 0xFFFFFFFF),
        child: ClipRect(
          child: Stack(
            children: [
              for (final s in slide.shapes)
                Positioned(
                  left: s.x,
                  top: s.y,
                  width: math.max(s.width, 1),
                  height: math.max(s.height, 1),
                  child: _shape(s),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Default text colour for [shape]: white on dark fills and backgrounds.
  Color _inkFor(SlideShape shape) {
    var under = Color.alphaBlend(
      Color(slide.background ?? 0xFFFFFFFF),
      Colors.white,
    );
    for (final s in slide.shapes) {
      final covers = s.width >= width * 0.95 && s.height >= height * 0.95;
      if (identical(s, shape)) break;
      if (covers && s.fill != null) {
        under = Color.alphaBlend(Color(s.fill!), under);
      }
    }
    if (shape.fill != null) {
      under = Color.alphaBlend(Color(shape.fill!), under);
    }
    return under.computeLuminance() < 0.2 ? Colors.white : _ink;
  }

  Widget _shape(SlideShape s) {
    if (s.image != null) {
      return Image.memory(
        s.image!,
        fit: BoxFit.fill,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    if (s.table != null) {
      return SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Table(
          border: TableBorder.all(color: const Color(0xFF9AA3B5), width: 0.8),
          children: [
            for (final row in s.table!)
              TableRow(
                children: [
                  for (final cell in row)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: Text.rich(
                        TextSpan(
                          children: highlightSpans(
                            cell,
                            const TextStyle(fontSize: 12, color: _ink),
                            query,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      );
    }
    final ink = _inkFor(s);
    // Like PowerPoint, text that is taller than its box spills over rather
    // than being cut off.
    return Container(
      decoration: BoxDecoration(
        color: s.fill == null ? null : Color(s.fill!),
        border: s.border == null ? null : Border.all(color: Color(s.border!)),
      ),
      child: s.paragraphs.isEmpty
          ? null
          : Padding(
              padding: EdgeInsets.fromLTRB(
                math.min(s.insetLeft, s.width / 3),
                math.min(s.insetTop, s.height / 3),
                math.min(s.insetRight, s.width / 3),
                math.min(s.insetBottom, s.height / 3),
              ),
              child: OverflowBox(
                alignment: s.verticalCenter
                    ? Alignment.center
                    : (s.anchorBottom
                          ? Alignment.bottomCenter
                          : Alignment.topCenter),
                minHeight: 0,
                maxHeight: double.infinity,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final p in s.paragraphs)
                      DocParagraphView(
                        paragraph: p,
                        query: query,
                        baseSize: 18,
                        compact: true,
                        ink: ink,
                        wrap: !s.noWrap,
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Scrollable spreadsheet grid with a frozen header row.
class SheetGrid extends StatelessWidget {
  const SheetGrid({
    super.key,
    required this.sheet,
    required this.verticalController,
    this.query = '',
    this.zoom = 1,
  });

  final SheetData sheet;
  final ScrollController verticalController;
  final String query;
  final double zoom;

  static const double rowHeight = 30;
  static const double rowHeaderWidth = 46;

  double _colWidth(int c) {
    final chars = sheet.columnWidths[c];
    final w = chars == null ? 96.0 : (chars * 7 + 10).clamp(36, 420).toDouble();
    return w * zoom;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final headerBg = dark ? const Color(0xFF1B2333) : const Color(0xFFEEF1F6);
    final headerFg = dark ? const Color(0xFFB8C0D0) : const Color(0xFF5F687C);
    final cellBg = dark ? const Color(0xFF121826) : Colors.white;
    final cellFg = dark ? const Color(0xFFE6E9F0) : _ink;
    final grid = dark ? const Color(0xFF2A3346) : const Color(0xFFE3E7EF);
    final cols = sheet.columnCount;
    final widths = [for (var c = 0; c < cols; c++) _colWidth(c)];
    final total = rowHeaderWidth + widths.fold<double>(0, (a, b) => a + b);
    final rh = rowHeight * zoom;
    final fontSize = 12.5 * zoom;
    final merged = <(int, int)>{};
    for (final m in sheet.merges) {
      for (var r = m.$1; r <= m.$3 && r < sheet.rowCount; r++) {
        for (var c = m.$2; c <= m.$4 && c < cols; c++) {
          if (r != m.$1 || c != m.$2) merged.add((r, c));
        }
      }
    }

    Widget cell(String text, double w, {bool header = false, Color? bg}) {
      return Container(
        width: w,
        height: rh,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: header
            ? Alignment.center
            : (double.tryParse(text.replaceAll(',', '')) != null
                  ? Alignment.centerRight
                  : AlignmentDirectional.centerStart),
        decoration: BoxDecoration(
          color: bg ?? (header ? headerBg : cellBg),
          border: Border(
            right: BorderSide(color: grid, width: 0.6),
            bottom: BorderSide(color: grid, width: 0.6),
          ),
        ),
        child: Text.rich(
          TextSpan(
            children: highlightSpans(
              text,
              TextStyle(
                fontSize: header ? fontSize * 0.88 : fontSize,
                color: header ? headerFg : cellFg,
                fontWeight: header ? FontWeight.w600 : FontWeight.w400,
                fontFamilyFallback: const ['Noto Naskh Arabic'],
              ),
              header ? '' : query,
            ),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
        ),
      );
    }

    if (cols == 0) {
      return const Center(child: Text('This sheet is empty.'));
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: total,
        child: Column(
          children: [
            Row(
              children: [
                cell('', rowHeaderWidth, header: true),
                for (var c = 0; c < cols; c++)
                  cell(columnName(c), widths[c], header: true),
              ],
            ),
            Expanded(
              child: ListView.builder(
                controller: verticalController,
                itemExtent: rh,
                itemCount: sheet.rowCount,
                itemBuilder: (context, r) {
                  final row = sheet.rows[r];
                  final frozen = r < sheet.frozenRows;
                  return Row(
                    children: [
                      cell('${r + 1}', rowHeaderWidth, header: true),
                      for (var c = 0; c < cols; c++)
                        cell(
                          merged.contains((r, c)) ? '' : row[c],
                          widths[c],
                          bg: frozen ? headerBg.withValues(alpha: 0.6) : null,
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
