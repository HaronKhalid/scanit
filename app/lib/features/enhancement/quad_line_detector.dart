import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/models/enhancement_params.dart';

/// Line-based document detector (pure Dart, isolate-safe).
///
/// Finds straight paper edges with a gradient-direction-constrained Hough
/// transform, combines two near-horizontal and two near-vertical lines into
/// candidate quadrilaterals and scores each by how much real edge evidence
/// lies along its sides plus inside/outside contrast. Unlike contour tracing
/// it tolerates broken or faint edges, low-contrast backgrounds (white paper
/// on a light desk) and pages that touch or leave the frame (frame borders
/// are offered as fallback sides).
///
/// [luma] is a [w]×[h] grayscale plane, ideally ~240–400 px on its long side.
QuadPoints? detectQuadByLines(Uint8List luma, int w, int h) {
  if (w < 24 || h < 24 || luma.length < w * h) return null;
  final ctx = _Ctx(luma, w, h);
  if (!ctx.prepare()) return null;
  return ctx.search();
}

class _Line {
  _Line(this.theta, this.rho, this.votes, {this.border = false});

  /// Normal angle in radians and signed distance from the origin.
  final double theta;
  final double rho;
  final double votes;
  final bool border;

  double get c => math.cos(theta);
  double get s => math.sin(theta);
}

class _P {
  const _P(this.x, this.y);
  final double x;
  final double y;
}

class _Ctx {
  _Ctx(this.src, this.w, this.h);

  final Uint8List src;
  final int w;
  final int h;

  late Uint8List blur;
  late Int16List gx;
  late Int16List gy;
  late Uint16List mag;
  double edgeThresh = 0;

  /// Magnitude of a clearly strong edge (98th percentile).
  double strongRef = 1;
  final List<int> edgeIdx = [];

