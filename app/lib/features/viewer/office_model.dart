import 'dart:typed_data';

/// File families the in-app viewer understands.
enum OfficeFormat {
  docx,
  pptx,
  xlsx,
  odt,
  ods,
  odp,
  rtf,
  csv,
  tsv,
  text,
  legacyDoc,
  legacyXls,
  legacyPpt,
  pdf,
  unknown;

  /// Detects the format from a file name / extension.
  static OfficeFormat fromPath(String path) {
    final lower = path.toLowerCase();
    final dot = lower.lastIndexOf('.');
    final ext = dot < 0 ? '' : lower.substring(dot + 1);
    return fromExtension(ext);
  }

  static OfficeFormat fromExtension(String ext) {
    switch (ext.toLowerCase().replaceAll('.', '')) {
      case 'docx':
      case 'docm':
      case 'dotx':
        return OfficeFormat.docx;
      case 'pptx':
      case 'pptm':
      case 'ppsx':
      case 'potx':
        return OfficeFormat.pptx;
      case 'xlsx':
      case 'xlsm':
      case 'xltx':
        return OfficeFormat.xlsx;
      case 'odt':
        return OfficeFormat.odt;
      case 'ods':
        return OfficeFormat.ods;
      case 'odp':
        return OfficeFormat.odp;
      case 'rtf':
        return OfficeFormat.rtf;
      case 'csv':
        return OfficeFormat.csv;
      case 'tsv':
        return OfficeFormat.tsv;
      case 'txt':
      case 'text':
      case 'md':
      case 'markdown':
      case 'log':
      case 'json':
      case 'xml':
      case 'html':
      case 'htm':
      case 'yaml':
      case 'yml':
      case 'ini':
        return OfficeFormat.text;
      case 'doc':
      case 'dot':
        return OfficeFormat.legacyDoc;
      case 'xls':
        return OfficeFormat.legacyXls;
      case 'ppt':
      case 'pps':
        return OfficeFormat.legacyPpt;
      case 'pdf':
        return OfficeFormat.pdf;
      default:
        return OfficeFormat.unknown;
    }
  }

  /// How the content is laid out in the viewer.
  OfficeLayout get layout => switch (this) {
    OfficeFormat.pptx || OfficeFormat.odp => OfficeLayout.slides,
    OfficeFormat.xlsx ||
    OfficeFormat.ods ||
    OfficeFormat.csv ||
    OfficeFormat.tsv => OfficeLayout.sheets,
    OfficeFormat.pdf => OfficeLayout.pdf,
    _ => OfficeLayout.pages,
  };

  /// Short label for badges ("DOCX").
  String get label => switch (this) {
    OfficeFormat.docx => 'DOCX',
    OfficeFormat.pptx => 'PPTX',
    OfficeFormat.xlsx => 'XLSX',
    OfficeFormat.odt => 'ODT',
    OfficeFormat.ods => 'ODS',
    OfficeFormat.odp => 'ODP',
    OfficeFormat.rtf => 'RTF',
    OfficeFormat.csv => 'CSV',
    OfficeFormat.tsv => 'TSV',
    OfficeFormat.text => 'TXT',
    OfficeFormat.legacyDoc => 'DOC',
    OfficeFormat.legacyXls => 'XLS',
    OfficeFormat.legacyPpt => 'PPT',
    OfficeFormat.pdf => 'PDF',
    OfficeFormat.unknown => 'FILE',
  };

  bool get isViewable => this != OfficeFormat.unknown;
}

enum OfficeLayout { pages, slides, sheets, pdf }

/// Every extension (lower-case, no dot) that the viewer can open.
const Set<String> kViewerExtensions = {
  'pdf',
  'docx', 'docm', 'dotx', 'doc', 'dot', 'odt', 'rtf', //
  'pptx', 'pptm', 'ppsx', 'potx', 'ppt', 'pps', 'odp', //
  'xlsx', 'xlsm', 'xltx', 'xls', 'ods', 'csv', 'tsv', //
  'txt', 'text', 'md', 'markdown', 'log', 'json', 'xml', 'html', 'htm',
  'yaml', 'yml', 'ini',
};

/// Office/text extensions (everything viewable except PDF).
Set<String> get kOfficeExtensions =>
    kViewerExtensions.where((e) => e != 'pdf').toSet();

enum DocAlign { start, center, end, justify }

/// A run of uniformly formatted text.
class DocRun {
  const DocRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.size,
    this.color,
    this.link = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;

  /// Font size in points.
  final double? size;

  /// ARGB colour.
  final int? color;
  final bool link;
}

class DocParagraph {
  const DocParagraph({
    this.lineSpacing,
    required this.runs,
    this.headingLevel = 0,
    this.align = DocAlign.start,
    this.listMarker,
    this.indentLevel = 0,
    this.monospace = false,
  });

  /// Multiple of single line spacing, when the file sets one.
  final double? lineSpacing;
  final List<DocRun> runs;

  /// 0 = body text; 1..6 heading levels.
  final int headingLevel;
  final DocAlign align;

  /// "•", "1.", "a)" … when the paragraph is a list item.
  final String? listMarker;
  final int indentLevel;
  final bool monospace;

  String get text => runs.map((r) => r.text).join();

  bool get isEmpty => text.trim().isEmpty && listMarker == null;
}

sealed class DocBlock {
  const DocBlock();
}

class ParagraphBlock extends DocBlock {
  const ParagraphBlock(this.paragraph);
  final DocParagraph paragraph;
}

class DocCell {
  const DocCell(this.paragraphs, {this.colSpan = 1, this.shade});
  final List<DocParagraph> paragraphs;
  final int colSpan;
  final int? shade;

