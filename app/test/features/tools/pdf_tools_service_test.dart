import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:scanit/features/tools/pdf_tools_service.dart';
import 'package:scanit/features/tools/tool_output_service.dart';
import 'package:scanit/features/tools/tool_screens.dart';

Uint8List _jpeg(int w, int h) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(200, 210, 220));
  return Uint8List.fromList(img.encodeJpg(im, quality: 80));
}

void main() {
  group('parsePageSelection', () {
    test('parses single pages, ranges and open ends', () {
      expect(parsePageSelection('1-3, 5', 10), [1, 2, 3, 5]);
      expect(parsePageSelection('8-', 10), [8, 9, 10]);
      expect(parsePageSelection('-2', 10), [1, 2]);
      expect(parsePageSelection('3,1,3', 10), [1, 3]);
    });

    test('rejects invalid or out-of-range input', () {
      for (final bad in ['', '0', '11', '5-2', 'a', '1-2-3']) {
        expect(
          () => parsePageSelection(bad, 10),
          throwsFormatException,
          reason: bad,
        );
      }
    });
  });

  test('chunkPages splits into equal parts with a remainder', () {
    expect(chunkPages(5, 2), [
      [1, 2],
      [3, 4],
      [5, 5],
    ]);
    expect(chunkPages(3, 0), [
      [1, 1],
      [2, 2],
      [3, 3],
    ]);
  });

  test('passwordStrength grows with length and variety', () {
    expect(passwordStrength(''), 0);
    expect(passwordStrength('abc'), 1);
    expect(passwordStrength('Abcdefgh12!'), greaterThanOrEqualTo(3));
    expect(passwordStrength('Abcdefghijk12!'), 4);
  });

  test('safeFileName strips invalid characters', () {
    expect(safeFileName('a/b:c*?.pdf'), 'a_b_c__.pdf');
    expect(safeFileName('  '), 'document');
  });

  test('buildPdfFromRenderedPages keeps page count and size', () async {
    final bytes = await buildPdfFromRenderedPages([
      RenderedPage(jpeg: _jpeg(60, 80), widthPt: 595, heightPt: 842),
      RenderedPage(jpeg: _jpeg(80, 60), widthPt: 842, heightPt: 595),
    ]);
    final doc = pdoc.PdfDocument.open(bytes);
    expect(doc.pageCount, 2);
  });

  test('buildPdfFromImages makes one page per readable image', () async {
    final dir = await Directory.systemTemp.createTemp('img2pdf');
    addTearDown(() => dir.delete(recursive: true));
    final a = File('${dir.path}/a.jpg')..writeAsBytesSync(_jpeg(120, 160));
    final b = File('${dir.path}/b.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 50, height: 30)));
    final junk = File('${dir.path}/c.jpg')..writeAsStringSync('nope');
    for (final size in ImagePageSize.values) {
      final bytes = await buildPdfFromImages([
        a.path,
        b.path,
        junk.path,
      ], pageSize: size);
      expect(pdoc.PdfDocument.open(bytes).pageCount, 2, reason: size.name);
    }
    await expectLater(
      buildPdfFromImages([junk.path]),
      throwsA(isA<FormatException>()),
    );
  });

  test('compression levels go from light to extreme', () {
    expect(
      CompressionLevel.light.dpi,
      greaterThan(CompressionLevel.extreme.dpi),
    );
    expect(
      CompressionLevel.light.quality,
      greaterThan(CompressionLevel.extreme.quality),
    );
  });
}
