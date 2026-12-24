import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanit/features/editor/signature_tools.dart';

void main() {
  test('photo of a signature becomes a cropped transparent PNG in ink', () {
    final photo = img.Image(width: 400, height: 300, numChannels: 3);
    img.fill(photo, color: img.ColorRgb8(235, 232, 225));
    img.drawLine(
      photo,
      x1: 100,
      y1: 150,
      x2: 300,
      y2: 120,
      color: img.ColorRgb8(20, 20, 30),
      thickness: 6,
    );
    final png = signatureFromPhoto(
      Uint8List.fromList(img.encodeJpg(photo, quality: 95)),
      0xFF2350E6,
    );
    expect(png, isNotNull);
    final out = img.decodePng(png!)!;
    expect(out.numChannels, 4);
    // Cropped close to the stroke (200x30 + padding), not the whole photo.
    expect(out.width, lessThan(260));
    expect(out.height, lessThan(90));
    // Corners are transparent paper; the stroke is cobalt ink.
    expect(out.getPixel(0, 0).a, lessThan(30));
    final mid = out.getPixel(out.width ~/ 2, out.height ~/ 2);
    expect(mid.a, greaterThan(200));
    expect(mid.b, greaterThan(mid.r));
  });

  test('blank paper yields no signature', () {
    final blank = img.Image(width: 200, height: 120, numChannels: 3);
    img.fill(blank, color: img.ColorRgb8(240, 240, 240));
    expect(
      signatureFromPhoto(Uint8List.fromList(img.encodePng(blank)), 0xFF000000),
      isNull,
    );
  });
}