  bool prepare() {
    blur = _boxBlur(_boxBlur(src, w, h, 1), w, h, 1);
    final n = w * h;
    gx = Int16List(n);
    gy = Int16List(n);
    mag = Uint16List(n);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final a = blur[i - w - 1], b = blur[i - w], c = blur[i - w + 1];
        final d = blur[i - 1], f = blur[i + 1];
        final g = blur[i + w - 1], hh = blur[i + w], k = blur[i + w + 1];
        final sx = (c + 2 * f + k) - (a + 2 * d + g);
        final sy = (g + 2 * hh + k) - (a + 2 * b + c);
        gx[i] = sx;
        gy[i] = sy;
        mag[i] = math.sqrt((sx * sx + sy * sy).toDouble()).round();
      }
    }
    // Adaptive threshold: strong-gradient percentile, with an absolute floor
    // so flat scenes produce nothing.
    final hist = Int32List(1025);
    for (var i = 0; i < n; i++) {
      hist[math.min(1024, mag[i])]++;
    }
    int percentile(double q) {
      var acc = 0;
      for (var v = 0; v <= 1024; v++) {
        acc += hist[v];
        if (acc >= n * q) return v;
      }
      return 1024;
    }

    // A fixed, contrast-based band: any clear border (even white paper on a
    // light desk) qualifies, independent of how much strong text the page
    // has. Noise floor raises it on grainy frames.
    edgeThresh = (percentile(0.75) * 0.9).clamp(20.0, 45.0);
    if (percentile(0.99) < 24) return false;
    // Edges this strong count fully; text is not allowed to outweigh borders.
    strongRef = edgeThresh * 2.5;

    // Thin edges with 4-direction non-maximum suppression.
    for (var y = 2; y < h - 2; y++) {
      for (var x = 2; x < w - 2; x++) {
        final i = y * w + x;
        final m = mag[i];
        if (m < edgeThresh) continue;
        final ax = gx[i].abs();
        final ay = gy[i].abs();
        int n1, n2;
        if (ax > ay * 2.414) {
          n1 = i - 1;
          n2 = i + 1;
        } else if (ay > ax * 2.414) {
          n1 = i - w;
          n2 = i + w;
        } else if ((gx[i] > 0) == (gy[i] > 0)) {
          n1 = i - w - 1;
          n2 = i + w + 1;
        } else {
          n1 = i - w + 1;
          n2 = i + w - 1;
        }
        if (m >= mag[n1] && m >= mag[n2]) edgeIdx.add(i);
      }
    }
    return edgeIdx.length >= 40;
  }

  QuadPoints? search() {
    final lines = _hough();
    final horiz = <_Line>[];
    final vert = <_Line>[];
    for (final l in lines) {
      final deg = l.theta * 180 / math.pi;
      // theta is the normal angle: ~90° means a horizontal line.
      if (deg > 45 && deg < 135) {
        horiz.add(l);
      } else {
        vert.add(_normalizeVertical(l));
      }
    }
    horiz.sort((a, b) => b.votes.compareTo(a.votes));
    vert.sort((a, b) => b.votes.compareTo(a.votes));
    final hs = horiz.take(14).toList()
      ..add(_Line(math.pi / 2, 1, 0, border: true))
      ..add(_Line(math.pi / 2, h - 2.0, 0, border: true));
    final vs = vert.take(14).toList()
      ..add(_Line(0, 1, 0, border: true))
      ..add(_Line(0, w - 2.0, 0, border: true));

    QuadPoints? best;
    var bestScore = 0.0;
    final cx = w / 2.0;
    final cy = h / 2.0;
    double yAt(_Line l, double x) => (l.rho - x * l.c) / l.s;
    double xAt(_Line l, double y) => (l.rho - y * l.s) / l.c;

    for (var i = 0; i < hs.length; i++) {
      for (var j = i + 1; j < hs.length; j++) {
        var top = hs[i];
        var bottom = hs[j];
        if (top.border && bottom.border) continue;
        if (yAt(top, cx) > yAt(bottom, cx)) {
          final t = top;
          top = bottom;
          bottom = t;
        }
        if (yAt(bottom, cx) - yAt(top, cx) < h * 0.2) continue;
        for (var a = 0; a < vs.length; a++) {
          for (var b = a + 1; b < vs.length; b++) {
            var left = vs[a];
            var right = vs[b];
            final borders =
                (top.border ? 1 : 0) +
                (bottom.border ? 1 : 0) +
                (left.border ? 1 : 0) +
                (right.border ? 1 : 0);
            if (borders > 2) continue;
            if (xAt(left, cy) > xAt(right, cy)) {
              final t = left;
              left = right;
              right = t;
            }
            if (xAt(right, cy) - xAt(left, cy) < w * 0.2) continue;
            final tl = _intersect(top, left);
            final tr = _intersect(top, right);
            final br = _intersect(bottom, right);
            final bl = _intersect(bottom, left);
            if (tl == null || tr == null || br == null || bl == null) {
              continue;
            }
            final score = _score([tl, tr, br, bl], [top, right, bottom, left]);
            if (score > bestScore) {
              bestScore = score;
              best = _toQuad([tl, tr, br, bl]);
            }
          }
        }
      }
    }
    return bestScore >= 0.16 ? best : null;
  }

  /// Hough transform voting only near each edge pixel's gradient direction.
  List<_Line> _hough() {
    const thetaBins = 180;
    final diag = math.sqrt((w * w + h * h).toDouble()).ceil();
    final rhoBins = 2 * diag + 1;
    final acc = Float32List(thetaBins * rhoBins);
    final cosT = Float64List(thetaBins);
    final sinT = Float64List(thetaBins);
    for (var t = 0; t < thetaBins; t++) {
      cosT[t] = math.cos(t * math.pi / thetaBins);
      sinT[t] = math.sin(t * math.pi / thetaBins);
    }
    for (final i in edgeIdx) {
      final x = i % w;
      final y = i ~/ w;
      var phi = math.atan2(gy[i].toDouble(), gx[i].toDouble());
      if (phi < 0) phi += math.pi;
      final center = (phi * thetaBins / math.pi).round();
      // Strong edges (paper borders) dominate weak texture.
      final weight = math.min(1.0, mag[i] / strongRef);
      for (var d = -5; d <= 5; d++) {
        var t = center + d;
        if (t < 0) {
          t += thetaBins;
        } else if (t >= thetaBins) {
          t -= thetaBins;
        }
        final rho = x * cosT[t] + y * sinT[t];
        final r = rho.round() + diag;
        if (r < 0 || r >= rhoBins) continue;
        acc[t * rhoBins + r] += weight;
      }
    }
    // Peak picking with non-maximum suppression in a (±4°, ±6px) window.
    final minVotes = math.min(w, h) * 0.12;
    final peaks = <_Line>[];
    for (var t = 0; t < thetaBins; t++) {
      for (var r = 1; r < rhoBins - 1; r++) {
        final v = acc[t * rhoBins + r];
        if (v < minVotes) continue;
        var isMax = true;
        for (var dt = -4; dt <= 4 && isMax; dt++) {
          var tt = t + dt;
          var rr0 = r;
          if (tt < 0) {
            tt += thetaBins;
            rr0 = rhoBins - 1 - r;
          } else if (tt >= thetaBins) {
            tt -= thetaBins;
            rr0 = rhoBins - 1 - r;
          }
          for (var dr = -6; dr <= 6; dr++) {
            final rr = rr0 + dr;
            if (rr < 0 || rr >= rhoBins || (dt == 0 && dr == 0)) continue;
            final o = acc[tt * rhoBins + rr];
            if (o > v || (o == v && (dt < 0 || (dt == 0 && dr < 0)))) {
              isMax = false;
              break;
            }
          }
        }
        if (isMax) {
          peaks.add(_Line(t * math.pi / thetaBins, (r - diag).toDouble(), v));
        }
      }
    }
    peaks.sort((a, b) => b.votes.compareTo(a.votes));
    return peaks.take(60).toList();
  }

  /// Maps near-vertical lines with theta in (135°, 180°) to theta-π so that
  /// cos(theta) > 0 and x-at-y comparisons are consistent.
  _Line _normalizeVertical(_Line l) {
    if (l.theta > math.pi / 2) {
      return _Line(l.theta - math.pi, -l.rho, l.votes, border: l.border);
    }
    return l;
  }

  _P? _intersect(_Line a, _Line b) {
    final det = a.c * b.s - a.s * b.c;
    if (det.abs() < 1e-6) return null;
    final x = (a.rho * b.s - b.rho * a.s) / det;
    final y = (a.c * b.rho - b.c * a.rho) / det;
    // Allow corners slightly outside the frame (page partly out of view).
    if (x < -w * 0.06 || x > w * 1.06 || y < -h * 0.06 || y > h * 1.06) {
      return null;
    }
    return _P(x, y);
  }

  double _score(List<_P> q, List<_Line> sides) {
    // Geometry: convex, sensible angles and area.
    var cross0 = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = q[i], b = q[(i + 1) % 4], c = q[(i + 2) % 4];
      final cr = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
      if (i == 0) {
        cross0 = cr;
      } else if (cr * cross0 <= 0) {
        return 0;
      }
      final v1x = a.x - b.x, v1y = a.y - b.y;
      final v2x = c.x - b.x, v2y = c.y - b.y;
      final cosA =
          (v1x * v2x + v1y * v2y) /
          (math.sqrt(v1x * v1x + v1y * v1y) * math.sqrt(v2x * v2x + v2y * v2y) +
              1e-9);
      if (cosA.abs() > 0.62) return 0; // angle outside ~52°–128°
    }
    var area = 0.0;
    for (var i = 0; i < 4; i++) {
      area += q[i].x * q[(i + 1) % 4].y - q[(i + 1) % 4].x * q[i].y;
    }
    final areaRatio = area.abs() / 2 / (w * h);
    if (areaRatio < 0.12 || areaRatio > 1.02) return 0;
    double len(_P a, _P b) =>
        math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
    final l0 = len(q[0], q[1]), l2 = len(q[2], q[3]);
    final l1 = len(q[1], q[2]), l3 = len(q[3], q[0]);
    if (math.max(l0, l2) / math.max(1, math.min(l0, l2)) > 2.2) return 0;
    if (math.max(l1, l3) / math.max(1, math.min(l1, l3)) > 2.2) return 0;

    // Evidence along each real side.
    var supportSum = 0.0;
    var realSides = 0;
    var contrastSum = 0.0;
    var borderSides = 0;
    var positive = 0;
    var negative = 0;
    for (var s = 0; s < 4; s++) {
      final a = q[s], b = q[(s + 1) % 4];
      if (sides[s].border) {
        borderSides++;
        continue;
      }
      final (support, contrast) = _sideEvidence(a, b, q);
      if (support < 0.28) return 0;
      // Every real side must separate the page from its surroundings with a
      // consistent polarity (rejects text lines and desk texture).
      if (contrast >= 0.12) {
        positive++;
      } else if (contrast <= -0.12) {
        negative++;
      } else {
        return 0;
      }
      supportSum += support;
      contrastSum += contrast;
      realSides++;
    }
    if (realSides < 2 || (positive > 0 && negative > 0)) return 0;
    final support = supportSum / realSides;
    if (support < 0.4) return 0;
    final contrast = (contrastSum / realSides).clamp(-1.0, 1.0);
    // Paper is usually brighter than its surroundings; accept darker pages
    // with a penalty.
    final contrastFactor = contrast >= 0
        ? 0.6 + 0.4 * contrast
        : 0.45 + 0.2 * contrast.abs();
    final borderFactor = math.pow(0.82, borderSides).toDouble();
    return support * contrastFactor * borderFactor * math.sqrt(areaRatio);
  }

  /// Fraction of samples along a→b with an aligned edge nearby, and the
  /// normalised inside-minus-outside brightness.
  (double, double) _sideEvidence(_P a, _P b, List<_P> q) {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length < 8) return (0, 0);
    final nx = -dy / length;
    final ny = dx / length;
    // Orient the normal towards the quad centre ("inside").
    final mx = (q[0].x + q[1].x + q[2].x + q[3].x) / 4;
    final my = (q[0].y + q[1].y + q[2].y + q[3].y) / 4;
    final midX = (a.x + b.x) / 2, midY = (a.y + b.y) / 2;
    final inward = ((mx - midX) * nx + (my - midY) * ny) >= 0 ? 1.0 : -1.0;

    const samples = 32;
    var hits = 0.0;
    var valid = 0;
    var contrastNear = 0.0;
    var contrastFar = 0.0;
    var contrastN = 0;
    for (var k = 0; k < samples; k++) {
      final t = 0.06 + 0.88 * k / (samples - 1);
      final px = a.x + dx * t;
      final py = a.y + dy * t;
      if (px < 2 || py < 2 || px > w - 3 || py > h - 3) continue;
      valid++;
      var bestHit = 0.0;
      for (var o = -3; o <= 3; o++) {
        final sx = (px + nx * o).round();
        final sy = (py + ny * o).round();
        if (sx < 1 || sy < 1 || sx >= w - 1 || sy >= h - 1) continue;
        final i = sy * w + sx;
        final m = mag[i];
        if (m < edgeThresh * 0.55) continue;
        // Gradient must be roughly perpendicular to the side.
        final align = (gx[i] * nx + gy[i] * ny).abs() / (m + 1e-6);
        if (align <= 0.8) continue;
        final strength = math.min(1.0, m / strongRef);
        if (strength > bestHit) bestHit = strength;
      }
      hits += bestHit;
      int at(double dist) {
        final sx = (px + nx * inward * dist).round().clamp(0, w - 1);
        final sy = (py + ny * inward * dist).round().clamp(0, h - 1);
        return blur[sy * w + sx];
      }

      final inside = at(5);
      contrastNear += inside - at(-5);
      // A real border keeps the surroundings different further out; a line
      // of text has paper again just beyond it.
      contrastFar += inside - at(-12);
      contrastN++;
    }
    if (valid < samples * 0.4) return (0, 0);
    if (contrastN == 0) return (hits / valid, 0.0);
    final near = contrastNear / contrastN / 40;
    final far = contrastFar / contrastN / 40;
    final contrast = (near * far <= 0)
        ? 0.0
        : (near.abs() < far.abs() ? near : far);
    return (hits / valid, contrast);
  }

  QuadPoints _toQuad(List<_P> q) {
    NormPoint n(_P p) => NormPoint(
      (p.x / (w - 1)).clamp(0.0, 1.0),
      (p.y / (h - 1)).clamp(0.0, 1.0),
    );
    return QuadPoints(
      topLeft: n(q[0]),
      topRight: n(q[1]),
      bottomRight: n(q[2]),
      bottomLeft: n(q[3]),
    );
  }
}

Uint8List _boxBlur(Uint8List src, int w, int h, int r) {
  final tmp = Uint8List(w * h);
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var s = 0, c = 0;
      for (var k = -r; k <= r; k++) {
        final xx = x + k;
        if (xx < 0 || xx >= w) continue;
        s += src[y * w + xx];
        c++;
      }
      tmp[y * w + x] = s ~/ c;
    }
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var s = 0, c = 0;
      for (var k = -r; k <= r; k++) {
        final yy = y + k;
        if (yy < 0 || yy >= h) continue;
        s += tmp[yy * w + x];
        c++;
      }
      out[y * w + x] = s ~/ c;
    }
  }
  return out;
}
