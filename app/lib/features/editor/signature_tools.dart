import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Turns a photo of a signature on paper into a tight, transparent PNG in
/// [inkArgb]. Paper becomes transparent (Otsu threshold with a soft edge)
/// and the result is cropped to the ink. Returns null when no ink is found.
/// Pure Dart and isolate-safe.
Uint8List? signatureFromPhoto(Uint8List bytes, int inkArgb) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var src = img.bakeOrientation(decoded);
  if (src.width > 1400) src = img.copyResize(src, width: 1400);
  final w = src.width;
  final h = src.height;
  final lum = Uint8List(w * h);
  final hist = List<int>.filled(256, 0);
  var i = 0;
  for (final p in src) {
    final l = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(0, 255);
    lum[i++] = l;
    hist[l]++;
  }
  // Otsu threshold.
  final total = w * h;
  var sum = 0.0;
  for (var t = 0; t < 256; t++) {
    sum += t * hist[t];
  }
  var sumB = 0.0;
  var wB = 0;
  var best = 0.0;
  var threshold = 128;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB;
    final mF = (sum - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > best) {
      best = between;
      threshold = t;
    }
  }
  threshold = threshold.clamp(40, 200);
  final soft = math.max(12, threshold ~/ 3);

  final r = (inkArgb >> 16) & 0xFF;
  final g = (inkArgb >> 8) & 0xFF;
  final b = inkArgb & 0xFF;
  final out = img.Image(width: w, height: h, numChannels: 4);
  var minX = w, minY = h, maxX = -1, maxY = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final l = lum[y * w + x];
      final a = ((threshold - l + soft) * 255 / (2 * soft)).round().clamp(
        0,
        255,
      );
      out.setPixelRgba(x, y, r, g, b, a);
      if (a > 60) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (maxX < 0) return null;
  // Ink covering most of the photo means it was not a signature on paper.
  if ((maxX - minX) * (maxY - minY) > total * 0.95 &&
      hist.sublist(0, threshold).fold<int>(0, (a, c) => a + c) > total * 0.6) {
    return null;
  }
  const pad = 12;
  final x0 = math.max(0, minX - pad);
  final y0 = math.max(0, minY - pad);
  final x1 = math.min(w - 1, maxX + pad);
  final y1 = math.min(h - 1, maxY + pad);
  final cropped = img.copyCrop(
    out,
    x: x0,
    y: y0,
    width: x1 - x0 + 1,
    height: y1 - y0 + 1,
  );
  return Uint8List.fromList(img.encodePng(cropped));
}

/// Background-isolate wrapper (top-level so the closure captures only its
/// arguments).
Future<Uint8List?> signatureFromPhotoFile(String path, int inkArgb) =>
    Isolate.run(
      () => signatureFromPhoto(File(path).readAsBytesSync(), inkArgb),
    );
