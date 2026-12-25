import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/enhancement_params.dart';
import 'package:scanit/features/enhancement/quad_line_detector.dart';

/// Renders a synthetic scene: a page (polygon [corners], pixel coords) of
/// brightness [paper] on a background of brightness [bg], with optional
/// text lines, background texture and noise.
Uint8List scene(
  int w,
  int h,
  List<(double, double)> corners, {
  int paper = 235,
  int bg = 90,
  bool text = true,
  bool texture = false,
  int noise = 6,
  int seed = 1,
}) {
  final rnd = math.Random(seed);
  final out = Uint8List(w * h);
  bool inside(double x, double y) {
    var sign = 0;
    for (var i = 0; i < 4; i++) {
      final (ax, ay) = corners[i];
      final (bx, by) = corners[(i + 1) % 4];
      final cr = (bx - ax) * (y - ay) - (by - ay) * (x - ax);
      final s = cr > 0 ? 1 : -1;
      if (sign == 0) {
        sign = s;
      } else if (s != sign) {
        return false;
      }
    }
    return true;
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var v = bg.toDouble();
      if (texture) v += 18 * math.sin(x * 0.21) * math.cos(y * 0.07);
      if (inside(x + 0.5, y + 0.5)) {
        v = paper.toDouble();
        // Text lines inside the page.
        if (text && (y ~/ 6) % 3 == 0 && (x ~/ 3) % 7 != 0) {
          final (tlx, tly) = corners[0];
          final (brx, bry) = corners[2];
          final fx = (x - tlx) / (brx - tlx);
          final fy = (y - tly) / (bry - tly);
          if (fx > 0.15 && fx < 0.85 && fy > 0.15 && fy < 0.85) v = 60;
        }
      }
      v += (rnd.nextDouble() * 2 - 1) * noise;
      out[y * w + x] = v.round().clamp(0, 255);
    }
  }
  return out;
}

void expectNear(QuadPoints q, List<(double, double)> px, int w, int h) {
  final got = q.corners;
  for (var i = 0; i < 4; i++) {
    final (ex, ey) = px[i];
    expect(
      (got[i].x * (w - 1) - ex).abs() + (got[i].y * (h - 1) - ey).abs(),
      lessThan(10),
      reason:
          'corner $i: got (${got[i].x * (w - 1)}, ${got[i].y * (h - 1)}) '
          'expected ($ex, $ey)',
    );
  }
}

void main() {
  const w = 300, h = 400;

  test('finds a tilted page on a dark desk', () {
    const c = [(60.0, 70.0), (250.0, 55.0), (265.0, 330.0), (45.0, 345.0)];
    final q = detectQuadByLines(scene(w, h, c), w, h);
    expect(q, isNotNull);
    expectNear(q!, c, w, h);
  });

  test('finds white paper on a light desk (low contrast)', () {
    const c = [(50.0, 60.0), (245.0, 70.0), (240.0, 340.0), (55.0, 330.0)];
    final q = detectQuadByLines(
      scene(w, h, c, paper: 238, bg: 196, texture: true),
      w,
      h,
    );
    expect(q, isNotNull);
    expectNear(q!, c, w, h);
  });

  test('finds a page that fills most of the frame', () {
    const c = [(12.0, 15.0), (288.0, 10.0), (292.0, 388.0), (8.0, 392.0)];
    final q = detectQuadByLines(scene(w, h, c, bg: 70), w, h);
    expect(q, isNotNull);
    expectNear(q!, c, w, h);
  });

  test('uses the frame edge when the page runs out of view', () {
    // Bottom of the page is cut off by the frame.
    const c = [(50.0, 80.0), (250.0, 70.0), (262.0, 430.0), (40.0, 440.0)];
    final q = detectQuadByLines(scene(w, h, c, bg: 80), w, h);
    expect(q, isNotNull);
    final pts = q!.corners;
    expect(pts[0].y * (h - 1), closeTo(80, 10));
    expect(pts[1].y * (h - 1), closeTo(70, 10));
    expect(pts[2].y, greaterThan(0.97));
    expect(pts[3].y, greaterThan(0.97));
  });

  test('returns null for a flat or noisy scene with no page', () {
    final flat = Uint8List(w * h)..fillRange(0, w * h, 128);
    expect(detectQuadByLines(flat, w, h), isNull);
    final rnd = math.Random(3);
    final noise = Uint8List.fromList(
      List.generate(w * h, (_) => 100 + rnd.nextInt(40)),
    );
    expect(detectQuadByLines(noise, w, h), isNull);
  });

  test('is fast enough for live preview', () {
    const c = [(60.0, 70.0), (250.0, 55.0), (265.0, 330.0), (45.0, 345.0)];
    final frame = scene(w, h, c, texture: true);
    final sw = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      detectQuadByLines(frame, w, h);
    }
    // Generous bound for slow CI machines (~40 ms each on a phone).
    expect(sw.elapsedMilliseconds / 5, lessThan(400));
  });
}
