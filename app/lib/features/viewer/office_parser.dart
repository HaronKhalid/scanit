import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'office_model.dart';

/// Thrown when a file cannot be understood at all.
class OfficeParseException implements Exception {
  const OfficeParseException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Pure-Dart, isolate-safe parser for office and text documents.
///
/// No Flutter imports: safe to call from `Isolate.run`.
abstract final class OfficeParser {
  /// Row/column caps for spreadsheets to keep memory bounded.
  static const int maxSheetRows = 5000;
  static const int maxSheetCols = 200;

  /// Hard cap on flow blocks to keep huge documents responsive.
  static const int maxBlocks = 20000;

  static ParsedDocument parse(Uint8List bytes, OfficeFormat format) {
    if (bytes.isEmpty) {
      throw const OfficeParseException('The file is empty.');
    }
    try {
      switch (format) {
        case OfficeFormat.docx:
          return _DocxParser(_unzip(bytes)).parse();
        case OfficeFormat.pptx:
          return _PptxParser(_unzip(bytes)).parse();
        case OfficeFormat.xlsx:
          return _XlsxParser(_unzip(bytes)).parse();
        case OfficeFormat.odt:
        case OfficeFormat.ods:
        case OfficeFormat.odp:
          return _OdfParser(_unzip(bytes), format).parse();
        case OfficeFormat.rtf:
          return ParsedDocument(
            format: format,
            blocks: _paragraphsFromText(parseRtf(decodeText(bytes))),
          );
        case OfficeFormat.csv:
        case OfficeFormat.tsv:
          return ParsedDocument(
            format: format,
            sheets: [
              _sheetFromRows(
                'Sheet 1',
                parseDelimited(
                  decodeText(bytes),
                  format == OfficeFormat.tsv ? '\t' : _guessDelimiter(bytes),
                ),
              ),
            ],
          );
        case OfficeFormat.text:
          return ParsedDocument(
            format: format,
            blocks: _paragraphsFromText(decodeText(bytes), monospace: true),
          );
        case OfficeFormat.legacyDoc:
        case OfficeFormat.legacyXls:
        case OfficeFormat.legacyPpt:
          final text = extractLegacyText(bytes);
          return ParsedDocument(
            format: format,
            blocks: _paragraphsFromText(
              text.isEmpty ? 'No readable text was found in this file.' : text,
            ),
            notice:
                'Older ${format.label} format – showing the text only. '
                'Save it as ${format.label}X for full layout.',
          );
        case OfficeFormat.pdf:
          return const ParsedDocument(format: OfficeFormat.pdf);
        case OfficeFormat.unknown:
          throw const OfficeParseException(
            'This file type is not supported yet.',
          );
      }
    } on OfficeParseException {
      rethrow;
    } catch (e) {
      throw OfficeParseException(
        'This ${format.label} file looks damaged or uses an unsupported '
        'feature ($e).',
      );
    }
  }

  static Archive _unzip(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
      throw const OfficeParseException(
        'This file is not a valid Office document (it is not a ZIP package).',
      );
    }
    return ZipDecoder().decodeBytes(bytes);
  }
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// Decodes text bytes honouring UTF-8/UTF-16 BOMs; falls back to Latin-1.
String decodeText(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _decodeUtf16(bytes.sublist(2), littleEndian: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _decodeUtf16(bytes.sublist(2), littleEndian: false);
  }
  var start = 0;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    start = 3;
  }
  try {
    return utf8.decode(bytes.sublist(start));
  } on FormatException {
    return latin1.decode(bytes.sublist(start), allowInvalid: true);
  }
}

String _decodeUtf16(Uint8List bytes, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    units.add(
      littleEndian
          ? bytes[i] | (bytes[i + 1] << 8)
          : (bytes[i] << 8) | bytes[i + 1],
    );
  }
  return String.fromCharCodes(units);
}

List<DocBlock> _paragraphsFromText(String text, {bool monospace = false}) {
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final blocks = <DocBlock>[];
  for (final line in lines) {
    if (blocks.length >= OfficeParser.maxBlocks) break;
    if (line == '\f') {
      blocks.add(const PageBreakBlock());
      continue;
    }
    blocks.add(
      ParagraphBlock(DocParagraph(runs: [DocRun(line)], monospace: monospace)),
    );
  }
  return blocks;
}

