import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanit/features/enhancement/image_pipeline.dart';

Uint8List _png(img.Image im) => Uint8List.fromList(img.encodePng(im));

void main() {
  test('a dark keyboard with no paper is not detected as a document', () async {
    final im = img.Image(width: 360, height: 480, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(55, 55, 60)); // laptop body
    // Rows of dark keys with lighter gaps.
    for (var r = 0; r < 6; r++) {
      for (var c = 0; c < 7; c++) {
        img.fillRect(
          im,
          x1: 12 + c * 50,
          y1: 20 + r * 50,
          x2: 52 + c * 50,
          y2: 60 + r * 50,
          color: img.ColorRgb8(85, 70, 60),
        );
      }
    }
    // Trackpad.
    img.fillRect(
      im,
      x1: 90,
      y1: 330,
      x2: 270,
      y2: 460,
      color: img.ColorRgb8(70, 70, 74),
    );
    expect(await detectDocumentQuad(_png(im), useIsolate: false), isNull);
  });

  test('a real page on the same desk is still detected', () async {
    final im = img.Image(width: 360, height: 480, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(55, 55, 60));
    img.fillPolygon(
      im,
      vertices: [
        img.Point(70, 80),
        img.Point(300, 70),
        img.Point(310, 410),
        img.Point(60, 420),
      ],
      color: img.ColorRgb8(236, 234, 228),
    );
    final quad = await detectDocumentQuad(_png(im), useIsolate: false);
    expect(quad, isNotNull);
    expect(quad!.topLeft.x, closeTo(70 / 359, 0.05));
    expect(quad.bottomRight.y, closeTo(410 / 479, 0.05));
  });
}