  String get text => paragraphs.map((p) => p.text).join('\n');
}

class TableBlock extends DocBlock {
  const TableBlock(this.rows);
  final List<List<DocCell>> rows;
}

class ImageBlock extends DocBlock {
  const ImageBlock(this.bytes, {this.widthPt, this.heightPt});
  final Uint8List bytes;
  final double? widthPt;
  final double? heightPt;
}

class PageBreakBlock extends DocBlock {
  const PageBreakBlock();
}

/// A positioned element on a slide. Coordinates are in points.
class SlideShape {
  const SlideShape({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.paragraphs = const [],
    this.image,
    this.fill,
    this.border,
    this.table,
    this.verticalCenter = false,
    this.anchorBottom = false,
    this.noWrap = false,
    this.insetLeft = 7.2,
    this.insetTop = 3.6,
    this.insetRight = 7.2,
    this.insetBottom = 3.6,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final List<DocParagraph> paragraphs;
  final Uint8List? image;
  final int? fill;
  final int? border;
  final List<List<String>>? table;
  final bool verticalCenter;
  final bool anchorBottom;

  /// Text keeps to its own lines (`wrap="none"`).
  final bool noWrap;

  /// Text insets in points.
  final double insetLeft;
  final double insetTop;
  final double insetRight;
  final double insetBottom;

  String get text {
    final buf = StringBuffer(paragraphs.map((p) => p.text).join('\n'));
    for (final row in table ?? const <List<String>>[]) {
      buf.write('\n${row.join('  ')}');
    }
    return buf.toString();
  }
}

class DocSlide {
  const DocSlide({required this.shapes, this.background, this.notes = ''});
  final List<SlideShape> shapes;
  final int? background;
  final String notes;

  String get text => shapes.map((s) => s.text).join('\n');
}

class SheetData {
  const SheetData({
    required this.name,
    required this.rows,
    this.columnWidths = const {},
    this.merges = const [],
    this.frozenRows = 0,
    this.frozenCols = 0,
    this.truncated = false,
  });

  final String name;

  /// Dense rows; every row has the same length ([columnCount]).
  final List<List<String>> rows;

  /// Column index → width in characters.
  final Map<int, double> columnWidths;

  /// Merged ranges as (firstRow, firstCol, lastRow, lastCol), zero based.
  final List<(int, int, int, int)> merges;
  final int frozenRows;
  final int frozenCols;
  final bool truncated;

  int get rowCount => rows.length;
  int get columnCount => rows.isEmpty ? 0 : rows.first.length;

  String get text => rows.map((r) => r.join('\t')).join('\n');
}

/// Parsed, render-ready representation of an office/text file.
class ParsedDocument {
  const ParsedDocument({
    required this.format,
    this.blocks = const [],
    this.slides = const [],
    this.slideWidth = 960,
    this.slideHeight = 540,
    this.sheets = const [],
    this.notice,
  });

  final OfficeFormat format;
  final List<DocBlock> blocks;
  final List<DocSlide> slides;

  /// Slide size in points.
  final double slideWidth;
  final double slideHeight;
  final List<SheetData> sheets;

  /// Optional banner, e.g. for legacy formats.
  final String? notice;

  OfficeLayout get layout => format.layout;

  /// Flow content split into readable pages (explicit page breaks plus a
  /// soft length limit so very long documents stay paged).
  List<List<DocBlock>> get pages => paginateBlocks(blocks);

  int get unitCount => switch (layout) {
    OfficeLayout.slides => slides.length,
    OfficeLayout.sheets => sheets.length,
    _ => pages.length,
  };

  /// Plain text of the whole document (for search, OCR cache, sharing).
  String get plainText {
    switch (layout) {
      case OfficeLayout.slides:
        return slides.map((s) => s.text).join('\n\n');
      case OfficeLayout.sheets:
        return sheets.map((s) => s.text).join('\n\n');
      case OfficeLayout.pages:
      case OfficeLayout.pdf:
        return blocks.map(blockText).join('\n');
    }
  }
}

String blockText(DocBlock block) => switch (block) {
  ParagraphBlock(:final paragraph) => paragraph.text,
  TableBlock(:final rows) =>
    rows.map((r) => r.map((c) => c.text).join('\t')).join('\n'),
  ImageBlock() => '',
  PageBreakBlock() => '',
};

/// Approximate characters that fit on an A4 page of body text.
const int _kCharsPerPage = 2600;

List<List<DocBlock>> paginateBlocks(List<DocBlock> blocks) {
  final pages = <List<DocBlock>>[];
  var current = <DocBlock>[];
  var weight = 0;
  for (final block in blocks) {
    if (block is PageBreakBlock) {
      if (current.isNotEmpty) {
        pages.add(current);
        current = <DocBlock>[];
        weight = 0;
      }
      continue;
    }
    final w = switch (block) {
      ParagraphBlock(:final paragraph) =>
        // Every paragraph costs at least one line (~80 chars).
        paragraph.text.length < 80 ? 80 : paragraph.text.length,
      TableBlock(:final rows) => rows.length * 90,
      ImageBlock(:final heightPt) => ((heightPt ?? 240) * 6).round(),
      PageBreakBlock() => 0,
    };
    if (current.isNotEmpty && weight + w > _kCharsPerPage) {
      pages.add(current);
      current = <DocBlock>[];
      weight = 0;
    }
    current.add(block);
    weight += w;
  }
  if (current.isNotEmpty || pages.isEmpty) pages.add(current);
  return pages;
}