String _guessDelimiter(Uint8List bytes) {
  final sample = decodeText(
    bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes,
  ).split('\n').first;
  final counts = {
    ',': ','.allMatches(sample).length,
    ';': ';'.allMatches(sample).length,
    '\t': '\t'.allMatches(sample).length,
  };
  return counts.entries.reduce((a, b) => b.value > a.value ? b : a).value == 0
      ? ','
      : counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

/// RFC 4180-style delimited text parser (quotes, escaped quotes, newlines).
List<List<String>> parseDelimited(String text, String delimiter) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  final d = delimiter.codeUnitAt(0);
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (inQuotes) {
      if (c == 0x22) {
        if (i + 1 < text.length && text.codeUnitAt(i + 1) == 0x22) {
          field.writeCharCode(0x22);
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.writeCharCode(c);
      }
      continue;
    }
    if (c == 0x22 && field.isEmpty) {
      inQuotes = true;
    } else if (c == d) {
      row.add(field.toString());
      field.clear();
    } else if (c == 0x0A || c == 0x0D) {
      if (c == 0x0D && i + 1 < text.length && text.codeUnitAt(i + 1) == 0x0A) {
        i++;
      }
      row.add(field.toString());
      field.clear();
      rows.add(row);
      row = <String>[];
      if (rows.length > OfficeParser.maxSheetRows) break;
    } else {
      field.writeCharCode(c);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    rows.add(row);
  }
  return rows;
}

SheetData _sheetFromRows(
  String name,
  List<List<String>> raw, {
  Map<int, double> widths = const {},
  List<(int, int, int, int)> merges = const [],
  int frozenRows = 0,
  int frozenCols = 0,
}) {
  var truncated = raw.length > OfficeParser.maxSheetRows;
  final rows = truncated ? raw.sublist(0, OfficeParser.maxSheetRows) : raw;
  var cols = 0;
  for (final r in rows) {
    cols = math.max(cols, r.length);
  }
  if (cols > OfficeParser.maxSheetCols) {
    cols = OfficeParser.maxSheetCols;
    truncated = true;
  }
  final dense = [
    for (final r in rows)
      List<String>.generate(cols, (i) => i < r.length ? r[i] : ''),
  ];
  return SheetData(
    name: name,
    rows: dense,
    columnWidths: widths,
    merges: merges,
    frozenRows: frozenRows,
    frozenCols: frozenCols,
    truncated: truncated,
  );
}

/// Best-effort text extraction from legacy binary Office files (OLE2).
///
/// Scans for runs of printable UTF-16LE and 8-bit text and keeps whichever
/// encoding yields more content.
String extractLegacyText(Uint8List bytes) {
  bool printable(int c) =>
      (c >= 0x20 && c < 0x7F) ||
      c == 0x09 ||
      (c >= 0xA0 && c <= 0x24F) ||
      (c >= 0x0600 && c <= 0x06FF) ||
      (c >= 0x2000 && c <= 0x206F);

  final utf16 = <String>[];
  final cur = StringBuffer();
  void flush16() {
    final s = cur.toString().trim();
    if (s.length >= 4 && _looksLikeWords(s)) utf16.add(s);
    cur.clear();
  }

  for (var i = 0; i + 1 < bytes.length; i += 2) {
    final c = bytes[i] | (bytes[i + 1] << 8);
    if (printable(c)) {
      cur.writeCharCode(c);
    } else if (c == 0x0D || c == 0x0A || c == 0x0B) {
      flush16();
      utf16.add('');
    } else {
      flush16();
    }
  }
  flush16();

  final ascii = <String>[];
  cur.clear();
  void flush8() {
    final s = cur.toString().trim();
    if (s.length >= 6 && _looksLikeWords(s)) ascii.add(s);
    cur.clear();
  }

  for (var i = 0; i < bytes.length; i++) {
    final c = bytes[i];
    if ((c >= 0x20 && c < 0x7F) || c == 0x09) {
      cur.writeCharCode(c);
    } else if (c == 0x0D || c == 0x0A) {
      flush8();
      ascii.add('');
    } else {
      flush8();
    }
  }
  flush8();

  int len(List<String> l) => l.fold(0, (a, s) => a + s.length);
  final best = len(utf16) >= len(ascii) ? utf16 : ascii;
  // Collapse repeated blank lines.
  final out = <String>[];
  for (final line in best) {
    if (line.isEmpty && (out.isEmpty || out.last.isEmpty)) continue;
    out.add(line);
  }
  return out.join('\n').trim();
}

bool _looksLikeWords(String s) {
  var letters = 0;
  var spaces = 0;
  for (final c in s.codeUnits) {
    if ((c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        (c >= 0x0600 && c <= 0x06FF) ||
        (c >= 0xC0 && c <= 0x24F)) {
      letters++;
    } else if (c == 0x20) {
      spaces++;
    }
  }
  if (letters < s.length * 0.55) return false;
  // Long runs without any spaces are usually binary noise or identifiers.
  return s.length < 24 || spaces > 0;
}

/// Minimal RTF to plain text conversion.
String parseRtf(String rtf) {
  if (!rtf.trimLeft().startsWith('{\\rtf')) return rtf;
  const skipDestinations = {
    'fonttbl',
    'colortbl',
    'stylesheet',
    'info',
    'pict',
    'object',
    'header',
    'footer',
    'headerl',
    'headerr',
    'footerl',
    'footerr',
    'listtable',
    'listoverridetable',
    'rsidtbl',
    'generator',
    'themedata',
    'colorschememapping',
    'latentstyles',
    'datastore',
    'xmlnstbl',
    'fldinst',
  };
  final out = StringBuffer();
  final stack = <bool>[]; // skip flag per group
  var skip = false;
  var ucSkip = 1;
  var pendingSkip = 0;
  var i = 0;
  while (i < rtf.length) {
    final ch = rtf[i];
    if (ch == '{') {
      stack.add(skip);
      i++;
      continue;
    }
    if (ch == '}') {
      skip = stack.isEmpty ? false : stack.removeLast();
      i++;
      continue;
    }
    if (ch == '\\') {
      i++;
      if (i >= rtf.length) break;
      final next = rtf[i];
      if (next == '\\' || next == '{' || next == '}') {
        if (!skip) out.write(next);
        i++;
        continue;
      }
      if (next == '*') {
        skip = true;
        i++;
        continue;
      }
      if (next == "'") {
        final hex = rtf.length >= i + 3 ? rtf.substring(i + 1, i + 3) : '';
        i += 3;
        if (pendingSkip > 0) {
          pendingSkip--;
          continue;
        }
        final code = int.tryParse(hex, radix: 16);
        if (!skip && code != null) {
          out.write(latin1.decode([code]));
        }
        continue;
      }
      if (next == '\n' || next == '\r') {
        if (!skip) out.write('\n');
        i++;
        continue;
      }
      if (next == '~') {
        if (!skip) out.write(' ');
        i++;
        continue;
      }
      // Control word.
      final start = i;
      while (i < rtf.length && _isAsciiLetter(rtf.codeUnitAt(i))) {
        i++;
      }
      final word = rtf.substring(start, i);
      final numStart = i;
      if (i < rtf.length && (rtf[i] == '-' || _isDigit(rtf.codeUnitAt(i)))) {
        i++;
        while (i < rtf.length && _isDigit(rtf.codeUnitAt(i))) {
          i++;
        }
      }
      final param = int.tryParse(rtf.substring(numStart, i));
      if (i < rtf.length && rtf[i] == ' ') i++;
      if (word.isEmpty) {
        i++;
        continue;
      }
      if (skipDestinations.contains(word)) {
        skip = true;
      } else if (skip) {
        continue;
      } else if (word == 'par' || word == 'line' || word == 'row') {
        out.write('\n');
      } else if (word == 'page') {
        out.write('\n\f\n');
      } else if (word == 'tab' || word == 'cell') {
        out.write('\t');
      } else if (word == 'uc' && param != null) {
        ucSkip = param;
      } else if (word == 'u' && param != null) {
        out.writeCharCode(param < 0 ? param + 65536 : param);
        pendingSkip = ucSkip;
      } else if (word == 'emdash') {
        out.write('—');
      } else if (word == 'endash') {
        out.write('–');
      } else if (word == 'bullet') {
        out.write('•');
      } else if (word == 'lquote' || word == 'rquote') {
        out.write("'");
      } else if (word == 'ldblquote' || word == 'rdblquote') {
        out.write('"');
      }
      continue;
    }
    if (ch == '\r' || ch == '\n') {
      i++;
      continue;
    }
    if (pendingSkip > 0) {
      pendingSkip--;
      i++;
      continue;
    }
    if (!skip) out.write(ch);
    i++;
  }
  return out.toString().trim();
}

bool _isAsciiLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

// --- XML helpers (namespace-prefix agnostic) -------------------------------

Iterable<XmlElement> _kids(XmlElement el, String local) =>
    el.childElements.where((e) => e.name.local == local);

XmlElement? _kid(XmlElement? el, String local) {
  if (el == null) return null;
  for (final e in el.childElements) {
    if (e.name.local == local) return e;
  }
  return null;
}

XmlElement? _path(XmlElement? el, List<String> locals) {
  var cur = el;
  for (final l in locals) {
    cur = _kid(cur, l);
    if (cur == null) return null;
  }
  return cur;
}

Iterable<XmlElement> _descendants(XmlElement el, String local) =>
    el.descendantElements.where((e) => e.name.local == local);

String? _attr(XmlElement? el, String local) {
  if (el == null) return null;
  for (final a in el.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

/// Reads an OOXML on/off property (`<w:b/>`, `<w:b w:val="0"/>`).
bool _onOff(XmlElement? el) {
  if (el == null) return false;
  final v = _attr(el, 'val');
  return v == null || !(v == '0' || v == 'false' || v == 'none');
}

int? _hexColor(String? hex) {
  if (hex == null || hex.length != 6) return null;
  final v = int.tryParse(hex, radix: 16);
  return v == null ? null : 0xFF000000 | v;
}

XmlElement? _xmlOf(Archive archive, String path) {
  final file = archive.findFile(path);
  if (file == null) return null;
  final text = utf8.decode(file.content, allowMalformed: true);
  return XmlDocument.parse(text).rootElement;
}

Uint8List? _bytesOf(Archive archive, String path) {
  final file = archive.findFile(path);
  if (file == null) return null;
  final bytes = file.content;
  return bytes.isEmpty ? null : Uint8List.fromList(bytes);
}

/// Parses a `.rels` part into id → absolute package path.
Map<String, String> _rels(Archive archive, String partPath) {
  final slash = partPath.lastIndexOf('/');
  final dir = slash < 0 ? '' : partPath.substring(0, slash);
  final name = partPath.substring(slash + 1);
  final relsPath = dir.isEmpty ? '_rels/$name.rels' : '$dir/_rels/$name.rels';
  final root = _xmlOf(archive, relsPath);
  final map = <String, String>{};
  if (root == null) return map;
  for (final rel in _kids(root, 'Relationship')) {
    final id = _attr(rel, 'Id');
    final target = _attr(rel, 'Target');
    if (id == null || target == null) continue;
    if (_attr(rel, 'TargetMode') == 'External') {
      map[id] = target;
      continue;
    }
    map[id] = _resolvePath(dir, target);
  }
  return map;
}

Map<String, String> _relTypes(Archive archive, String partPath) {
  final slash = partPath.lastIndexOf('/');
  final dir = slash < 0 ? '' : partPath.substring(0, slash);
  final name = partPath.substring(slash + 1);
  final root = _xmlOf(
    archive,
    dir.isEmpty ? '_rels/$name.rels' : '$dir/_rels/$name.rels',
  );
  final map = <String, String>{};
  if (root == null) return map;
  for (final rel in _kids(root, 'Relationship')) {
    final type = _attr(rel, 'Type') ?? '';
    final target = _attr(rel, 'Target');
    if (target == null) continue;
    map[type.split('/').last] = _resolvePath(dir, target);
  }
  return map;
}

String _resolvePath(String baseDir, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final parts = baseDir.isEmpty ? <String>[] : baseDir.split('/');
  for (final seg in target.split('/')) {
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (seg != '.' && seg.isNotEmpty) {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

const double _emuPerPt = 12700;

bool _isImageBytes(Uint8List b) {
  if (b.length < 4) return false;
  // PNG, JPEG, GIF, BMP, WEBP(RIFF)
  return (b[0] == 0x89 && b[1] == 0x50) ||
      (b[0] == 0xFF && b[1] == 0xD8) ||
      (b[0] == 0x47 && b[1] == 0x49) ||
      (b[0] == 0x42 && b[1] == 0x4D) ||
      (b[0] == 0x52 && b[1] == 0x49);
}

// ---------------------------------------------------------------------------
// DOCX
// ---------------------------------------------------------------------------

class _DocxStyle {
  int heading = 0;
  bool? bold;
  double? size;
  String? basedOn;
}

class _DocxParser {
  _DocxParser(this.archive);

  final Archive archive;
  final Map<String, _DocxStyle> _styles = {};
  final Map<String, Map<int, String>> _numFormats = {}; // numId → lvl → fmt
  final Map<String, Map<int, String>> _numText = {};
  final Map<String, List<int>> _numCounters = {};
  late Map<String, String> _docRels;
  final List<DocBlock> _blocks = [];

  ParsedDocument parse() {
    const docPath = 'word/document.xml';
    final root = _xmlOf(archive, docPath);
    if (root == null) {
      throw const OfficeParseException('This is not a Word document.');
    }
    _docRels = _rels(archive, docPath);
    _loadStyles();
    _loadNumbering();
    final body = _kid(root, 'body');
    if (body != null) _readContainer(body, _blocks);
    return ParsedDocument(format: OfficeFormat.docx, blocks: _blocks);
  }

  void _loadStyles() {
    final root = _xmlOf(archive, 'word/styles.xml');
    if (root == null) return;
    for (final s in _kids(root, 'style')) {
      final id = _attr(s, 'styleId');
      if (id == null) continue;
      final name = (_attr(_kid(s, 'name'), 'val') ?? '').toLowerCase();
      final style = _DocxStyle();
      final m = RegExp(r'^heading\s*(\d)').firstMatch(name);
      if (m != null) {
        style.heading = int.parse(m.group(1)!).clamp(1, 6);
      } else if (name == 'title') {
        style.heading = 1;
      } else if (name == 'subtitle') {
        style.heading = 3;
      }
      final outline = _attr(_path(s, ['pPr', 'outlineLvl']), 'val');
      if (style.heading == 0 && outline != null) {
        final lvl = int.tryParse(outline);
        if (lvl != null && lvl < 6) style.heading = lvl + 1;
      }
      final rPr = _kid(s, 'rPr');
      if (rPr != null) {
        if (_kid(rPr, 'b') != null) style.bold = _onOff(_kid(rPr, 'b'));
        final sz = double.tryParse(_attr(_kid(rPr, 'sz'), 'val') ?? '');
        if (sz != null) style.size = sz / 2;
      }
      style.basedOn = _attr(_kid(s, 'basedOn'), 'val');
      _styles[id] = style;
    }
  }

  int _headingOf(String? styleId) {
    var id = styleId;
    for (var depth = 0; id != null && depth < 8; depth++) {
      final s = _styles[id];
      if (s == null) return 0;
      if (s.heading > 0) return s.heading;
      id = s.basedOn;
    }
    return 0;
  }

  void _loadNumbering() {
    final root = _xmlOf(archive, 'word/numbering.xml');
    if (root == null) return;
    final abstract = <String, Map<int, (String, String)>>{};
    for (final a in _kids(root, 'abstractNum')) {
      final id = _attr(a, 'abstractNumId');
      if (id == null) continue;
      final lvls = <int, (String, String)>{};
      for (final l in _kids(a, 'lvl')) {
        final ilvl = int.tryParse(_attr(l, 'ilvl') ?? '') ?? 0;
        lvls[ilvl] = (
          _attr(_kid(l, 'numFmt'), 'val') ?? 'bullet',
          _attr(_kid(l, 'lvlText'), 'val') ?? '%1.',
        );
      }
      abstract[id] = lvls;
    }
    for (final n in _kids(root, 'num')) {
      final numId = _attr(n, 'numId');
      final absId = _attr(_kid(n, 'abstractNumId'), 'val');
      if (numId == null || absId == null) continue;
      final lvls = abstract[absId] ?? const {};
      _numFormats[numId] = {for (final e in lvls.entries) e.key: e.value.$1};
      _numText[numId] = {for (final e in lvls.entries) e.key: e.value.$2};
    }
  }

  String? _listMarker(String numId, int ilvl) {
    if (numId == '0') return null;
    final fmt = _numFormats[numId]?[ilvl] ?? 'bullet';
    if (fmt == 'bullet' || fmt == 'none') {
      return fmt == 'none' ? '' : const ['•', '◦', '▪'][ilvl % 3];
    }
    final counters = _numCounters.putIfAbsent(numId, () => List.filled(9, 0));
    if (ilvl < 9) {
      counters[ilvl]++;
      for (var i = ilvl + 1; i < 9; i++) {
        counters[i] = 0;
      }
    }
    final template = _numText[numId]?[ilvl] ?? '%${ilvl + 1}.';
    return template.replaceAllMapped(RegExp(r'%(\d)'), (m) {
      final level = int.parse(m.group(1)!) - 1;
      final value = level >= 0 && level < 9 ? math.max(counters[level], 1) : 1;
      final lvlFmt = _numFormats[numId]?[level] ?? fmt;
      return _formatNumber(value, lvlFmt);
    });
  }

  void _readContainer(XmlElement container, List<DocBlock> out) {
    for (final el in container.childElements) {
      if (out.length >= OfficeParser.maxBlocks) return;
      switch (el.name.local) {
        case 'p':
          _readParagraph(el, out);
        case 'tbl':
          out.add(_readTable(el));
        case 'sdt':
          final content = _kid(el, 'sdtContent');
          if (content != null) _readContainer(content, out);
        case 'customXml':
        case 'ins':
        case 'smartTag':
          _readContainer(el, out);
        default:
          break;
      }
    }
  }

  void _readParagraph(XmlElement p, List<DocBlock> out) {
    final pPr = _kid(p, 'pPr');
    final styleId = _attr(_kid(pPr, 'pStyle'), 'val');
    var heading = _headingOf(styleId);
    final outline = _attr(_kid(pPr, 'outlineLvl'), 'val');
    if (heading == 0 && outline != null) {
      final lvl = int.tryParse(outline);
      if (lvl != null && lvl < 6) heading = lvl + 1;
    }
    final align = switch (_attr(_kid(pPr, 'jc'), 'val')) {
      'center' => DocAlign.center,
      'right' || 'end' => DocAlign.end,
      'both' || 'distribute' => DocAlign.justify,
      _ => DocAlign.start,
    };
    String? marker;
    var indent = 0;
    final numPr = _kid(pPr, 'numPr');
    if (numPr != null) {
      final numId = _attr(_kid(numPr, 'numId'), 'val');
      indent = int.tryParse(_attr(_kid(numPr, 'ilvl'), 'val') ?? '') ?? 0;
      if (numId != null) marker = _listMarker(numId, indent);
    }
    if (_kid(pPr, 'pageBreakBefore') != null &&
        _onOff(_kid(pPr, 'pageBreakBefore'))) {
      out.add(const PageBreakBlock());
    }

    final runs = <DocRun>[];
    final trailing = <DocBlock>[];
    void readRuns(XmlElement parent, {bool link = false}) {
      for (final child in parent.childElements) {
        switch (child.name.local) {
          case 'r':
            _readRun(child, runs, trailing, link: link, paraStyle: styleId);
          case 'hyperlink':
            readRuns(child, link: true);
          case 'ins':
          case 'smartTag':
          case 'customXml':
          case 'fldSimple':
            readRuns(child, link: link);
          case 'sdt':
            final c = _kid(child, 'sdtContent');
            if (c != null) readRuns(c, link: link);
          default:
            break;
        }
      }
    }

    readRuns(p);
    // Page breaks inside runs split the paragraph.
    final para = DocParagraph(
      runs: runs,
      headingLevel: heading,
      align: align,
      listMarker: marker == '' ? null : marker,
      indentLevel: indent,
    );
    out.add(ParagraphBlock(para));
    out.addAll(trailing);
  }

  void _readRun(
    XmlElement r,
    List<DocRun> runs,
    List<DocBlock> trailing, {
    required bool link,
    String? paraStyle,
  }) {
    final rPr = _kid(r, 'rPr');
    final styleSize = _styles[paraStyle]?.size;
    final styleBold = _styles[paraStyle]?.bold ?? false;
    final bold = _kid(rPr, 'b') != null ? _onOff(_kid(rPr, 'b')) : styleBold;
    final italic = _onOff(_kid(rPr, 'i'));
    final u = _kid(rPr, 'u');
    final underline = u != null && _attr(u, 'val') != 'none';
    final strike = _onOff(_kid(rPr, 'strike')) || _onOff(_kid(rPr, 'dstrike'));
    final sz = double.tryParse(_attr(_kid(rPr, 'sz'), 'val') ?? '');
    final size = sz != null ? sz / 2 : styleSize;
    final colorVal = _attr(_kid(rPr, 'color'), 'val');
    final color = colorVal == 'auto' ? null : _hexColor(colorVal);
    final caps = _onOff(_kid(rPr, 'caps'));
    if (_onOff(_kid(rPr, 'vanish'))) return;

    final buf = StringBuffer();
    void flush() {
      if (buf.isEmpty) return;
      final text = caps ? buf.toString().toUpperCase() : buf.toString();
      runs.add(
        DocRun(
          text,
          bold: bold,
          italic: italic,
          underline: underline || link,
          strike: strike,
          size: size,
          color: link && color == null ? 0xFF2350E6 : color,
          link: link,
        ),
      );
      buf.clear();
    }

    for (final c in r.childElements) {
      switch (c.name.local) {
        case 't':
          buf.write(c.innerText);
        case 'tab':
          buf.write('\t');
        case 'br':
        case 'cr':
          if (_attr(c, 'type') == 'page') {
            flush();
            trailing.add(const PageBreakBlock());
          } else {
            buf.write('\n');
          }
        case 'noBreakHyphen':
          buf.write('-');
        case 'sym':
          final code = int.tryParse(_attr(c, 'char') ?? '', radix: 16);
          if (code != null) buf.writeCharCode(code >= 0xF000 ? 0x2022 : code);
        case 'drawing':
        case 'pict':
          flush();
          final img = _readDrawing(c);
          if (img != null) trailing.add(img);
        default:
          break;
      }
    }
    flush();
  }

  ImageBlock? _readDrawing(XmlElement drawing) {
    String? embed;
    for (final blip in _descendants(drawing, 'blip')) {
      embed = _attr(blip, 'embed');
      if (embed != null) break;
    }
    if (embed == null) {
      for (final im in _descendants(drawing, 'imagedata')) {
        embed = _attr(im, 'id');
        if (embed != null) break;
      }
    }
    if (embed == null) return null;
    final target = _docRels[embed];
    if (target == null) return null;
    final bytes = _bytesOf(archive, target);
    if (bytes == null || !_isImageBytes(bytes)) return null;
    double? w;
    double? h;
    for (final ext in _descendants(drawing, 'extent')) {
      final cx = double.tryParse(_attr(ext, 'cx') ?? '');
      final cy = double.tryParse(_attr(ext, 'cy') ?? '');
      if (cx != null && cy != null) {
        w = cx / _emuPerPt;
        h = cy / _emuPerPt;
        break;
      }
    }
    return ImageBlock(bytes, widthPt: w, heightPt: h);
  }

  TableBlock _readTable(XmlElement tbl) {
    final rows = <List<DocCell>>[];
    for (final tr in _kids(tbl, 'tr')) {
      final cells = <DocCell>[];
      for (final tc in _kids(tr, 'tc')) {
        final tcPr = _kid(tc, 'tcPr');
        final span = int.tryParse(_attr(_kid(tcPr, 'gridSpan'), 'val') ?? '');
        final vMerge = _kid(tcPr, 'vMerge');
        final continued = vMerge != null && _attr(vMerge, 'val') != 'restart';
        final shade = _hexColor(_attr(_kid(tcPr, 'shd'), 'fill'));
        final inner = <DocBlock>[];
        if (!continued) _readContainer(tc, inner);
        final paras = <DocParagraph>[];
        for (final b in inner) {
          if (b is ParagraphBlock) paras.add(b.paragraph);
          if (b is TableBlock) {
            // Flatten nested tables into text lines.
            for (final row in b.rows) {
              paras.add(
                DocParagraph(
                  runs: [DocRun(row.map((c) => c.text).join('  |  '))],
                ),
              );
            }
          }
        }
        cells.add(DocCell(paras, colSpan: span ?? 1, shade: shade));
      }
      rows.add(cells);
    }
    return TableBlock(rows);
  }
}

String _formatNumber(int value, String fmt) {
  switch (fmt) {
    case 'lowerLetter':
      return _letters(value).toLowerCase();
    case 'upperLetter':
      return _letters(value);
    case 'lowerRoman':
      return _roman(value).toLowerCase();
    case 'upperRoman':
      return _roman(value);
    default:
      return '$value';
  }
}

String _letters(int n) {
  var v = n;
  final buf = StringBuffer();
  while (v > 0) {
    v--;
    buf.write(String.fromCharCode(65 + v % 26));
    v ~/= 26;
  }
  return buf.toString().split('').reversed.join();
}

String _roman(int n) {
  const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const syms = [
    'M',
    'CM',
    'D',
    'CD',
    'C',
    'XC',
    'L',
    'XL',
    'X',
    'IX',
    'V',
    'IV',
    'I',
  ];
  var v = n.clamp(1, 3999);
  final buf = StringBuffer();
  for (var i = 0; i < vals.length; i++) {
    while (v >= vals[i]) {
      buf.write(syms[i]);
      v -= vals[i];
    }
  }
  return buf.toString();
}

// ---------------------------------------------------------------------------
// PPTX
// ---------------------------------------------------------------------------

class _Xfrm {
  const _Xfrm(this.x, this.y, this.w, this.h);
  final double x, y, w, h;
}

class _PptxParser {
  _PptxParser(this.archive);
  final Archive archive;
  final Map<String, Map<String, _Xfrm>> _placeholderCache = {};
  Map<String, int> _theme = const {};
  double _cx = 12192000;
  double _cy = 6858000;

  ParsedDocument parse() {
    const presPath = 'ppt/presentation.xml';
    final pres = _xmlOf(archive, presPath);
    if (pres == null) {
      throw const OfficeParseException('This is not a PowerPoint file.');
    }
    final sz = _kid(pres, 'sldSz');
    final cx = double.tryParse(_attr(sz, 'cx') ?? '') ?? 12192000;
    final cy = double.tryParse(_attr(sz, 'cy') ?? '') ?? 6858000;
    _cx = cx;
    _cy = cy;
    final rels = _rels(archive, presPath);
    _loadTheme(presPath);
    final slides = <DocSlide>[];
    final ids = _kid(pres, 'sldIdLst');
    final order = <String>[];
    if (ids != null) {
      for (final s in _kids(ids, 'sldId')) {
        final rid = _attr(s, 'id') == null ? null : _ridOf(s);
        final target = rid == null ? null : rels[rid];
        if (target != null) order.add(target);
      }
    }
    if (order.isEmpty) {
      // Fallback: slides by number.
      final names =
          archive.files
              .map((f) => f.name)
              .where((n) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(n))
              .toList()
            ..sort((a, b) => _num(a).compareTo(_num(b)));
      order.addAll(names);
    }
    for (final path in order) {
      final slide = _readSlide(path);
      if (slide != null) slides.add(slide);
    }
    return ParsedDocument(
      format: OfficeFormat.pptx,
      slides: slides,
      slideWidth: cx / _emuPerPt,
      slideHeight: cy / _emuPerPt,
    );
  }

  String? _ridOf(XmlElement el) {
    for (final a in el.attributes) {
      if (a.name.local == 'id' && a.name.prefix == 'r') return a.value;
    }
    return null;
  }

  static int _num(String path) =>
      int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(path)?.group(1) ?? '') ??
      0;

  void _loadTheme(String presPath) {
    final types = _relTypes(archive, presPath);
    final themePath = types['theme'];
    var root = themePath == null ? null : _xmlOf(archive, themePath);
    root ??= _xmlOf(archive, 'ppt/theme/theme1.xml');
    if (root == null) return;
    final scheme = _descendants(root, 'clrScheme').firstOrNull;
    if (scheme == null) return;
    final map = <String, int>{};
    for (final c in scheme.childElements) {
      final srgb = _kid(c, 'srgbClr');
      final sys = _kid(c, 'sysClr');
      final v = _hexColor(_attr(srgb, 'val') ?? _attr(sys, 'lastClr'));
      if (v != null) map[c.name.local] = v;
    }
    map['tx1'] = map['dk1'] ?? 0xFF000000;
    map['bg1'] = map['lt1'] ?? 0xFFFFFFFF;
    map['tx2'] = map['dk2'] ?? 0xFF1F2937;
    map['bg2'] = map['lt2'] ?? 0xFFF3F4F6;
    _theme = map;
  }

  int? _color(XmlElement? fillParent) {
    if (fillParent == null) return null;
    var solid = fillParent.name.local == 'solidFill'
        ? fillParent
        : _kid(fillParent, 'solidFill');
    // Gradients are approximated by their first stop.
    solid ??= _path(fillParent, ['gradFill', 'gsLst', 'gs']);
    return solid == null ? null : _colorChild(solid);
  }

  /// ARGB of the colour element inside [parent], with its modifiers applied.
  int? _colorChild(XmlElement parent) {
    for (final el in parent.childElements) {
      final base = switch (el.name.local) {
        'srgbClr' => _hexColor(_attr(el, 'val')),
        'schemeClr' => _theme[_attr(el, 'val')],
        'sysClr' => _hexColor(_attr(el, 'lastClr')),
        'prstClr' => switch (_attr(el, 'val')) {
          'white' => 0xFFFFFFFF,
          'black' => 0xFF000000,
          _ => null,
        },
        _ => null,
      };
      if (base != null) return _modify(base, el);
    }
    return null;
  }

  int _modify(int argb, XmlElement el) {
    var r = ((argb >> 16) & 0xFF) / 255;
    var g = ((argb >> 8) & 0xFF) / 255;
    var b = (argb & 0xFF) / 255;
    var alpha = 1.0;
    var lumMod = 1.0;
    var lumOff = 0.0;
    for (final m in el.childElements) {
      final v = (double.tryParse(_attr(m, 'val') ?? '') ?? 100000) / 100000;
      switch (m.name.local) {
        case 'alpha':
          alpha = v;
        case 'lumMod':
          lumMod = v;
        case 'lumOff':
          lumOff = v;
        case 'shade':
          r *= v;
          g *= v;
          b *= v;
        case 'tint':
          r = 1 - (1 - r) * v;
          g = 1 - (1 - g) * v;
          b = 1 - (1 - b) * v;
      }
    }
    if (lumMod != 1 || lumOff != 0) {
      final hi = math.max(r, math.max(g, b));
      final lo = math.min(r, math.min(g, b));
      final l = (hi + lo) / 2;
      final target = (l * lumMod + lumOff).clamp(0.0, 1.0);
      // Move towards white or black to reach the new lightness.
      double shift(double c) => target >= l
          ? (l >= 1 ? c : c + (1 - c) * (target - l) / (1 - l))
          : (l <= 0 ? c : c * target / l);
      r = shift(r);
      g = shift(g);
      b = shift(b);
    }
    int ch(double x) => (x.clamp(0.0, 1.0) * 255).round();
    return (ch(alpha) << 24) | (ch(r) << 16) | (ch(g) << 8) | ch(b);
  }

  _Xfrm? _xfrmOf(XmlElement? spPr) {
    final xfrm = spPr == null
        ? null
        : (spPr.name.local == 'xfrm' ? spPr : _kid(spPr, 'xfrm'));
    if (xfrm == null) return null;
    final off = _kid(xfrm, 'off');
    final ext = _kid(xfrm, 'ext');
    final x = double.tryParse(_attr(off, 'x') ?? '');
    final y = double.tryParse(_attr(off, 'y') ?? '');
    final w = double.tryParse(_attr(ext, 'cx') ?? '');
    final h = double.tryParse(_attr(ext, 'cy') ?? '');
    if (x == null || y == null || w == null || h == null) return null;
    return _Xfrm(x, y, w, h);
  }

  /// Placeholder key → transform declared on a layout/master part.
  Map<String, _Xfrm> _placeholders(String? partPath) {
    if (partPath == null) return const {};
    return _placeholderCache.putIfAbsent(partPath, () {
      final root = _xmlOf(archive, partPath);
      final map = <String, _Xfrm>{};
      if (root == null) return map;
      final tree = _path(root, ['cSld', 'spTree']);
      if (tree == null) return map;
      for (final sp in _kids(tree, 'sp')) {
        final ph = _descendants(sp, 'ph').firstOrNull;
        if (ph == null) continue;
        final xf = _xfrmOf(_kid(sp, 'spPr'));
        if (xf == null) continue;
        final type = _attr(ph, 'type') ?? 'body';
        final idx = _attr(ph, 'idx');
        map['type:$type'] ??= xf;
        if (idx != null) map['idx:$idx'] ??= xf;
      }
      return map;
    });
  }

  DocSlide? _readSlide(String path) {
    final root = _xmlOf(archive, path);
    if (root == null) return null;
    final rels = _rels(archive, path);
    final types = _relTypes(archive, path);
    final layoutPath = types['slideLayout'];
    final masterPath = layoutPath == null
        ? null
        : _relTypes(archive, layoutPath)['slideMaster'];
    final layoutPh = _placeholders(layoutPath);
    final masterPh = _placeholders(masterPath);

    final cSld = _kid(root, 'cSld');
    final layout = layoutPath == null ? null : _xmlOf(archive, layoutPath);
    final master = masterPath == null ? null : _xmlOf(archive, masterPath);
    int? bg;
    for (final part in [root, layout, master]) {
      final node = _path(part, ['cSld', 'bg']);
      final ref = _kid(node, 'bgRef');
      bg =
          _color(_kid(node, 'bgPr')) ?? (ref == null ? null : _colorChild(ref));
      if (bg != null) break;
    }
    final shapes = <SlideShape>[];
    // Decorations drawn by the master and layout sit behind the slide.
    void inherit(XmlElement? part, String? partPath) {
      final tree = _path(part, ['cSld', 'spTree']);
      if (tree == null || partPath == null) return;
      _readTree(
        tree,
        shapes,
        _rels(archive, partPath),
        const {},
        const {},
        null,
        decorationsOnly: true,
      );
    }

    if (_attr(root, 'showMasterSp') != '0') {
      if (_attr(layout, 'showMasterSp') != '0') inherit(master, masterPath);
      inherit(layout, layoutPath);
    }
    final tree = _kid(cSld, 'spTree');
    if (tree != null) {
      _readTree(tree, shapes, rels, layoutPh, masterPh, null);
    }

    var notes = '';
    final notesPath = types['notesSlide'];
    if (notesPath != null) {
      final n = _xmlOf(archive, notesPath);
      if (n != null) {
        final bodies = _descendants(n, 'sp').where((sp) {
          final type = _attr(_descendants(sp, 'ph').firstOrNull, 'type');
          return type != 'sldNum' && type != 'sldImg' && type != 'dt';
        });
        notes = bodies
            .expand((sp) => _descendants(sp, 't'))
            .map((t) => t.innerText)
            .join(' ')
            .replaceAll(RegExp(r'\s+'), ' ');
      }
    }
    return DocSlide(shapes: shapes, background: bg, notes: notes.trim());
  }

  void _readTree(
    XmlElement tree,
    List<SlideShape> out,
    Map<String, String> rels,
    Map<String, _Xfrm> layoutPh,
    Map<String, _Xfrm> masterPh,
    // (offX, offY, scaleX, scaleY, chOffX, chOffY) for groups.
    List<double>? group, {
    bool decorationsOnly = false,
  }) {
    _Xfrm map(_Xfrm x) {
      if (group == null) return x;
      return _Xfrm(
        group[0] + (x.x - group[4]) * group[2],
        group[1] + (x.y - group[5]) * group[3],
        x.w * group[2],
        x.h * group[3],
      );
    }

    for (final el in tree.childElements) {
      if (decorationsOnly &&
          el.name.local != 'grpSp' &&
          _descendants(el, 'ph').isNotEmpty) {
        continue;
      }
      switch (el.name.local) {
        case 'sp':
          final spPr = _kid(el, 'spPr');
          var xf = _xfrmOf(spPr);
          if (xf == null) {
            final ph = _descendants(el, 'ph').firstOrNull;
            if (ph != null) {
              final type = _attr(ph, 'type') ?? 'body';
              final idx = _attr(ph, 'idx');
              xf =
                  (idx != null ? layoutPh['idx:$idx'] : null) ??
                  layoutPh['type:$type'] ??
                  (idx != null ? masterPh['idx:$idx'] : null) ??
                  masterPh['type:$type'] ??
                  _defaultPlaceholder(type, masterPh);
            }
          }
          if (xf == null) continue;
          xf = map(xf);
          final paragraphs = _readTextBody(_kid(el, 'txBody'), el);
          var fill = _color(spPr);
          if (fill != null && fill >>> 24 == 0) fill = null;
          final ln = _kid(spPr, 'ln');
          final border = ln == null ? null : _color(ln);
          final bodyPr = _path(el, ['txBody', 'bodyPr']);
          final anchor = _attr(bodyPr, 'anchor');
          double inset(String name, double fallback) {
            final v = double.tryParse(_attr(bodyPr, name) ?? '');
            return v == null ? fallback : v / _emuPerPt;
          }

          if (paragraphs.isEmpty && fill == null && border == null) continue;
          out.add(
            SlideShape(
              x: xf.x / _emuPerPt,
              y: xf.y / _emuPerPt,
              width: xf.w / _emuPerPt,
              height: xf.h / _emuPerPt,
              paragraphs: paragraphs,
              fill: fill,
              border: border,
              verticalCenter: anchor == 'ctr',
              anchorBottom: anchor == 'b',
              noWrap: _attr(bodyPr, 'wrap') == 'none',
              insetLeft: inset('lIns', 7.2),
              insetTop: inset('tIns', 3.6),
              insetRight: inset('rIns', 7.2),
              insetBottom: inset('bIns', 3.6),
            ),
          );
        case 'pic':
          var xf = _xfrmOf(_kid(el, 'spPr'));
          final blip = _descendants(el, 'blip').firstOrNull;
          final embed = _attr(blip, 'embed');
          if (xf == null || embed == null) continue;
          final target = rels[embed];
          final bytes = target == null ? null : _bytesOf(archive, target);
          if (bytes == null || !_isImageBytes(bytes)) continue;
          xf = map(xf);
          out.add(
            SlideShape(
              x: xf.x / _emuPerPt,
              y: xf.y / _emuPerPt,
              width: xf.w / _emuPerPt,
              height: xf.h / _emuPerPt,
              image: bytes,
            ),
          );
        case 'grpSp':
          final gx = _kid(_kid(el, 'grpSpPr'), 'xfrm');
          final off = _kid(gx, 'off');
          final ext = _kid(gx, 'ext');
          final chOff = _kid(gx, 'chOff');
          final chExt = _kid(gx, 'chExt');
          double v(XmlElement? e, String a) =>
              double.tryParse(_attr(e, a) ?? '') ?? 0;
          final scaleX = v(chExt, 'cx') == 0
              ? 1.0
              : v(ext, 'cx') / v(chExt, 'cx');
          final scaleY = v(chExt, 'cy') == 0
              ? 1.0
              : v(ext, 'cy') / v(chExt, 'cy');
          final local = [
            v(off, 'x'),
            v(off, 'y'),
            scaleX,
            scaleY,
            v(chOff, 'x'),
            v(chOff, 'y'),
          ];
          // Compose with the parent group transform.
          final composed = group == null
              ? local
              : [
                  group[0] + (local[0] - group[4]) * group[2],
                  group[1] + (local[1] - group[5]) * group[3],
                  local[2] * group[2],
                  local[3] * group[3],
                  local[4],
                  local[5],
                ];
          _readTree(
            el,
            out,
            rels,
            layoutPh,
            masterPh,
            composed,
            decorationsOnly: decorationsOnly,
          );
        case 'graphicFrame':
          final xfEl = _kid(el, 'xfrm');
          var xf = _xfrmOf(xfEl);
          final tbl = _descendants(el, 'tbl').firstOrNull;
          if (xf == null || tbl == null) continue;
          xf = map(xf);
          final rows = <List<String>>[
            for (final tr in _kids(tbl, 'tr'))
              [
                for (final tc in _kids(tr, 'tc'))
                  _descendants(tc, 'p')
                      .map(
                        (p) =>
                            _descendants(p, 't').map((t) => t.innerText).join(),
                      )
                      .join('\n'),
              ],
          ];
          out.add(
            SlideShape(
              x: xf.x / _emuPerPt,
              y: xf.y / _emuPerPt,
              width: xf.w / _emuPerPt,
              height: xf.h / _emuPerPt,
              table: rows,
            ),
          );
        default:
          break;
      }
    }
  }

  _Xfrm? _defaultPlaceholder(String type, Map<String, _Xfrm> masterPh) {
    final isTitle = type == 'ctrTitle' || type == 'title';
    final fromMaster = isTitle ? masterPh['type:title'] : masterPh['type:body'];
    if (fromMaster != null) return fromMaster;
    // Standard Office layout positions as a last resort.
    if (type == 'ctrTitle') {
      return _Xfrm(_cx * 0.125, _cy * 0.3, _cx * 0.75, _cy * 0.2);
    }
    if (isTitle) return _Xfrm(_cx * 0.07, _cy * 0.05, _cx * 0.86, _cy * 0.17);
    if (type == 'subTitle') {
      return _Xfrm(_cx * 0.125, _cy * 0.53, _cx * 0.75, _cy * 0.2);
    }
    if (type == 'body' || type == 'obj') {
      return _Xfrm(_cx * 0.07, _cy * 0.25, _cx * 0.86, _cy * 0.65);
    }
    return null;
  }

  List<DocParagraph> _readTextBody(XmlElement? txBody, XmlElement shape) {
    if (txBody == null) return const [];
    final ph = _descendants(shape, 'ph').firstOrNull;
    final phType = ph == null ? null : (_attr(ph, 'type') ?? 'body');
    final isTitle = phType == 'title' || phType == 'ctrTitle';
    final defaultSize = isTitle ? 36.0 : (phType == null ? 18.0 : 22.0);
    final scale = _fontScale(_kid(txBody, 'bodyPr'));
    final out = <DocParagraph>[];
    for (final p in _kids(txBody, 'p')) {
      final pPr = _kid(p, 'pPr');
      final align = switch (_attr(pPr, 'algn')) {
        'ctr' => DocAlign.center,
        'r' => DocAlign.end,
        'just' || 'dist' => DocAlign.justify,
        _ => DocAlign.start,
      };
      final lvl = int.tryParse(_attr(pPr, 'lvl') ?? '') ?? 0;
      final buChar = _attr(_kid(pPr, 'buChar'), 'char');
      final noBullet = _kid(pPr, 'buNone') != null;
      final runs = <DocRun>[];
      final endSize = double.tryParse(_attr(_kid(p, 'endParaRPr'), 'sz') ?? '');
      for (final r in p.childElements) {
        final local = r.name.local;
        if (local != 'r' && local != 'fld' && local != 'br') continue;
        if (local == 'br') {
          runs.add(const DocRun('\n'));
          continue;
        }
        final rPr = _kid(r, 'rPr');
        final sz = double.tryParse(_attr(rPr, 'sz') ?? '');
        runs.add(
          DocRun(
            _kid(r, 't')?.innerText ?? '',
            bold:
                _attr(rPr, 'b') == '1' || (isTitle && _attr(rPr, 'b') == null),
            italic: _attr(rPr, 'i') == '1',
            underline: (_attr(rPr, 'u') ?? 'none') != 'none',
            strike: (_attr(rPr, 'strike') ?? 'noStrike') != 'noStrike',
            size:
                (sz != null ? sz / 100 : (endSize ?? defaultSize * 100) / 100) *
                scale,
            color: _color(rPr),
          ),
        );
      }
      final text = runs.map((r) => r.text).join();
      final bullet =
          !noBullet &&
              (buChar != null ||
                  (phType == 'body' && !isTitle && text.trim().isNotEmpty))
          ? (buChar ?? '•')
          : null;
      final spacing = double.tryParse(
        _attr(_path(pPr, ['lnSpc', 'spcPct']), 'val') ?? '',
      );
      out.add(
        DocParagraph(
          lineSpacing: spacing == null ? null : spacing / 100000,
          runs: runs.isEmpty
              ? [DocRun('', size: (endSize ?? defaultSize * 100) / 100 * scale)]
              : runs,
          align: align,
          listMarker: bullet,
          indentLevel: lvl,
          headingLevel: isTitle ? 1 : 0,
        ),
      );
    }
    // Drop trailing empty paragraphs.
    while (out.isNotEmpty && out.last.text.trim().isEmpty) {
      out.removeLast();
    }
    return out;
  }

  double _fontScale(XmlElement? bodyPr) {
    final auto = _kid(bodyPr, 'normAutofit');
    final scale = double.tryParse(_attr(auto, 'fontScale') ?? '');
    return scale == null ? 1 : scale / 100000;
  }
}

// ---------------------------------------------------------------------------
// XLSX
// ---------------------------------------------------------------------------

class _XlsxParser {
  _XlsxParser(this.archive);
  final Archive archive;
  List<String> _shared = const [];
  List<int> _xfNumFmt = const [];
  Map<int, String> _customFormats = const {};
  bool _date1904 = false;

  ParsedDocument parse() {
    const wbPath = 'xl/workbook.xml';
    final wb = _xmlOf(archive, wbPath);
    if (wb == null) {
      throw const OfficeParseException('This is not an Excel workbook.');
    }
    _date1904 = _attr(_kid(wb, 'workbookPr'), 'date1904') == '1';
    final rels = _rels(archive, wbPath);
    _loadSharedStrings();
    _loadStyles();
    final sheets = <SheetData>[];
    final list = _kid(wb, 'sheets');
    for (final s
        in list == null ? const <XmlElement>[] : _kids(list, 'sheet')) {
      if (_attr(s, 'state') == 'hidden' || _attr(s, 'state') == 'veryHidden') {
        continue;
      }
      String? rid;
      for (final a in s.attributes) {
        if (a.name.local == 'id' && a.name.prefix != null) rid = a.value;
      }
      final target = rid == null ? null : rels[rid];
      if (target == null) continue;
      final name = _attr(s, 'name') ?? 'Sheet ${sheets.length + 1}';
      final sheet = _readSheet(name, target);
      if (sheet != null) sheets.add(sheet);
    }
    if (sheets.isEmpty) {
      sheets.add(const SheetData(name: 'Sheet 1', rows: []));
    }
    return ParsedDocument(format: OfficeFormat.xlsx, sheets: sheets);
  }

  void _loadSharedStrings() {
    final root = _xmlOf(archive, 'xl/sharedStrings.xml');
    if (root == null) return;
    _shared = [
      for (final si in _kids(root, 'si'))
        _descendants(si, 't')
            .where((t) => t.parentElement?.name.local != 'rPh')
            .map((t) => t.innerText)
            .join(),
    ];
  }

  void _loadStyles() {
    final root = _xmlOf(archive, 'xl/styles.xml');
    if (root == null) return;
    final custom = <int, String>{};
    final fmts = _kid(root, 'numFmts');
    if (fmts != null) {
      for (final f in _kids(fmts, 'numFmt')) {
        final id = int.tryParse(_attr(f, 'numFmtId') ?? '');
        if (id != null) custom[id] = _attr(f, 'formatCode') ?? '';
      }
    }
    _customFormats = custom;
    final xfs = _kid(root, 'cellXfs');
    _xfNumFmt = [
      for (final xf in xfs == null ? const <XmlElement>[] : _kids(xfs, 'xf'))
        int.tryParse(_attr(xf, 'numFmtId') ?? '') ?? 0,
    ];
  }

  bool _isDateFormat(int styleIndex) {
    if (styleIndex < 0 || styleIndex >= _xfNumFmt.length) return false;
    final id = _xfNumFmt[styleIndex];
    if ((id >= 14 && id <= 22) || (id >= 45 && id <= 47)) return true;
    final code = _customFormats[id];
    if (code == null) return false;
    final stripped = code
        .replaceAll(RegExp(r'"[^"]*"'), '')
        .replaceAll(RegExp(r'\[[^\]]*\]'), '')
        .toLowerCase();
    return RegExp(r'[dy]|mm?m').hasMatch(stripped) && !stripped.contains('0.0');
  }

  bool _isPercent(int styleIndex) {
    if (styleIndex < 0 || styleIndex >= _xfNumFmt.length) return false;
    final id = _xfNumFmt[styleIndex];
    return id == 9 || id == 10 || (_customFormats[id]?.contains('%') ?? false);
  }

  SheetData? _readSheet(String name, String path) {
    final root = _xmlOf(archive, path);
    if (root == null) return null;
    final data = _kid(root, 'sheetData');
    final cells = <int, Map<int, String>>{};
    var maxRow = -1;
    var maxCol = -1;
    var truncated = false;
    if (data != null) {
      var rowCursor = 0;
      for (final row in _kids(data, 'row')) {
        final r = (int.tryParse(_attr(row, 'r') ?? '') ?? (rowCursor + 1)) - 1;
        rowCursor = r + 1;
        if (r >= OfficeParser.maxSheetRows) {
          truncated = true;
          break;
        }
        var colCursor = 0;
        for (final c in _kids(row, 'c')) {
          final ref = _attr(c, 'r');
          final col = ref == null ? colCursor : _colIndex(ref);
          colCursor = col + 1;
          if (col >= OfficeParser.maxSheetCols) {
            truncated = true;
            continue;
          }
          final value = _cellValue(c);
          if (value.isEmpty) continue;
          (cells[r] ??= {})[col] = value;
          maxRow = math.max(maxRow, r);
          maxCol = math.max(maxCol, col);
        }
      }
    }
    final widths = <int, double>{};
    final cols = _kid(root, 'cols');
    if (cols != null) {
      for (final col in _kids(cols, 'col')) {
        final min = int.tryParse(_attr(col, 'min') ?? '') ?? 1;
        final max = math.min(
          int.tryParse(_attr(col, 'max') ?? '') ?? min,
          OfficeParser.maxSheetCols,
        );
        final w = double.tryParse(_attr(col, 'width') ?? '');
        if (w == null || _attr(col, 'hidden') == '1') continue;
        for (var i = min; i <= max; i++) {
          widths[i - 1] = w;
        }
      }
    }
    final merges = <(int, int, int, int)>[];
    final mc = _kid(root, 'mergeCells');
    if (mc != null) {
      for (final m in _kids(mc, 'mergeCell')) {
        final ref = _attr(m, 'ref');
        if (ref == null || !ref.contains(':')) continue;
        final parts = ref.split(':');
        final a = _cellRef(parts[0]);
        final b = _cellRef(parts[1]);
        merges.add((a.$1, a.$2, b.$1, b.$2));
      }
    }
    var frozenRows = 0;
    var frozenCols = 0;
    final pane = _descendants(root, 'pane').firstOrNull;
    if (pane != null && (_attr(pane, 'state') ?? '').startsWith('frozen')) {
      frozenRows = double.tryParse(_attr(pane, 'ySplit') ?? '')?.round() ?? 0;
      frozenCols = double.tryParse(_attr(pane, 'xSplit') ?? '')?.round() ?? 0;
    }
    final rows = [
      for (var r = 0; r <= maxRow; r++)
        List<String>.generate(maxCol + 1, (c) => cells[r]?[c] ?? ''),
    ];
    return SheetData(
      name: name,
      rows: rows,
      columnWidths: widths,
      merges: merges,
      frozenRows: frozenRows,
      frozenCols: frozenCols,
      truncated: truncated,
    );
  }

  String _cellValue(XmlElement c) {
    final t = _attr(c, 't');
    final v = _kid(c, 'v')?.innerText;
    switch (t) {
      case 's':
        final i = int.tryParse(v ?? '');
        return i != null && i >= 0 && i < _shared.length ? _shared[i] : '';
      case 'inlineStr':
        return _descendants(c, 't').map((e) => e.innerText).join();
      case 'b':
        return v == '1' ? 'TRUE' : 'FALSE';
      case 'str':
      case 'e':
        return v ?? '';
      default:
        if (v == null || v.isEmpty) return '';
        final number = double.tryParse(v);
        if (number == null) return v;
        final style = int.tryParse(_attr(c, 's') ?? '') ?? -1;
        if (_isDateFormat(style)) return _excelDate(number);
        if (_isPercent(style)) return '${_trimNumber(number * 100)}%';
        return _trimNumber(number);
    }
  }

  String _excelDate(double serial) {
    final base = _date1904 ? DateTime.utc(1904) : DateTime.utc(1899, 12, 30);
    final ms = (serial * 86400000).round();
    final dt = base.add(Duration(milliseconds: ms));
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${dt.year}-${two(dt.month)}-${two(dt.day)}';
    final hasTime = serial != serial.truncateToDouble();
    if (serial < 1 && serial > 0) return '${two(dt.hour)}:${two(dt.minute)}';
    return hasTime ? '$date ${two(dt.hour)}:${two(dt.minute)}' : date;
  }
}

String _trimNumber(double n) {
  if (n == n.roundToDouble() && n.abs() < 1e15) return n.toInt().toString();
  var s = n.toStringAsFixed(6);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s;
}

int _colIndex(String ref) {
  var col = 0;
  for (final c in ref.codeUnits) {
    if (c >= 0x41 && c <= 0x5A) {
      col = col * 26 + (c - 0x40);
    } else if (c >= 0x61 && c <= 0x7A) {
      col = col * 26 + (c - 0x60);
    } else {
      break;
    }
  }
  return col - 1;
}

(int, int) _cellRef(String ref) {
  final col = _colIndex(ref);
  final row = int.tryParse(ref.replaceAll(RegExp(r'[A-Za-z$]'), '')) ?? 1;
  return (row - 1, col);
}

/// Spreadsheet column name for a zero-based index (0 → A, 27 → AB).
String columnName(int index) => _letters(index + 1);

// ---------------------------------------------------------------------------
// OpenDocument (odt / ods / odp)
// ---------------------------------------------------------------------------

class _OdfParser {
  _OdfParser(this.archive, this.format);
  final Archive archive;
  final OfficeFormat format;

  ParsedDocument parse() {
    final root = _xmlOf(archive, 'content.xml');
    if (root == null) {
      throw const OfficeParseException('This is not an OpenDocument file.');
    }
    final body = _path(root, ['body']);
    if (body == null) return ParsedDocument(format: format);
    switch (format) {
      case OfficeFormat.ods:
        final sheet = _kid(body, 'spreadsheet');
        return ParsedDocument(
          format: format,
          sheets: [
            if (sheet != null)
              for (final t in _kids(sheet, 'table')) _readSheet(t),
          ],
        );
      case OfficeFormat.odp:
        final pres = _kid(body, 'presentation');
        final (w, h) = _pageSize();
        return ParsedDocument(
          format: format,
          slideWidth: w,
          slideHeight: h,
          slides: [
            if (pres != null)
              for (final page in _kids(pres, 'page')) _readSlide(page),
          ],
        );
      default:
        final text = _kid(body, 'text');
        final blocks = <DocBlock>[];
        if (text != null) _readText(text, blocks, 0);
        return ParsedDocument(format: format, blocks: blocks);
    }
  }

  (double, double) _pageSize() {
    final styles = _xmlOf(archive, 'styles.xml');
    if (styles != null) {
      for (final pl in _descendants(styles, 'page-layout-properties')) {
        final w = _length(_attr(pl, 'page-width'));
        final h = _length(_attr(pl, 'page-height'));
        if (w != null && h != null && w > 0 && h > 0) return (w, h);
      }
    }
    return (793.7, 446.5); // 28cm × 15.75cm
  }

  void _readText(XmlElement el, List<DocBlock> out, int listDepth) {
    for (final c in el.childElements) {
      if (out.length >= OfficeParser.maxBlocks) return;
      switch (c.name.local) {
        case 'h':
          final level = int.tryParse(_attr(c, 'outline-level') ?? '') ?? 1;
          out.add(
            ParagraphBlock(
              DocParagraph(
                runs: [DocRun(_odfText(c))],
                headingLevel: level.clamp(1, 6),
              ),
            ),
          );
        case 'p':
          out.add(ParagraphBlock(DocParagraph(runs: [DocRun(_odfText(c))])));
        case 'list':
          for (final item in _kids(c, 'list-item')) {
            final inner = <DocBlock>[];
            _readText(item, inner, listDepth + 1);
            var first = true;
            for (final b in inner) {
              if (b is ParagraphBlock && first) {
                out.add(
                  ParagraphBlock(
                    DocParagraph(
                      runs: b.paragraph.runs,
                      listMarker: '•',
                      indentLevel: listDepth,
                    ),
                  ),
                );
                first = false;
              } else {
                out.add(b);
              }
            }
          }
        case 'table':
          final sheet = _readSheet(c);
          out.add(
            TableBlock([
              for (final r in sheet.rows)
                [
                  for (final cell in r)
                    DocCell([
                      DocParagraph(runs: [DocRun(cell)]),
                    ]),
                ],
            ]),
          );
        case 'section':
        case 'index-body':
        case 'table-of-content':
          _readText(c, out, listDepth);
        case 'soft-page-break':
          out.add(const PageBreakBlock());
        default:
          break;
      }
    }
  }

  SheetData _readSheet(XmlElement table) {
    final rows = <List<String>>[];
    var truncated = false;
    for (final row in _descendants(table, 'table-row')) {
      final repeatRows = math.min(
        int.tryParse(_attr(row, 'number-rows-repeated') ?? '') ?? 1,
        64,
      );
      final cells = <String>[];
      for (final cell in row.childElements) {
        final local = cell.name.local;
        if (local != 'table-cell' && local != 'covered-table-cell') continue;
        final repeat = math.min(
          int.tryParse(_attr(cell, 'number-columns-repeated') ?? '') ?? 1,
          OfficeParser.maxSheetCols,
        );
        final text = _kids(cell, 'p').map(_odfText).join('\n');
        for (var i = 0; i < repeat; i++) {
          if (cells.length >= OfficeParser.maxSheetCols) {
            truncated = true;
            break;
          }
          cells.add(text);
        }
      }
      while (cells.isNotEmpty && cells.last.isEmpty) {
        cells.removeLast();
      }
      for (var i = 0; i < repeatRows; i++) {
        rows.add(cells);
      }
      if (rows.length > OfficeParser.maxSheetRows) {
        truncated = true;
        break;
      }
    }
    while (rows.isNotEmpty && rows.last.isEmpty) {
      rows.removeLast();
    }
    final sheet = _sheetFromRows(_attr(table, 'name') ?? 'Sheet', rows);
    return truncated
        ? SheetData(name: sheet.name, rows: sheet.rows, truncated: true)
        : sheet;
  }

  DocSlide _readSlide(XmlElement page) {
    final shapes = <SlideShape>[];
    for (final frame in page.childElements) {
      final local = frame.name.local;
      if (local != 'frame' && local != 'custom-shape' && local != 'rect') {
        continue;
      }
      final x = _length(_attr(frame, 'x')) ?? 0;
      final y = _length(_attr(frame, 'y')) ?? 0;
      final w = _length(_attr(frame, 'width')) ?? 200;
      final h = _length(_attr(frame, 'height')) ?? 40;
      final image = _kid(frame, 'image');
      if (image != null) {
        final href = _attr(image, 'href');
        final bytes = href == null ? null : _bytesOf(archive, href);
        if (bytes != null && _isImageBytes(bytes)) {
          shapes.add(SlideShape(x: x, y: y, width: w, height: h, image: bytes));
          continue;
        }
      }
      final paras = <DocParagraph>[];
      final isTitle = _attr(frame, 'class') == 'title';
      for (final p in _descendants(frame, 'p')) {
        paras.add(
          DocParagraph(
            runs: [DocRun(_odfText(p), size: isTitle ? 32 : 18, bold: isTitle)],
            headingLevel: isTitle ? 1 : 0,
            listMarker: p.parentElement?.name.local == 'list-item' ? '•' : null,
          ),
        );
      }
      if (paras.isEmpty) continue;
      shapes.add(
        SlideShape(x: x, y: y, width: w, height: h, paragraphs: paras),
      );
    }
    return DocSlide(shapes: shapes);
  }

  static String _odfText(XmlElement el) {
    final buf = StringBuffer();
    void walk(XmlNode n) {
      if (n is XmlText) {
        buf.write(n.value);
        return;
      }
      if (n is XmlElement) {
        switch (n.name.local) {
          case 's':
            buf.write(' ' * (int.tryParse(_attr(n, 'c') ?? '') ?? 1));
            return;
          case 'tab':
            buf.write('\t');
            return;
          case 'line-break':
            buf.write('\n');
            return;
          case 'note':
          case 'annotation':
            return;
        }
        for (final c in n.children) {
          walk(c);
        }
      }
    }

    for (final c in el.children) {
      walk(c);
    }
    return buf.toString();
  }

  static double? _length(String? v) {
    if (v == null) return null;
    final m = RegExp(r'^(-?[\d.]+)\s*([a-z]*)$').firstMatch(v.trim());
    if (m == null) return null;
    final n = double.tryParse(m.group(1)!);
    if (n == null) return null;
    return switch (m.group(2)) {
      'cm' => n * 28.3465,
      'mm' => n * 2.83465,
      'in' => n * 72,
      'pt' || '' => n,
      'pc' => n * 12,
      'px' => n * 0.75,
      _ => n,
    };
  }
}
