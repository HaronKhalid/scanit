import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:vector_math/vector_math_64.dart';

import '../../core/models/enhancement_params.dart';
import 'quad_line_detector.dart';

/// Input pixel buffer format for [detectDocumentQuad].
enum ImageBufferFormat { encoded, rgba8888, lumaY8 }

/// Request payload sent to the background worker isolate for page processing.
class ProcessPageRequest {
  const ProcessPageRequest({
    required this.sourcePath,
    required this.outputPath,
    required this.thumbPath,
    required this.params,
    this.maxOutputDim = 2480,
    this.jpegQuality = 92,
  });

  final String sourcePath;
  final String outputPath;
  final String thumbPath;
  final EnhancementParams params;
  final int maxOutputDim;
  final int jpegQuality;
}

/// Result returned by [processPageInIsolate].
class ProcessedImageResult {
  const ProcessedImageResult({
    required this.width,
    required this.height,
    required this.byteSize,
    this.tonePivot = 128,
  });

  final int width;
  final int height;
  final int byteSize;

  /// Paper level that the contrast adjustment pivots around.
  final double tonePivot;
}

/// Detects a document quadrilateral inside a background [Isolate].
///
/// Supports compressed [ImageBufferFormat.encoded] bytes, raw
/// [ImageBufferFormat.rgba8888] buffers, and Android CameraX
/// [ImageBufferFormat.lumaY8] Y-plane buffers with optional [rowStride].
/// Returns `null` if no valid quadrilateral covering 8%–94% of the frame
/// with interior angles in `[35°, 145°]` and verified 4-edge contrast is detected.
Future<QuadPoints?> detectDocumentQuad(
  Uint8List bytes, {
  int? width,
  int? height,
  int? rowStride,
  ImageBufferFormat format = ImageBufferFormat.encoded,
  bool useIsolate = true,
}) {
  if (!useIsolate) {
    return Future<QuadPoints?>.value(
      _detectDocumentQuadSync(
        bytes,
        width: width,
        height: height,
        rowStride: rowStride,
        format: format,
      ),
    );
  }
  return Isolate.run(
    () => _detectDocumentQuadSync(
      bytes,
      width: width,
      height: height,
      rowStride: rowStride,
      format: format,
    ),
  );
}

/// Runs the full non-destructive enhancement pipeline inside a background [Isolate]
/// and atomically writes the processed JPEG and 300px thumbnail to disk.
Future<ProcessedImageResult> processPageInIsolate(
  ProcessPageRequest request, {
  bool useIsolate = true,
}) {
  if (!useIsolate) {
    return Future<ProcessedImageResult>.value(_processPageSync(request));
  }
  return Isolate.run(() => _processPageSync(request));
}

// ============================================================================
// Edge / Quadrilateral Detection Pipeline
// ============================================================================

const int _detectMaxDim = 360;
const double _minQuadAreaRatio = 0.08;
const double _maxQuadAreaRatio = 0.94;
const double _minAngleDeg = 35.0;
const double _maxAngleDeg = 145.0;

class _LumaPlane {
  const _LumaPlane(this.data, this.width, this.height);

  final Uint8List data;
  final int width;
  final int height;
}

class _QuadCandidate {
  const _QuadCandidate(this.quad, this.score);

  final QuadPoints quad;
  final double score;
}

QuadPoints? _detectDocumentQuadSync(
  Uint8List bytes, {
  int? width,
  int? height,
  int? rowStride,
  required ImageBufferFormat format,
}) {
  if (bytes.isEmpty) return null;

  final plane = _extractDownscaledLuma(
    bytes,
    width: width,
    height: height,
    rowStride: rowStride,
    format: format,
    maxDim: _detectMaxDim,
  );
  if (plane == null || plane.width < 16 || plane.height < 16) {
    return null;
  }

  final w = plane.width;
  final h = plane.height;

  // 0. Primary: line-based detector (robust to broken/faint edges, light
  // backgrounds and pages touching the frame).
  final byLines = detectQuadByLines(plane.data, w, h);
  if (byLines != null && _looksLikePaper(plane, byLines)) return byLines;

  // 1. Gaussian blur (5x5 separable) to suppress sensor noise & fine text.
  final blurred = _gaussianBlur5x5(plane.data, w, h);

  // 2. Sobel gradient magnitude.
  final grad = _sobelMagnitude(blurred, w, h);

  // 3. Robust percentile-based gradient thresholding + multi-scale edge linking.
  final edgeMask = _thresholdEdges(grad, w, h);
  final tightEdges = _dilate3x3(edgeMask, w, h);
  final linkedEdges = _erode3x3(_dilate5x5(edgeMask, w, h), w, h);

  // 4. Connected components -> convex hull -> 4-vertex quad fit + 4-edge verification.
  final bestTight = _findBestQuadFromMask(
    tightEdges,
    w,
    h,
    grad: grad,
    blurred: blurred,
    strictForeground: false,
  );
  final bestLinked = _findBestQuadFromMask(
    linkedEdges,
    w,
    h,
    grad: grad,
    blurred: blurred,
    strictForeground: false,
  );

  final edgeCandidates = [?bestTight, ?bestLinked]
    ..sort((a, b) => b.score.compareTo(a.score));
  for (final c in edgeCandidates) {
    if (_looksLikePaper(plane, c.quad)) return c.quad;
  }

  // 5. Fallback: Otsu bright foreground segmentation with 5x5 closing and
  // strict 4-edge gradient + interior-vs-exterior contrast verification.
  final fgMask = _erode5x5(
    _dilate5x5(_otsuForegroundMask(blurred, w, h), w, h),
    w,
    h,
  );
  final fg = _findBestQuadFromMask(
    fgMask,
    w,
    h,
    grad: grad,
    blurred: blurred,
    strictForeground: true,
  )?.quad;
  return fg != null && _looksLikePaper(plane, fg) ? fg : null;
}

/// Rejects outlines around things that are not a page (keyboard keys, dark
/// objects, screens): the inside must be clearly brighter than the rest of
/// the frame, reasonably bright in absolute terms, and mostly even (paper
/// with some ink), not busy texture.
bool _looksLikePaper(_LumaPlane plane, QuadPoints quad) {
  final w = plane.width;
  final h = plane.height;
  final data = plane.data;
  final c = quad.corners;
  final inside = <int>[];
  for (var vi = 0; vi < 9; vi++) {
    final v = 0.12 + 0.76 * vi / 8;
    final lx = c[0].x + (c[3].x - c[0].x) * v;
    final ly = c[0].y + (c[3].y - c[0].y) * v;
    final rx = c[1].x + (c[2].x - c[1].x) * v;
    final ry = c[1].y + (c[2].y - c[1].y) * v;
    for (var ui = 0; ui < 9; ui++) {
      final u = 0.12 + 0.76 * ui / 8;
      final x = ((lx + (rx - lx) * u) * (w - 1)).round().clamp(0, w - 1);
      final y = ((ly + (ry - ly) * u) * (h - 1)).round().clamp(0, h - 1);
      inside.add(data[y * w + x]);
    }
  }
  inside.sort();
  // Pixels outside the outline (the surroundings).
  bool isInside(double x, double y) {
    var sign = 0;
    for (var i = 0; i < 4; i++) {
      final a = c[i], b = c[(i + 1) % 4];
      final cr = (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
      final sgn = cr >= 0 ? 1 : -1;
      if (sign == 0) {
        sign = sgn;
      } else if (sgn != sign) {
        return false;
      }
    }
    return true;
  }

  final outside = <int>[];
  for (var gy = 0; gy < 24; gy++) {
    for (var gx = 0; gx < 24; gx++) {
      final nx = (gx + 0.5) / 24, ny = (gy + 0.5) / 24;
      if (isInside(nx, ny)) continue;
      outside.add(data[(ny * (h - 1)).round() * w + (nx * (w - 1)).round()]);
    }
  }
  final paper = inside[(inside.length * 0.6).floor()];
  if (outside.length >= 30) {
    outside.sort();
    final surround = outside[outside.length ~/ 2];
    final brightPage = paper >= 105 && paper - surround >= 25;
    // A dark page on a bright surface (e.g. a dark card on a white desk).
    final darkPage = surround >= 150 && surround - paper >= 35;
    if (!brightPage && !darkPage) return false;
  } else if (paper < 105) {
    // The page fills the frame: it should still look like paper.
    return false;
  }
  // Most of the inside should sit near the paper level.
  final near = inside.where((v) => (v - paper).abs() <= 40).length;
  return near >= inside.length * 0.55;
}

_LumaPlane? _extractDownscaledLuma(
  Uint8List bytes, {
  int? width,
  int? height,
  int? rowStride,
  required ImageBufferFormat format,
  required int maxDim,
}) {
  switch (format) {
    case ImageBufferFormat.encoded:
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      final oriented = img.bakeOrientation(decoded);
      final srcW = oriented.width;
      final srcH = oriented.height;
      if (srcW <= 0 || srcH <= 0) return null;

      final scale = math.min(1.0, maxDim / math.max(srcW, srcH));
      final dstW = math.max(1, (srcW * scale).round());
      final dstH = math.max(1, (srcH * scale).round());
      final resized = (dstW == srcW && dstH == srcH)
          ? oriented
          : img.copyResize(
              oriented,
              width: dstW,
              height: dstH,
              interpolation: img.Interpolation.linear,
            );

      final out = Uint8List(dstW * dstH);
      for (var y = 0; y < dstH; y++) {
        for (var x = 0; x < dstW; x++) {
          final p = resized.getPixel(x, y);
          final lum = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round();
          out[y * dstW + x] = lum.clamp(0, 255);
        }
      }
      return _LumaPlane(out, dstW, dstH);

    case ImageBufferFormat.rgba8888:
      if (width == null || height == null || width <= 0 || height <= 0) {
        return null;
      }
      final stride = (rowStride == null || rowStride <= 0)
          ? (width * 4)
          : rowStride;
      if (stride < width * 4 ||
          bytes.length < (height - 1) * stride + width * 4) {
        return null;
      }
      final scale = math.min(1.0, maxDim / math.max(width, height));
      final dstW = math.max(1, (width * scale).round());
      final dstH = math.max(1, (height * scale).round());
      final out = Uint8List(dstW * dstH);
      for (var y = 0; y < dstH; y++) {
        final sy = (y * height) ~/ dstH;
        final rowOffset = sy * stride;
        for (var x = 0; x < dstW; x++) {
          final sx = (x * width) ~/ dstW;
          final idx = rowOffset + sx * 4;
          final r = bytes[idx];
          final g = bytes[idx + 1];
          final b = bytes[idx + 2];
          out[y * dstW + x] = (0.299 * r + 0.587 * g + 0.114 * b).round().clamp(
            0,
            255,
          );
        }
      }
      return _LumaPlane(out, dstW, dstH);

    case ImageBufferFormat.lumaY8:
      if (width == null || height == null || width <= 0 || height <= 0) {
        return null;
      }
      final stride = (rowStride == null || rowStride <= 0) ? width : rowStride;
      if (stride < width || bytes.length < (height - 1) * stride + width) {
        return null;
      }
      final scale = math.min(1.0, maxDim / math.max(width, height));
      final dstW = math.max(1, (width * scale).round());
      final dstH = math.max(1, (height * scale).round());
      final out = Uint8List(dstW * dstH);
      for (var y = 0; y < dstH; y++) {
        final sy = (y * height) ~/ dstH;
        final rowOffset = sy * stride;
        for (var x = 0; x < dstW; x++) {
          final sx = (x * width) ~/ dstW;
          out[y * dstW + x] = bytes[rowOffset + sx];
        }
      }
      return _LumaPlane(out, dstW, dstH);
  }
}

Uint8List _gaussianBlur5x5(Uint8List src, int w, int h) {
  const kernel = [1, 4, 6, 4, 1];
  final tmp = Uint8List(w * h);
  final dst = Uint8List(w * h);

  // Horizontal pass
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var sum = 0;
      for (var k = -2; k <= 2; k++) {
        final sx = (x + k).clamp(0, w - 1);
        sum += src[row + sx] * kernel[k + 2];
      }
      tmp[row + x] = sum >> 4;
    }
  }

  // Vertical pass
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0;
      for (var k = -2; k <= 2; k++) {
        final sy = (y + k).clamp(0, h - 1);
        sum += tmp[sy * w + x] * kernel[k + 2];
      }
      dst[y * w + x] = sum >> 4;
    }
  }
  return dst;
}

Uint16List _sobelMagnitude(Uint8List src, int w, int h) {
  final mag = Uint16List(w * h);
  for (var y = 1; y < h - 1; y++) {
    final r0 = (y - 1) * w;
    final r1 = y * w;
    final r2 = (y + 1) * w;
    for (var x = 1; x < w - 1; x++) {
      final p00 = src[r0 + x - 1];
      final p01 = src[r0 + x];
      final p02 = src[r0 + x + 1];
      final p10 = src[r1 + x - 1];
      final p12 = src[r1 + x + 1];
      final p20 = src[r2 + x - 1];
      final p21 = src[r2 + x];
      final p22 = src[r2 + x + 1];

      final gx = -p00 + p02 - 2 * p10 + 2 * p12 - p20 + p22;
      final gy = -p00 - 2 * p01 - p02 + p20 + 2 * p21 + p22;
      mag[r1 + x] = math.sqrt((gx * gx + gy * gy).toDouble()).round();
    }
  }
  return mag;
}

Uint8List _thresholdEdges(Uint16List mag, int w, int h) {
  final n = w * h;
  const maxBin = 1020;
  final hist = Int32List(maxBin + 1);
  var maxVal = 0;
  for (var i = 0; i < n; i++) {
    final v = mag[i];
    if (v > maxVal) maxVal = v;
    hist[v > maxBin ? maxBin : v]++;
  }
  if (maxVal < 24) {
    return Uint8List(n);
  }

  // Percentile-based robust floor: immune to high-gradient internal text/lines.
  final p50Target = (n * 0.50).floor();
  final p75Target = (n * 0.75).floor();
  var cum = 0;
  var p50 = 0;
  var p75 = 0;
  var found50 = false;
  for (var b = 0; b <= maxBin; b++) {
    cum += hist[b];
    if (!found50 && cum >= p50Target) {
      p50 = b;
      found50 = true;
    }
    if (cum >= p75Target) {
      p75 = b;
      break;
    }
  }

  final iqr = math.max(0, p75 - p50);
  final robustFloor = math.min(58.0, math.max(24.0, p75 + 1.8 * iqr));

  // Local 17x17 block mean via integral image for adaptive clutter suppression.
  final integral = Int64List((w + 1) * (h + 1));
  for (var y = 0; y < h; y++) {
    var rowSum = 0;
    final srcRow = y * w;
    final intRow = (y + 1) * (w + 1);
    final prevIntRow = y * (w + 1);
    for (var x = 0; x < w; x++) {
      rowSum += mag[srcRow + x];
      integral[intRow + x + 1] = integral[prevIntRow + x + 1] + rowSum;
    }
  }

  final out = Uint8List(n);
  const halfWin = 8;
  for (var y = 1; y < h - 1; y++) {
    final y0 = math.max(0, y - halfWin);
    final y1 = math.min(h - 1, y + halfWin);
    for (var x = 1; x < w - 1; x++) {
      final x0 = math.max(0, x - halfWin);
      final x1 = math.min(w - 1, x + halfWin);
      final area = (x1 - x0 + 1) * (y1 - y0 + 1);
      final blockSum =
          integral[(y1 + 1) * (w + 1) + (x1 + 1)] -
          integral[y0 * (w + 1) + (x1 + 1)] -
          integral[(y1 + 1) * (w + 1) + x0] +
          integral[y0 * (w + 1) + x0];
      final localMean = blockSum / area;
      final thresh = math.min(85.0, math.max(robustFloor, localMean * 1.25));
      if (mag[y * w + x] >= thresh) {
        out[y * w + x] = 1;
      }
    }
  }
  return out;
}

Uint8List _dilate3x3(Uint8List src, int w, int h) {
  return _dilateRadius(src, w, h, 1);
}

Uint8List _dilate5x5(Uint8List src, int w, int h) {
  return _dilateRadius(src, w, h, 2);
}

Uint8List _erode3x3(Uint8List src, int w, int h) {
  return _erodeRadius(src, w, h, 1);
}

Uint8List _erode5x5(Uint8List src, int w, int h) {
  return _erodeRadius(src, w, h, 2);
}

Uint8List _dilateRadius(Uint8List src, int w, int h, int radius) {
  // Separable horizontal then vertical max filter.
  final tmp = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final x0 = math.max(0, x - radius);
      final x1 = math.min(w - 1, x + radius);
      var hit = 0;
      for (var sx = x0; sx <= x1; sx++) {
        if (src[row + sx] != 0) {
          hit = 1;
          break;
        }
      }
      tmp[row + x] = hit;
    }
  }
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final y0 = math.max(0, y - radius);
    final y1 = math.min(h - 1, y + radius);
    for (var x = 0; x < w; x++) {
      var hit = 0;
      for (var sy = y0; sy <= y1; sy++) {
        if (tmp[sy * w + x] != 0) {
          hit = 1;
          break;
        }
      }
      out[y * w + x] = hit;
    }
  }
  return out;
}

Uint8List _erodeRadius(Uint8List src, int w, int h, int radius) {
  // Separable horizontal then vertical min filter.
  final tmp = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final x0 = math.max(0, x - radius);
      final x1 = math.min(w - 1, x + radius);
      var hit = 1;
      for (var sx = x0; sx <= x1; sx++) {
        if (src[row + sx] == 0) {
          hit = 0;
          break;
        }
      }
      tmp[row + x] = hit;
    }
  }
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final y0 = math.max(0, y - radius);
    final y1 = math.min(h - 1, y + radius);
    for (var x = 0; x < w; x++) {
      var hit = 1;
      for (var sy = y0; sy <= y1; sy++) {
        if (tmp[sy * w + x] == 0) {
          hit = 0;
          break;
        }
      }
      out[y * w + x] = hit;
    }
  }
  return out;
}

Uint8List _otsuForegroundMask(Uint8List luma, int w, int h) {
  final hist = Int32List(256);
  final n = w * h;
  for (var i = 0; i < n; i++) {
    hist[luma[i]]++;
  }
  var totalSum = 0.0;
  for (var t = 0; t < 256; t++) {
    totalSum += t * hist[t];
  }
  var sumB = 0.0;
  var wB = 0;
  var maxBetween = -1.0;
  var bestT = 128;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = n - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB;
    final mF = (totalSum - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > maxBetween) {
      maxBetween = between;
      bestT = t;
    }
  }

  // Ensure foreground contrast is meaningful.
  final meanB = bestT > 0 ? bestT.toDouble() : 0.0;
  if (maxBetween <= 0 || meanB < 20) {
    return Uint8List(n);
  }

  final out = Uint8List(n);
  for (var i = 0; i < n; i++) {
    if (luma[i] >= bestT) {
      out[i] = 1;
    }
  }
  return out;
}

class _Pt {
  const _Pt(this.x, this.y);
  final double x;
  final double y;
}

class _ComponentCandidate {
  const _ComponentCandidate(this.boundary, this.bboxAreaRatio);
  final List<_Pt> boundary;
  final double bboxAreaRatio;
}

_QuadCandidate? _findBestQuadFromMask(
  Uint8List mask,
  int w,
  int h, {
  required Uint16List grad,
  required Uint8List blurred,
  required bool strictForeground,
}) {
  final n = w * h;
  final visited = Uint8List(n);
  final queue = Int32List(n);
  final components = <_ComponentCandidate>[];

  for (var i = 0; i < n; i++) {
    if (mask[i] == 0 || visited[i] != 0) continue;

    var head = 0;
    var tail = 0;
    queue[tail++] = i;
    visited[i] = 1;

    var minX = w;
    var maxX = 0;
    var minY = h;
    var maxY = 0;
    final boundary = <_Pt>[];

    while (head < tail) {
      final idx = queue[head++];
      final x = idx % w;
      final y = idx ~/ w;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;

      var isBoundary = x == 0 || y == 0 || x == w - 1 || y == h - 1;
      for (var dy = -1; dy <= 1; dy++) {
        final ny = y + dy;
        if (ny < 0 || ny >= h) continue;
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final nx = x + dx;
          if (nx < 0 || nx >= w) continue;
          final nIdx = ny * w + nx;
          if (mask[nIdx] == 0) {
            isBoundary = true;
          } else if (visited[nIdx] == 0) {
            visited[nIdx] = 1;
            queue[tail++] = nIdx;
          }
        }
      }
      if (isBoundary) {
        boundary.add(_Pt(x.toDouble(), y.toDouble()));
      }
    }

    final bboxAreaRatio = ((maxX - minX + 1) * (maxY - minY + 1)) / n;
    if (bboxAreaRatio >= _minQuadAreaRatio && boundary.length >= 16) {
      components.add(_ComponentCandidate(boundary, bboxAreaRatio));
    }
  }

  if (components.isEmpty) return null;

  // Sort candidate components descending by bounding-box area so clean outer
  // page borders outrank dense internal text blocks.
  components.sort((a, b) => b.bboxAreaRatio.compareTo(a.bboxAreaRatio));

  _QuadCandidate? best;
  final limit = math.min(15, components.length);
  for (var c = 0; c < limit; c++) {
    final hull = _convexHull(components[c].boundary);
    if (hull.length < 4) continue;

    final quad = _fitFourVertexQuad(hull);
    if (quad == null) continue;

    // Normalize to [0, 1]^2
    final normPts = quad
        .map(
          (p) => _Pt(
            (p.x / (w - 1)).clamp(0.0, 1.0),
            (p.y / (h - 1)).clamp(0.0, 1.0),
          ),
        )
        .toList(growable: false);

    final ordered = _orderQuadCorners(normPts);
    if (ordered == null) continue;

    final score = _verifyAndScoreQuad(
      ordered,
      w: w,
      h: h,
      grad: grad,
      blurred: blurred,
      strictForeground: strictForeground,
    );
    if (score == null) continue;

    if (best == null || score > best.score) {
      best = _QuadCandidate(
        QuadPoints(
          topLeft: NormPoint(ordered[0].x, ordered[0].y),
          topRight: NormPoint(ordered[1].x, ordered[1].y),
          bottomRight: NormPoint(ordered[2].x, ordered[2].y),
          bottomLeft: NormPoint(ordered[3].x, ordered[3].y),
        ),
        score,
      );
    }
  }

  return best;
}

double? _verifyAndScoreQuad(
  List<_Pt> ordered, {
  required int w,
  required int h,
  required Uint16List grad,
  required Uint8List blurred,
  required bool strictForeground,
}) {
  final area = _polygonArea(ordered);
  if (area < _minQuadAreaRatio || area > _maxQuadAreaRatio) {
    return null;
  }

  if (!_isStrictlyConvex(ordered) || !_hasValidInteriorAngles(ordered)) {
    return null;
  }

  // Check bounding box fill, edge lengths, opposite-edge balance, and rectangularity.
  var minX = 1.0;
  var maxX = 0.0;
  var minY = 1.0;
  var maxY = 0.0;
  for (final p in ordered) {
    if (p.x < minX) minX = p.x;
    if (p.x > maxX) maxX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.y > maxY) maxY = p.y;
  }
  final bboxArea = (maxX - minX) * (maxY - minY);
  if (bboxArea <= 1e-6 || (area / bboxArea) < 0.40) {
    return null;
  }

  final normEdgeLens = List<double>.filled(4, 0.0);
  final pxEdgeLens = List<double>.filled(4, 0.0);
  final minPxSide = 0.14 * math.min(w, h);
  for (var i = 0; i < 4; i++) {
    final a = ordered[i];
    final b = ordered[(i + 1) % 4];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    normEdgeLens[i] = _hypot(dx, dy);
    pxEdgeLens[i] = _hypot(dx * (w - 1), dy * (h - 1));
    if (pxEdgeLens[i] < minPxSide) return null;
  }

  final wMin = math.min(pxEdgeLens[0], pxEdgeLens[2]);
  final wMax = math.max(pxEdgeLens[0], pxEdgeLens[2]);
  final hMin = math.min(pxEdgeLens[1], pxEdgeLens[3]);
  final hMax = math.max(pxEdgeLens[1], pxEdgeLens[3]);
  if (wMin <= 1e-3 || hMin <= 1e-3) return null;
  if (wMax / wMin > 2.8 || hMax / hMin > 2.8) return null;

  final avgW = (pxEdgeLens[0] + pxEdgeLens[2]) * 0.5;
  final avgH = (pxEdgeLens[1] + pxEdgeLens[3]) * 0.5;
  final aspect = math.max(avgW, avgH) / math.min(avgW, avgH);
  if (aspect > 4.5) return null;

  final expectedRectArea =
      ((normEdgeLens[0] + normEdgeLens[2]) * 0.5) *
      ((normEdgeLens[1] + normEdgeLens[3]) * 0.5);
  if (expectedRectArea <= 1e-6) return null;
  final rectangularity = (area / expectedRectArea).clamp(0.0, 1.0);
  if (rectangularity < 0.58) return null;

  // Verify 4-edge gradient support and normal luminance boundary contrast.
  const samplesPerEdge = 20;
  final gradSampleThresh = strictForeground ? 26 : 22;
  final contrastSampleThresh = strictForeground ? 18.0 : 14.0;
  final minEdgeGradSupport = strictForeground ? 0.45 : 0.35;
  final minEdgeContrastSupport = strictForeground ? 0.50 : 0.35;
  final minAvgGradSupport = strictForeground ? 0.60 : 0.50;
  final minAvgContrastSupport = strictForeground ? 0.60 : 0.50;
  final minPolarityEdgeContrast = strictForeground ? 16.0 : 8.0;

  var totalGradSupport = 0.0;
  var totalContrastSupport = 0.0;
  var allPositivePolarity = true;
  var allNegativePolarity = true;
  final exteriorLumas = <int>[];

  for (var e = 0; e < 4; e++) {
    final a = ordered[e];
    final b = ordered[(e + 1) % 4];
    final ax = a.x * (w - 1);
    final ay = a.y * (h - 1);
    final bx = b.x * (w - 1);
    final by = b.y * (h - 1);
    final dx = bx - ax;
    final dy = by - ay;
    final len = _hypot(dx, dy);
    if (len < 4.0) return null;

    // Clockwise winding in y-down image coords -> outward normal is (dy, -dx) / len.
    final nx = dy / len;
    final ny = -dx / len;

    var gradHits = 0;
    var contrastHits = 0;
    var validContrastSamples = 0;
    var signedContrastSum = 0.0;

    for (var s = 0; s < samplesPerEdge; s++) {
      final t = 0.08 + (0.84 * s) / (samplesPerEdge - 1);
      final px = ax + dx * t;
      final py = ay + dy * t;

      // Reject edges running directly along the outer image frame border.
      final outProbeX = px + nx * 3.0;
      final outProbeY = py + ny * 3.0;
      final outInsideImage =
          outProbeX >= 0.5 &&
          outProbeX <= w - 1.5 &&
          outProbeY >= 0.5 &&
          outProbeY <= h - 1.5;
      if (!outInsideImage) {
        continue;
      }

      var localMaxGrad = 0;
      for (var k = -2; k <= 2; k++) {
        final gx = (px + nx * k).round();
        final gy = (py + ny * k).round();
        if (gx >= 1 && gx < w - 1 && gy >= 1 && gy < h - 1) {
          final g = grad[gy * w + gx];
          if (g > localMaxGrad) localMaxGrad = g;
        }
      }
      if (localMaxGrad >= gradSampleThresh) {
        gradHits++;
      }

      final inLum = _sampleBandLuma(blurred, w, h, px, py, -nx, -ny);
      final outLum = _sampleBandLuma(blurred, w, h, px, py, nx, ny);
      final diff = inLum - outLum;
      validContrastSamples++;
      signedContrastSum += diff;
      if (diff.abs() >= contrastSampleThresh) {
        contrastHits++;
      }
      exteriorLumas.add(outLum.round());
    }

    if (validContrastSamples < samplesPerEdge * 0.5) {
      return null;
    }

    final edgeGradSupport = gradHits / samplesPerEdge;
    final edgeContrastSupport = contrastHits / samplesPerEdge;
    if (edgeGradSupport < minEdgeGradSupport ||
        edgeContrastSupport < minEdgeContrastSupport) {
      return null;
    }

    final avgSignedContrast = signedContrastSum / validContrastSamples;
    if (avgSignedContrast < minPolarityEdgeContrast) {
      allPositivePolarity = false;
    }
    if (avgSignedContrast > -minPolarityEdgeContrast) {
      allNegativePolarity = false;
    }

    totalGradSupport += edgeGradSupport;
    totalContrastSupport += edgeContrastSupport;
  }

  if (strictForeground && !allPositivePolarity) {
    return null;
  }
  if (!allPositivePolarity && !allNegativePolarity) {
    return null;
  }

  final meanGradSupport = totalGradSupport / 4.0;
  final meanContrastSupport = totalContrastSupport / 4.0;
  if (meanGradSupport < minAvgGradSupport ||
      meanContrastSupport < minAvgContrastSupport) {
    return null;
  }

  // Verify interior-vs-exterior border luminance contrast (rejects gradients,
  // noise, and thin open lines).
  if (exteriorLumas.isEmpty) return null;
  final interiorLumas = _sampleQuadInteriorLumas(ordered, blurred, w, h);
  if (interiorLumas.isEmpty) return null;

  interiorLumas.sort();
  exteriorLumas.sort();
  // Use 75th percentile for bright interior (paper with dark text) or 25th for dark doc.
  final extMedian = exteriorLumas[exteriorLumas.length ~/ 2].toDouble();
  final intRep = allPositivePolarity
      ? interiorLumas[(interiorLumas.length * 0.70).floor()].toDouble()
      : interiorLumas[(interiorLumas.length * 0.30).floor()].toDouble();
  final regionContrast = allPositivePolarity
      ? (intRep - extMedian)
      : (extMedian - intRep);
  final minRegionContrast = strictForeground ? 24.0 : 16.0;
  if (regionContrast < minRegionContrast) {
    return null;
  }

  final edgeSupport = 0.5 * meanGradSupport + 0.5 * meanContrastSupport;
  return edgeSupport * rectangularity * math.sqrt(area);
}

double _sampleBandLuma(
  Uint8List luma,
  int w,
  int h,
  double px,
  double py,
  double dirX,
  double dirY,
) {
  var sum = 0.0;
  var count = 0;
  for (final d in const [4.0, 7.0]) {
    final sx = (px + dirX * d).round().clamp(0, w - 1);
    final sy = (py + dirY * d).round().clamp(0, h - 1);
    sum += luma[sy * w + sx];
    count++;
  }
  return sum / count;
}

List<int> _sampleQuadInteriorLumas(
  List<_Pt> ordered,
  Uint8List luma,
  int w,
  int h,
) {
  final out = <int>[];
  final tl = ordered[0];
  final tr = ordered[1];
  final br = ordered[2];
  final bl = ordered[3];
  for (var vStep = 0; vStep < 5; vStep++) {
    final v = 0.15 + 0.70 * (vStep / 4.0);
    final lx = tl.x + (bl.x - tl.x) * v;
    final ly = tl.y + (bl.y - tl.y) * v;
    final rx = tr.x + (br.x - tr.x) * v;
    final ry = tr.y + (br.y - tr.y) * v;
    for (var uStep = 0; uStep < 5; uStep++) {
      final u = 0.15 + 0.70 * (uStep / 4.0);
      final x = ((lx + (rx - lx) * u) * (w - 1)).round().clamp(0, w - 1);
      final y = ((ly + (ry - ly) * u) * (h - 1)).round().clamp(0, h - 1);
      out.add(luma[y * w + x]);
    }
  }
  return out;
}

bool _isStrictlyConvex(List<_Pt> pts) {
  if (pts.length != 4) return false;
  for (var i = 0; i < 4; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    final c = pts[(i + 2) % 4];
    final cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
    if (cross <= 1e-6) return false;
  }
  return true;
}

List<_Pt> _convexHull(List<_Pt> pts) {
  if (pts.length <= 3) return List<_Pt>.from(pts);
  final sorted = List<_Pt>.from(pts)
    ..sort((a, b) {
      final cmpX = a.x.compareTo(b.x);
      return cmpX != 0 ? cmpX : a.y.compareTo(b.y);
    });

  double cross(_Pt o, _Pt a, _Pt b) =>
      (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);

  final lower = <_Pt>[];
  for (final p in sorted) {
    while (lower.length >= 2 &&
        cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 0) {
      lower.removeLast();
    }
    lower.add(p);
  }

  final upper = <_Pt>[];
  for (var i = sorted.length - 1; i >= 0; i--) {
    final p = sorted[i];
    while (upper.length >= 2 &&
        cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 0) {
      upper.removeLast();
    }
    upper.add(p);
  }

  lower.removeLast();
  upper.removeLast();
  return [...lower, ...upper];
}

double _hypot(double dx, double dy) => math.sqrt(dx * dx + dy * dy);

List<_Pt>? _fitFourVertexQuad(List<_Pt> hull) {
  if (hull.length < 4) return null;
  if (hull.length == 4) return hull;

  // Perimeter for scale-invariant Douglas-Peucker epsilon.
  var perim = 0.0;
  for (var i = 0; i < hull.length; i++) {
    final a = hull[i];
    final b = hull[(i + 1) % hull.length];
    perim += _hypot(b.x - a.x, b.y - a.y);
  }

  // Try increasing Douglas-Peucker epsilon to simplify near-collinear hull edges.
  var simplified = List<_Pt>.from(hull);
  for (var step = 1; step <= 12; step++) {
    final eps = perim * (0.005 * step);
    final candidate = _douglasPeuckerClosed(hull, eps);
    if (candidate.length == 4) {
      return candidate;
    }
    if (candidate.length > 4) {
      simplified = candidate;
    } else {
      break;
    }
  }

  // Reduce remaining vertices to 4 via minimum triangle-area loss (Visvalingam-Whyatt).
  final pts = List<_Pt>.from(simplified);
  while (pts.length > 4) {
    var minArea = double.infinity;
    var minIdx = 0;
    final len = pts.length;
    for (var i = 0; i < len; i++) {
      final prev = pts[(i - 1 + len) % len];
      final curr = pts[i];
      final next = pts[(i + 1) % len];
      final triArea =
          ((curr.x - prev.x) * (next.y - prev.y) -
                  (curr.y - prev.y) * (next.x - prev.x))
              .abs();
      if (triArea < minArea) {
        minArea = triArea;
        minIdx = i;
      }
    }
    pts.removeAt(minIdx);
  }
  return pts.length == 4 ? pts : null;
}

List<_Pt> _douglasPeuckerClosed(List<_Pt> ring, double epsilon) {
  if (ring.length <= 4) return ring;

  // Split closed convex hull at the two farthest vertices.
  var idxA = 0;
  var idxB = ring.length ~/ 2;
  var maxDistSq = -1.0;
  for (var i = 0; i < ring.length; i++) {
    for (var j = i + 1; j < ring.length; j++) {
      final dx = ring[j].x - ring[i].x;
      final dy = ring[j].y - ring[i].y;
      final d2 = dx * dx + dy * dy;
      if (d2 > maxDistSq) {
        maxDistSq = d2;
        idxA = i;
        idxB = j;
      }
    }
  }

  final chain1 = <_Pt>[];
  for (var i = idxA; i != idxB; i = (i + 1) % ring.length) {
    chain1.add(ring[i]);
  }
  chain1.add(ring[idxB]);

  final chain2 = <_Pt>[];
  for (var i = idxB; i != idxA; i = (i + 1) % ring.length) {
    chain2.add(ring[i]);
  }
  chain2.add(ring[idxA]);

  final simp1 = _douglasPeuckerOpen(chain1, epsilon);
  final simp2 = _douglasPeuckerOpen(chain2, epsilon);

  return [
    ...simp1.sublist(0, simp1.length - 1),
    ...simp2.sublist(0, simp2.length - 1),
  ];
}

List<_Pt> _douglasPeuckerOpen(List<_Pt> pts, double epsilon) {
  if (pts.length <= 2) return pts;
  var maxDist = 0.0;
  var index = 0;
  final start = pts.first;
  final end = pts.last;
  final dx = end.x - start.x;
  final dy = end.y - start.y;
  final len = _hypot(dx, dy);

  for (var i = 1; i < pts.length - 1; i++) {
    final p = pts[i];
    final d = len < 1e-6
        ? _hypot(p.x - start.x, p.y - start.y)
        : ((dy * p.x - dx * p.y + end.x * start.y - end.y * start.x).abs() /
              len);
    if (d > maxDist) {
      maxDist = d;
      index = i;
    }
  }

  if (maxDist > epsilon) {
    final left = _douglasPeuckerOpen(pts.sublist(0, index + 1), epsilon);
    final right = _douglasPeuckerOpen(pts.sublist(index), epsilon);
    return [...left.sublist(0, left.length - 1), ...right];
  }
  return [start, end];
}

List<_Pt>? _orderQuadCorners(List<_Pt> pts) {
  if (pts.length != 4) return null;

  // Compute centroid and sort counter-clockwise in screen coords (y-down -> clockwise).
  var cx = 0.0;
  var cy = 0.0;
  for (final p in pts) {
    cx += p.x;
    cy += p.y;
  }
  cx /= 4.0;
  cy /= 4.0;

  final sorted = List<_Pt>.from(pts)
    ..sort((a, b) {
      final angA = math.atan2(a.y - cy, a.x - cx);
      final angB = math.atan2(b.y - cy, b.x - cx);
      return angA.compareTo(angB);
    });

  // Rotate list so index 0 is top-left (smallest x + y).
  var tlIdx = 0;
  var minSum = double.infinity;
  for (var i = 0; i < 4; i++) {
    final s = sorted[i].x + sorted[i].y;
    if (s < minSum) {
      minSum = s;
      tlIdx = i;
    }
  }
  final ordered = List<_Pt>.generate(4, (i) => sorted[(tlIdx + i) % 4]);

  // Verify clockwise winding in image coordinates (positive shoelace area).
  var signedArea = 0.0;
  for (var i = 0; i < 4; i++) {
    final a = ordered[i];
    final b = ordered[(i + 1) % 4];
    signedArea += a.x * b.y - b.x * a.y;
  }
  if (signedArea <= 0) {
    return [ordered[0], ordered[3], ordered[2], ordered[1]];
  }
  return ordered;
}

double _polygonArea(List<_Pt> pts) {
  var area = 0.0;
  for (var i = 0; i < pts.length; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % pts.length];
    area += a.x * b.y - b.x * a.y;
  }
  return area.abs() * 0.5;
}

bool _hasValidInteriorAngles(List<_Pt> pts) {
  for (var i = 0; i < 4; i++) {
    final prev = pts[(i - 1 + 4) % 4];
    final curr = pts[i];
    final next = pts[(i + 1) % 4];
    final v1x = prev.x - curr.x;
    final v1y = prev.y - curr.y;
    final v2x = next.x - curr.x;
    final v2y = next.y - curr.y;
    final len1 = _hypot(v1x, v1y);
    final len2 = _hypot(v2x, v2y);
    if (len1 < 1e-4 || len2 < 1e-4) return false;
    final cosTheta = ((v1x * v2x + v1y * v2y) / (len1 * len2)).clamp(-1.0, 1.0);
    final angleDeg = math.acos(cosTheta) * 180.0 / math.pi;
    if (angleDeg < _minAngleDeg || angleDeg > _maxAngleDeg) {
      return false;
    }
  }
  return true;
}

// ============================================================================
// Page Enhancement Pipeline (Isolate Worker)
// ============================================================================

ProcessedImageResult _processPageSync(ProcessPageRequest request) {
  final sourceFile = File(request.sourcePath);
  if (!sourceFile.existsSync()) {
    throw FileSystemException('Source image not found', request.sourcePath);
  }
  final sourceBytes = sourceFile.readAsBytesSync();
  final decoded = img.decodeImage(sourceBytes);
  if (decoded == null) {
    throw const FormatException('Failed to decode source image');
  }

  // 1. Normalize EXIF orientation & apply quarter-turn rotation.
  var current = img.bakeOrientation(decoded);
  if (current.numChannels != 3) {
    current = current.convert(numChannels: 3);
  }
  final quarterTurns = request.params.rotationQuarterTurns % 4;
  if (quarterTurns != 0) {
    current = img.copyRotate(current, angle: quarterTurns * 90);
  }

  // 2. Perspective homography warp if cropQuad != fullFrame.
  final quad = request.params.cropQuad;
  if (!quad.isFullFrame) {
    current = _warpPerspective(current, quad);
  }

  // 3. Auto-deskew + fine skew rotation.
  var skewDegrees = request.params.fineSkewDegrees;
  if (request.params.autoDeskew) {
    skewDegrees -= _estimateSkewDegrees(current);
  }
  if (skewDegrees.abs() >= 0.25) {
    current = _rotateAndFill(current, skewDegrees);
  }

  // 4. Shadow removal via morphological closing illumination normalization.
  if ((request.params.shadowRemoval &&
          request.params.filter != FilterPreset.original) ||
      request.params.filter == FilterPreset.noShadow) {
    current = _removeShadows(current);
  }

  // 5. Filter preset.
  current = _applyFilterPreset(current, request.params.filter);

  // 6. Brightness (-1..+1) & Contrast (0.5..2.0).
  final tonePivot = _paperLevel(current);
  if (request.params.brightness.abs() > 1e-4 ||
      (request.params.contrast - 1.0).abs() > 1e-4) {
    _applyBrightnessContrastInPlace(
      current,
      brightness: request.params.brightness,
      contrast: request.params.contrast,
      pivot: tonePivot,
    );
  }

  // 7. Quality downscale & atomic JPEG + thumbnail write.
  if (request.maxOutputDim > 0) {
    final maxSide = math.max(current.width, current.height);
    if (maxSide > request.maxOutputDim) {
      final scale = request.maxOutputDim / maxSide;
      final newW = math.max(1, (current.width * scale).round());
      final newH = math.max(1, (current.height * scale).round());
      current = img.copyResize(
        current,
        width: newW,
        height: newH,
        interpolation: img.Interpolation.average,
      );
    }
  }

  final jpegQuality = request.jpegQuality.clamp(10, 100);
  final outBytes = Uint8List.fromList(
    img.encodeJpg(current, quality: jpegQuality),
  );
  _writeFileAtomicSync(request.outputPath, outBytes);

  final thumbW = math.min(300, current.width);
  final thumbImg = current.width <= 300
      ? current
      : img.copyResize(
          current,
          width: thumbW,
          interpolation: img.Interpolation.linear,
        );
  final thumbBytes = Uint8List.fromList(img.encodeJpg(thumbImg, quality: 80));
  _writeFileAtomicSync(request.thumbPath, thumbBytes);

  return ProcessedImageResult(
    width: current.width,
    height: current.height,
    byteSize: outBytes.length,
    tonePivot: tonePivot,
  );
}

int _tmpFileCounter = 0;

void _writeFileAtomicSync(String path, Uint8List bytes) {
  final target = File(path);
  target.parent.createSync(recursive: true);
  final seq = _tmpFileCounter++;
  final tmp = File(
    '${target.path}.tmp.${pid}_${DateTime.now().microsecondsSinceEpoch}_$seq',
  );
  tmp.writeAsBytesSync(bytes, flush: true);
  try {
    const maxAttempts = 8;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        if (target.existsSync()) {
          target.deleteSync();
        }
        tmp.renameSync(target.path);
        return;
      } on FileSystemException catch (e) {
        final code = e.osError?.errorCode;
        final isSharingOrAccess = code == 5 || code == 32;
        if (!isSharingOrAccess || attempt == maxAttempts) {
          rethrow;
        }
        sleep(Duration(milliseconds: 5 * attempt));
      }
    }
  } catch (_) {
    if (tmp.existsSync()) {
      try {
        tmp.deleteSync();
      } catch (_) {}
    }
    rethrow;
  }
}

img.Image _warpPerspective(img.Image src, QuadPoints quad) {
  final sw = (src.width - 1).toDouble();
  final sh = (src.height - 1).toDouble();

  final tl = _Pt(
    quad.topLeft.x.clamp(0.0, 1.0) * sw,
    quad.topLeft.y.clamp(0.0, 1.0) * sh,
  );
  final tr = _Pt(
    quad.topRight.x.clamp(0.0, 1.0) * sw,
    quad.topRight.y.clamp(0.0, 1.0) * sh,
  );
  final br = _Pt(
    quad.bottomRight.x.clamp(0.0, 1.0) * sw,
    quad.bottomRight.y.clamp(0.0, 1.0) * sh,
  );
  final bl = _Pt(
    quad.bottomLeft.x.clamp(0.0, 1.0) * sw,
    quad.bottomLeft.y.clamp(0.0, 1.0) * sh,
  );

  final topW = _hypot(tr.x - tl.x, tr.y - tl.y);
  final bottomW = _hypot(br.x - bl.x, br.y - bl.y);
  final leftH = _hypot(bl.x - tl.x, bl.y - tl.y);
  final rightH = _hypot(br.x - tr.x, br.y - tr.y);

  final dstW = math.max(16, ((topW + bottomW) * 0.5).round());
  final dstH = math.max(16, ((leftH + rightH) * 0.5).round());

  // Solve 8-DOF homography mapping destination rect -> source quad.
  final dstPts = [
    const _Pt(0, 0),
    _Pt((dstW - 1).toDouble(), 0),
    _Pt((dstW - 1).toDouble(), (dstH - 1).toDouble()),
    _Pt(0, (dstH - 1).toDouble()),
  ];
  final srcPts = [tl, tr, br, bl];
  final hMat = _solveHomographyMatrix(dstPts, srcPts);
  final m = hMat.storage; // Column-major 3x3: m[col * 3 + row]

  final dst = img.Image(width: dstW, height: dstH, numChannels: 3);
  final srcMaxX = src.width - 1;
  final srcMaxY = src.height - 1;

  for (var y = 0; y < dstH; y++) {
    final yd = y.toDouble();
    for (var x = 0; x < dstW; x++) {
      final xd = x.toDouble();
      final wDenom = m[2] * xd + m[5] * yd + m[8];
      if (wDenom.abs() < 1e-9) continue;
      final sx = (m[0] * xd + m[3] * yd + m[6]) / wDenom;
      final sy = (m[1] * xd + m[4] * yd + m[7]) / wDenom;

      final x0 = sx.floor().clamp(0, srcMaxX);
      final y0 = sy.floor().clamp(0, srcMaxY);
      final x1 = math.min(x0 + 1, srcMaxX);
      final y1 = math.min(y0 + 1, srcMaxY);
      final fx = (sx - x0).clamp(0.0, 1.0);
      final fy = (sy - y0).clamp(0.0, 1.0);

      final p00 = src.getPixel(x0, y0);
      final p10 = src.getPixel(x1, y0);
      final p01 = src.getPixel(x0, y1);
      final p11 = src.getPixel(x1, y1);

      final r = _bilerp(p00.r, p10.r, p01.r, p11.r, fx, fy);
      final g = _bilerp(p00.g, p10.g, p01.g, p11.g, fx, fy);
      final b = _bilerp(p00.b, p10.b, p01.b, p11.b, fx, fy);
      dst.setPixelRgb(x, y, r, g, b);
    }
  }

  return dst;
}

int _bilerp(num c00, num c10, num c01, num c11, double fx, double fy) {
  final top = c00 + (c10 - c00) * fx;
  final bottom = c01 + (c11 - c01) * fx;
  return (top + (bottom - top) * fy).round().clamp(0, 255);
}

Matrix3 _solveHomographyMatrix(List<_Pt> fromPts, List<_Pt> toPts) {
  final a = List.generate(8, (_) => List<double>.filled(9, 0.0));

  for (var i = 0; i < 4; i++) {
    final u = fromPts[i].x;
    final v = fromPts[i].y;
    final x = toPts[i].x;
    final y = toPts[i].y;

    final r1 = a[2 * i];
    r1[0] = u;
    r1[1] = v;
    r1[2] = 1.0;
    r1[6] = -u * x;
    r1[7] = -v * x;
    r1[8] = x;

    final r2 = a[2 * i + 1];
    r2[3] = u;
    r2[4] = v;
    r2[5] = 1.0;
    r2[6] = -u * y;
    r2[7] = -v * y;
    r2[8] = y;
  }

  // Gaussian elimination with partial pivoting.
  for (var col = 0; col < 8; col++) {
    var pivotRow = col;
    var maxAbs = a[col][col].abs();
    for (var row = col + 1; row < 8; row++) {
      final val = a[row][col].abs();
      if (val > maxAbs) {
        maxAbs = val;
        pivotRow = row;
      }
    }
    if (pivotRow != col) {
      final tmp = a[col];
      a[col] = a[pivotRow];
      a[pivotRow] = tmp;
    }
    final pivot = a[col][col];
    if (pivot.abs() < 1e-12) continue;
    for (var j = col; j <= 8; j++) {
      a[col][j] /= pivot;
    }
    for (var row = 0; row < 8; row++) {
      if (row == col) continue;
      final factor = a[row][col];
      if (factor.abs() < 1e-12) continue;
      for (var j = col; j <= 8; j++) {
        a[row][j] -= factor * a[col][j];
      }
    }
  }

  return Matrix3(
    a[0][8],
    a[3][8],
    a[6][8], // column 0
    a[1][8],
    a[4][8],
    a[7][8], // column 1
    a[2][8],
    a[5][8],
    1.0, // column 2
  );
}

double _estimateSkewDegrees(img.Image src) {
  const probeMax = 240;
  final scale = math.min(1.0, probeMax / math.max(src.width, src.height));
  final w = math.max(16, (src.width * scale).round());
  final h = math.max(16, (src.height * scale).round());
  final small = (w == src.width && h == src.height)
      ? src
      : img.copyResize(src, width: w, height: h);

  // Extract inverted luminance (dark ink -> high value).
  final ink = Float32List(w * h);
  var sum = 0.0;
  // Leave out a border: leftover background and page edges are not text.
  final mx = w ~/ 12, my = h ~/ 12;
  for (var y = my; y < h - my; y++) {
    for (var x = mx; x < w - mx; x++) {
      final p = small.getPixel(x, y);
      final lum = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      final v = (255.0 - lum).clamp(0.0, 255.0);
      ink[y * w + x] = v;
      sum += v;
    }
  }
  final meanInk = sum / (w * h);
  // Zero-out paper background below threshold so only text/lines contribute.
  var activePixels = 0;
  for (var i = 0; i < ink.length; i++) {
    final v = ink[i] - (meanInk + 18.0);
    if (v > 0) {
      ink[i] = v;
      activePixels++;
    } else {
      ink[i] = 0.0;
    }
  }
  if (activePixels < 20) return 0.0;

  double scoreForAngle(double deg) {
    final rad = deg * math.pi / 180.0;
    final ca = math.cos(rad);
    final sa = math.sin(rad);
    final cx = w * 0.5;
    final cy = h * 0.5;
    final rowSums = Float64List(h);
    for (var y = 0; y < h; y++) {
      final dy = y - cy;
      for (var x = 0; x < w; x++) {
        final v = ink[y * w + x];
        if (v <= 0) continue;
        final ny = (-(x - cx) * sa + dy * ca + cy).round();
        if (ny >= 0 && ny < h) {
          rowSums[ny] += v;
        }
      }
    }
    var mean = 0.0;
    for (var r = 0; r < h; r++) {
      mean += rowSums[r];
    }
    mean /= h;
    var variance = 0.0;
    for (var r = 0; r < h; r++) {
      final d = rowSums[r] - mean;
      variance += d * d;
    }
    return variance / h;
  }

  final zeroScore = scoreForAngle(0.0);
  var bestAngle = 0.0;
  var bestScore = zeroScore;

  // Coarse search [-10, +10] at 0.5 deg step.
  for (var deg = -10.0; deg <= 10.0; deg += 0.5) {
    final s = scoreForAngle(deg);
    if (s > bestScore) {
      bestScore = s;
      bestAngle = deg;
    }
  }

  // Fine search around bestAngle at 0.2 deg step.
  final center = bestAngle;
  for (var deg = center - 0.6; deg <= center + 0.6; deg += 0.2) {
    final clamped = deg.clamp(-10.0, 10.0);
    final s = scoreForAngle(clamped);
    if (s > bestScore) {
      bestScore = s;
      bestAngle = clamped;
    }
  }

  // Require clear improvement over 0° to avoid spurious micro-rotation.
  if (bestScore <= zeroScore * 1.12 || bestAngle.abs() > 7) return 0.0;
  return bestAngle;
}

/// Rotates around the centre and zooms just enough that the result keeps its
/// size with no blank corners.
img.Image _rotateAndFill(img.Image src, double angleDegrees) {
  final w = src.width;
  final h = src.height;
  final rad = angleDegrees * math.pi / 180.0;
  final ca = math.cos(rad);
  final sa = math.sin(rad);
  final cx = (w - 1) * 0.5;
  final cy = (h - 1) * 0.5;

  final dst = img.Image(width: w, height: h, numChannels: 3);
  final maxX = w - 1;
  final maxY = h - 1;
  final zoom = ca.abs() + math.max(w / h, h / w) * sa.abs();

  for (var y = 0; y < h; y++) {
    final dy = (y - cy) / zoom;
    for (var x = 0; x < w; x++) {
      final dx = (x - cx) / zoom;
      final sx = cx + dx * ca + dy * sa;
      final sy = cy - dx * sa + dy * ca;
      final x0 = sx.floor().clamp(0, maxX);
      final y0 = sy.floor().clamp(0, maxY);
      final x1 = math.min(x0 + 1, maxX);
      final y1 = math.min(y0 + 1, maxY);
      final fx = (sx - x0).clamp(0.0, 1.0);
      final fy = (sy - y0).clamp(0.0, 1.0);

      final p00 = src.getPixel(x0, y0);
      final p10 = src.getPixel(x1, y0);
      final p01 = src.getPixel(x0, y1);
      final p11 = src.getPixel(x1, y1);

      dst.setPixelRgb(
        x,
        y,
        _bilerp(p00.r, p10.r, p01.r, p11.r, fx, fy),
        _bilerp(p00.g, p10.g, p01.g, p11.g, fx, fy),
        _bilerp(p00.b, p10.b, p01.b, p11.b, fx, fy),
      );
    }
  }
  return dst;
}

img.Image _removeShadows(img.Image src) {
  // Even out uneven lighting without bleaching content: divide by a robust
  // paper-brightness map, never clip below the paper level, and keep colour.
  final w = src.width;
  final h = src.height;
  final map = _paperIlluminationMap(src);
  final out = img.Image(width: w, height: h, numChannels: 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      final r = p.r.toDouble(), g = p.g.toDouble(), b = p.b.toDouble();
      final bg = math.max(24.0, map.sample(x, y));
      // Paper maps to ~248; everything darker keeps its relative tone.
      final gain = math.min(3.0, 248.0 / bg);
      out.setPixelRgb(
        x,
        y,
        (r * gain).round().clamp(0, 255),
        (g * gain).round().clamp(0, 255),
        (b * gain).round().clamp(0, 255),
      );
    }
  }
  return out;
}

/// Low-resolution estimate of how bright the *paper* is across the page.
class _IllumMap {
  _IllumMap(this.data, this.gw, this.gh, this.w, this.h);
  final Float64List data;
  final int gw;
  final int gh;
  final int w;
  final int h;

  /// Bilinear sample at full-resolution pixel (x, y).
  double sample(int x, int y) {
    final fx = ((x + 0.5) * gw / w - 0.5).clamp(0.0, gw - 1.0);
    final fy = ((y + 0.5) * gh / h - 0.5).clamp(0.0, gh - 1.0);
    final x0 = fx.floor(), y0 = fy.floor();
    final x1 = math.min(x0 + 1, gw - 1), y1 = math.min(y0 + 1, gh - 1);
    final tx = fx - x0, ty = fy - y0;
    final a = data[y0 * gw + x0], b = data[y0 * gw + x1];
    final c = data[y1 * gw + x0], d = data[y1 * gw + x1];
    return (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * ty;
  }
}

double _evalQuadratic(List<double> c, double x, double y) =>
    c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y;

/// Least-squares fit of z = a + bx + cy + dx² + exy + fy² over included
/// tiles; null when the system is degenerate.
List<double>? _fitQuadraticSurface(
  Float64List z,
  int gw,
  int gh,
  List<bool> include,
) {
  final ata = List.generate(6, (_) => List<double>.filled(7, 0));
  var n = 0;
  for (var ty = 0; ty < gh; ty++) {
    for (var tx = 0; tx < gw; tx++) {
      final i = ty * gw + tx;
      if (!include[i]) continue;
      final x = tx / gw, y = ty / gh;
      final f = [1.0, x, y, x * x, x * y, y * y];
      for (var r = 0; r < 6; r++) {
        for (var c = 0; c < 6; c++) {
          ata[r][c] += f[r] * f[c];
        }
        ata[r][6] += f[r] * z[i];
      }
      n++;
    }
  }
  if (n < 6) return null;
  // Small ridge term keeps sparse grids stable.
  for (var r = 1; r < 6; r++) {
    ata[r][r] += 1e-3 * n;
  }
  // Gaussian elimination with partial pivoting.
  for (var col = 0; col < 6; col++) {
    var pivot = col;
    for (var r = col + 1; r < 6; r++) {
      if (ata[r][col].abs() > ata[pivot][col].abs()) pivot = r;
    }
    if (ata[pivot][col].abs() < 1e-9) return null;
    final tmp = ata[col];
    ata[col] = ata[pivot];
    ata[pivot] = tmp;
    for (var r = 0; r < 6; r++) {
      if (r == col) continue;
      final factor = ata[r][col] / ata[col][col];
      for (var c = col; c < 7; c++) {
        ata[r][c] -= factor * ata[col][c];
      }
    }
  }
  return [for (var r = 0; r < 6; r++) ata[r][6] / ata[r][r]];
}

/// Per-tile bright percentile (paper level) with tiles dominated by photos,
/// coloured boxes or shadows replaced by their neighbourhood median so those
/// regions are not boosted to white.
_IllumMap _paperIlluminationMap(img.Image src) {
  final w = src.width;
  final h = src.height;
  final tile = math.max(10, math.max(w, h) ~/ 56);
  final gw = math.max(1, (w / tile).ceil());
  final gh = math.max(1, (h / tile).ceil());
  final raw = Float64List(gw * gh);
  // Mean colourfulness of each tile: shadows on paper are grey, photos and
  // coloured boxes are not.
  final chroma = Float64List(gw * gh);
  final hist = Int32List(256);
  final step = math.max(1, tile ~/ 12);
  for (var ty = 0; ty < gh; ty++) {
    for (var tx = 0; tx < gw; tx++) {
      hist.fillRange(0, 256, 0);
      var n = 0;
      final x0 = tx * tile, y0 = ty * tile;
      final x1 = math.min(w, x0 + tile), y1 = math.min(h, y0 + tile);
      var chromaSum = 0.0;
      for (var y = y0; y < y1; y += step) {
        for (var x = x0; x < x1; x += step) {
          final p = src.getPixel(x, y);
          hist[(0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(
            0,
            255,
          )]++;
          final mx = math.max(p.r, math.max(p.g, p.b));
          final mn = math.min(p.r, math.min(p.g, p.b));
          chromaSum += mx - mn;
          n++;
        }
      }
      chroma[ty * gw + tx] = n == 0 ? 0 : chromaSum / n;
      // 90th percentile ≈ paper brightness even with dense text.
      final target = (n * 0.90).ceil();
      var acc = 0;
      var v = 255;
      for (var i = 0; i < 256; i++) {
        acc += hist[i];
        if (acc >= target) {
          v = i;
          break;
        }
      }
      raw[ty * gw + tx] = v.toDouble();
    }
  }
  // Paper lighting varies smoothly; photos, coloured boxes and dark areas do
  // not follow it. Robustly fit a quadratic surface to the tile levels
  // (re-fitting on paper-like tiles only) and replace tiles far below the
  // surface with the surface value so such content is not bleached.
  final fixed = Float64List.fromList(raw);
  if (gw * gh >= 6) {
    var include = List<bool>.filled(gw * gh, true);
    List<double>? coef;
    for (var iter = 0; iter < 4; iter++) {
      coef = _fitQuadraticSurface(raw, gw, gh, include);
      if (coef == null) break;
      final next = List<bool>.filled(gw * gh, false);
      var kept = 0;
      for (var ty = 0; ty < gh; ty++) {
        for (var tx = 0; tx < gw; tx++) {
          final i = ty * gw + tx;
          final fit = _evalQuadratic(coef, tx / gw, ty / gh);
          if (raw[i] >= fit - 20) {
            next[i] = true;
            kept++;
          }
        }
      }
      if (kept < 6) break;
      include = next;
    }
    if (coef != null) {
      for (var ty = 0; ty < gh; ty++) {
        for (var tx = 0; tx < gw; tx++) {
          final i = ty * gw + tx;
          final fit = _evalQuadratic(coef, tx / gw, ty / gh);
          // Grey dark tiles are shadowed paper: keep their own level so the
          // shadow is lifted. Colourful dark tiles are pictures: protect.
          if (raw[i] < fit - 20 && chroma[i] >= 22) {
            fixed[i] = math.max(fit, raw[i]);
          }
        }
      }
    }
  }
  // One pass of 3x3 smoothing: gradual lighting stays smooth while sharp
  // shadow edges stay reasonably tight.
  var cur = fixed;
  for (var pass = 0; pass < 1; pass++) {
    final next = Float64List(gw * gh);
    for (var ty = 0; ty < gh; ty++) {
      for (var tx = 0; tx < gw; tx++) {
        var sum = 0.0;
        var n = 0;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final yy = ty + dy, xx = tx + dx;
            if (yy < 0 || yy >= gh || xx < 0 || xx >= gw) continue;
            sum += cur[yy * gw + xx];
            n++;
          }
        }
        next[ty * gw + tx] = sum / n;
      }
    }
    cur = next;
  }
  return _IllumMap(cur, gw, gh, w, h);
}

Uint8List _morphMax(Uint8List src, int w, int h, int radius) {
  final tmp = Uint8List(w * h);
  final dst = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var m = 0;
      final xStart = math.max(0, x - radius);
      final xEnd = math.min(w - 1, x + radius);
      for (var xx = xStart; xx <= xEnd; xx++) {
        final v = src[row + xx];
        if (v > m) m = v;
      }
      tmp[row + x] = m;
    }
  }
  for (var y = 0; y < h; y++) {
    final yStart = math.max(0, y - radius);
    final yEnd = math.min(h - 1, y + radius);
    for (var x = 0; x < w; x++) {
      var m = 0;
      for (var yy = yStart; yy <= yEnd; yy++) {
        final v = tmp[yy * w + x];
        if (v > m) m = v;
      }
      dst[y * w + x] = m;
    }
  }
  return dst;
}

Uint8List _boxBlur(Uint8List src, int w, int h, int radius) {
  final tmp = Uint8List(w * h);
  final dst = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var sum = 0;
      var count = 0;
      final xStart = math.max(0, x - radius);
      final xEnd = math.min(w - 1, x + radius);
      for (var xx = xStart; xx <= xEnd; xx++) {
        sum += src[row + xx];
        count++;
      }
      tmp[row + x] = sum ~/ count;
    }
  }
  for (var y = 0; y < h; y++) {
    final yStart = math.max(0, y - radius);
    final yEnd = math.min(h - 1, y + radius);
    for (var x = 0; x < w; x++) {
      var sum = 0;
      var count = 0;
      for (var yy = yStart; yy <= yEnd; yy++) {
        sum += tmp[yy * w + x];
        count++;
      }
      dst[y * w + x] = sum ~/ count;
    }
  }
  return dst;
}

img.Image _applyFilterPreset(img.Image src, FilterPreset filter) {
  switch (filter) {
    case FilterPreset.original:
      return src;
    case FilterPreset.grayscale:
      return _applyGrayscale(src);
    case FilterPreset.color:
      return _applyColorDocument(src);
    case FilterPreset.magic:
      return _applyMagicDocument(src);
    case FilterPreset.bw:
      return _applySauvolaBw(src);
    case FilterPreset.whiteboard:
      return applyWhiteboardFilter(src);
    case FilterPreset.noShadow:
      // Lighting is already evened out by shadow removal; keep natural
      // colours and only crisp up edges a little.
      return _unsharpLuma(src, amount: 0.3, threshold: 6);
    case FilterPreset.vivid:
      return _toneDocument(src, gamma: 1.1, saturation: 1.5, sharpen: 0.5);
    case FilterPreset.sharpText:
      return _applySharpText(src);
  }
}

/// Faded receipts and light print: local contrast boost (difference from a
/// wide blur) on luminance, deeper ink, strong edge sharpening; grayscale.
img.Image _applySharpText(img.Image src) {
  final w = src.width;
  final h = src.height;
  final lum = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      lum[y * w + x] = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(
        0,
        255,
      );
    }
  }
  final radius = math.max(4, math.min(w, h) ~/ 90);
  final local = _boxBlur(lum, w, h, radius);
  final boosted = img.Image(width: w, height: h, numChannels: 3);
  for (var i = 0; i < w * h; i++) {
    final l = lum[i].toDouble();
    // Amplify detail relative to the neighbourhood: faint strokes darken,
    // solid areas keep their tone (the tone curve then whitens the paper).
    final v = l + (l - local[i]) * 1.3;
    final o = v.round().clamp(0, 255);
    boosted.setPixelRgb(i % w, i ~/ w, o, o, o);
  }
  return _toneDocument(boosted, gamma: 1.35, saturation: 1.0, sharpen: 0.8);
}

/// Whiteboard clean-up: estimates the (uneven) board illumination on a
/// downscaled copy, divides it out so the board turns white, then boosts
/// marker colours. Pure Dart and isolate-safe.
img.Image applyWhiteboardFilter(img.Image src) {
  final w = src.width;
  final h = src.height;
  if (w < 2 || h < 2) return src;
  // 1. Background estimate at ~1/8 scale: max filter (removes strokes) then
  //    blur (smooths lighting).
  const scale = 8;
  final sw = math.max(1, w ~/ scale);
  final sh = math.max(1, h ~/ scale);
  final small = Uint8List(sw * sh);
  for (var y = 0; y < sh; y++) {
    for (var x = 0; x < sw; x++) {
      final p = src.getPixel(
        math.min(w - 1, x * scale + scale ~/ 2),
        math.min(h - 1, y * scale + scale ~/ 2),
      );
      small[y * sw + x] = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b)
          .round()
          .clamp(0, 255);
    }
  }
  final radius = math.max(2, math.min(sw, sh) ~/ 24);
  final background = _boxBlur(_morphMax(small, sw, sh, radius), sw, sh, radius);

  // 2. Normalise each pixel against the background and boost saturation.
  final out = img.Image(width: w, height: h, numChannels: 3);
  const saturation = 1.45;
  for (var y = 0; y < h; y++) {
    final by = math.min(sh - 1, y ~/ scale);
    for (var x = 0; x < w; x++) {
      final bx = math.min(sw - 1, x ~/ scale);
      final bg = math.max(40, background[by * sw + bx]);
      final gain = 245 / bg;
      final p = src.getPixel(x, y);
      var r = p.r * gain;
      var g = p.g * gain;
      var b = p.b * gain;
      final lum = 0.299 * r + 0.587 * g + 0.114 * b;
      r = lum + (r - lum) * saturation;
      g = lum + (g - lum) * saturation;
      b = lum + (b - lum) * saturation;
      // Push near-white board to pure white, keep ink contrast.
      if (lum > 215) {
        r = g = b = 255;
      }
      out.setPixelRgb(
        x,
        y,
        r.round().clamp(0, 255),
        g.round().clamp(0, 255),
        b.round().clamp(0, 255),
      );
    }
  }
  return out;
}

img.Image _applyGrayscale(img.Image src) {
  final out = img.Image(width: src.width, height: src.height, numChannels: 3);
  for (var y = 0; y < src.height; y++) {
    for (var x = 0; x < src.width; x++) {
      final p = src.getPixel(x, y);
      final lum = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(
        0,
        255,
      );
      out.setPixelRgb(x, y, lum, lum, lum);
    }
  }
  return out;
}

img.Image _applyColorDocument(img.Image src) {
  final w = src.width;
  final h = src.height;
  final histR = Int32List(256);
  final histG = Int32List(256);
  final histB = Int32List(256);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      histR[p.r.toInt().clamp(0, 255)]++;
      histG[p.g.toInt().clamp(0, 255)]++;
      histB[p.b.toInt().clamp(0, 255)]++;
    }
  }

  final total = w * h;
  int percentile(Int32List hist, double q) {
    final target = (total * q).round();
    var acc = 0;
    for (var i = 0; i < 256; i++) {
      acc += hist[i];
      if (acc >= target) return i;
    }
    return 255;
  }

  (int lo, int hi) safeBounds(Int32List hist) {
    final p2 = percentile(hist, 0.02);
    final p98 = percentile(hist, 0.98);
    // Avoid mapping solid white or sparse bright pages to black.
    if (p98 - p2 < 16 || p2 >= 180) {
      return (0, math.max(128, p98));
    }
    return (p2, p98);
  }

  final (rLo, rHi) = safeBounds(histR);
  final (gLo, gHi) = safeBounds(histG);
  final (bLo, bHi) = safeBounds(histB);

  final out = img.Image(width: w, height: h, numChannels: 3);
  const satBoost = 1.20;
  const sCurveGain = 1.18;

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      var rn = ((p.r - rLo) / (rHi - rLo)).clamp(0.0, 1.0);
      var gn = ((p.g - gLo) / (gHi - gLo)).clamp(0.0, 1.0);
      var bn = ((p.b - bLo) / (bHi - bLo)).clamp(0.0, 1.0);

      // Mild S-curve contrast around midpoint 0.5
      rn = _sCurve(rn, sCurveGain);
      gn = _sCurve(gn, sCurveGain);
      bn = _sCurve(bn, sCurveGain);

      // Saturation boost around luminance
      final lum = 0.299 * rn + 0.587 * gn + 0.114 * bn;
      rn = (lum + (rn - lum) * satBoost).clamp(0.0, 1.0);
      gn = (lum + (gn - lum) * satBoost).clamp(0.0, 1.0);
      bn = (lum + (bn - lum) * satBoost).clamp(0.0, 1.0);

      out.setPixelRgb(
        x,
        y,
        (rn * 255).round(),
        (gn * 255).round(),
        (bn * 255).round(),
      );
    }
  }
  return out;
}

double _sCurve(double x, double gain) {
  final shifted = (x - 0.5) * gain * 4.0;
  final sig = 1.0 / (1.0 + math.exp(-shifted));
  final minSig = 1.0 / (1.0 + math.exp(0.5 * gain * 4.0));
  final maxSig = 1.0 - minSig;
  return ((sig - minSig) / (maxSig - minSig)).clamp(0.0, 1.0);
}

img.Image _applyMagicDocument(img.Image src) =>
    _toneDocument(src, gamma: 1.18, saturation: 1.12, sharpen: 0.55);

/// Shared document tone mapping used by Magic, Vivid and Sharp text.
img.Image _toneDocument(
  img.Image src, {
  required double gamma,
  required double saturation,
  required double sharpen,
}) {
  // Clean, readable pages that keep detail: gentle black point, paper to
  // white with a soft shoulder (no hard clip of light greys), mid-tones
  // slightly deepened for text contrast, colour kept, and noise-aware
  // sharpening.
  final w = src.width;
  final h = src.height;
  final histL = Int32List(256);
  final lum = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      final l = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(0, 255);
      lum[y * w + x] = l;
      histL[l]++;
    }
  }
  final total = w * h;
  int lumPercentile(double q) {
    final target = (total * q).round();
    var acc = 0;
    for (var i = 0; i < 256; i++) {
      acc += histL[i];
      if (acc >= target) return i;
    }
    return 255;
  }

  // Paper level: bright mode of the page (works after shadow removal too).
  final paper = math.max(150, lumPercentile(0.80)).toDouble();
  // Only pull blacks down when the darkest ink is clearly greyish.
  final black = math.min(70, lumPercentile(0.005)).toDouble() * 0.6;
  final range = math.max(40.0, paper - black);

  final toned = img.Image(width: w, height: h, numChannels: 3);
  final toneLut = Uint8List(256);
  for (var v = 0; v < 256; v++) {
    final t = ((v - black) / range).clamp(0.0, 1.2);
    // Mid-tone deepening for crisper text.
    var o = t <= 1.0 ? math.pow(t, gamma).toDouble() : 1.0;
    // Soft shoulder: near-paper tones roll smoothly into white.
    if (t > 0.86) {
      final k = ((t - 0.86) / 0.14).clamp(0.0, 1.0);
      o = o + (1.0 - o) * (k * k * (3 - 2 * k));
    }
    toneLut[v] = (o * 255).round().clamp(0, 255);
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      final l = lum[y * w + x];
      final nl = toneLut[l];
      if (l < 2) {
        toned.setPixelRgb(x, y, nl, nl, nl);
        continue;
      }
      // Scale colour by the luminance change, with a small saturation lift.
      final gain = nl / l;
      double ch(num c) {
        final scaled = c * gain;
        return nl + (scaled - nl) * saturation;
      }

      toned.setPixelRgb(
        x,
        y,
        ch(p.r).round().clamp(0, 255),
        ch(p.g).round().clamp(0, 255),
        ch(p.b).round().clamp(0, 255),
      );
    }
  }
  return _unsharpLuma(toned, amount: sharpen, threshold: 6);
}

/// Unsharp mask on a 3x3 Gaussian; differences below [threshold] (noise,
/// JPEG grain) are left alone so only real edges get crisper.
img.Image _unsharpLuma(
  img.Image src, {
  double amount = 0.5,
  int threshold = 5,
}) {
  final w = src.width;
  final h = src.height;
  if (w < 3 || h < 3) return src;
  final out = img.Image.from(src);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final c = src.getPixel(x, y);
      double blurOf(int ch) {
        double v(int xx, int yy) {
          final p = src.getPixel(xx, yy);
          return ch == 0
              ? p.r.toDouble()
              : (ch == 1 ? p.g.toDouble() : p.b.toDouble());
        }

        return (v(x - 1, y - 1) +
                2 * v(x, y - 1) +
                v(x + 1, y - 1) +
                2 * v(x - 1, y) +
                4 * v(x, y) +
                2 * v(x + 1, y) +
                v(x - 1, y + 1) +
                2 * v(x, y + 1) +
                v(x + 1, y + 1)) /
            16.0;
      }

      final br = blurOf(0), bg = blurOf(1), bb = blurOf(2);
      final dr = c.r - br, dg = c.g - bg, db = c.b - bb;
      final strength = (0.299 * dr + 0.587 * dg + 0.114 * db).abs();
      if (strength < threshold) continue;
      out.setPixelRgb(
        x,
        y,
        (c.r + dr * amount).round().clamp(0, 255),
        (c.g + dg * amount).round().clamp(0, 255),
        (c.b + db * amount).round().clamp(0, 255),
      );
    }
  }
  return out;
}

img.Image _applySauvolaBw(img.Image src) {
  final w = src.width;
  final h = src.height;
  final stride = w + 1;
  final intSum = Float64List(stride * (h + 1));
  final intSumSq = Float64List(stride * (h + 1));
  final lum = Uint8List(w * h);

  for (var y = 0; y < h; y++) {
    var rowSum = 0.0;
    var rowSumSq = 0.0;
    final currRow = (y + 1) * stride;
    final prevRow = y * stride;
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      final l = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(0, 255);
      lum[y * w + x] = l;
      rowSum += l;
      rowSumSq += l * l;
      intSum[currRow + x + 1] = intSum[prevRow + x + 1] + rowSum;
      intSumSq[currRow + x + 1] = intSumSq[prevRow + x + 1] + rowSumSq;
    }
  }

  final win = math.min(35, math.max(19, (math.min(w, h) ~/ 18) | 1));
  final half = win ~/ 2;
  const k = 0.20;
  const dynamicRange = 128.0;

  final out = img.Image(width: w, height: h, numChannels: 3);
  for (var y = 0; y < h; y++) {
    final y0 = math.max(0, y - half);
    final y1 = math.min(h - 1, y + half);
    for (var x = 0; x < w; x++) {
      final x0 = math.max(0, x - half);
      final x1 = math.min(w - 1, x + half);
      final count = (x1 - x0 + 1) * (y1 - y0 + 1);

      final s =
          intSum[(y1 + 1) * stride + (x1 + 1)] -
          intSum[y0 * stride + (x1 + 1)] -
          intSum[(y1 + 1) * stride + x0] +
          intSum[y0 * stride + x0];
      final sSq =
          intSumSq[(y1 + 1) * stride + (x1 + 1)] -
          intSumSq[y0 * stride + (x1 + 1)] -
          intSumSq[(y1 + 1) * stride + x0] +
          intSumSq[y0 * stride + x0];

      final mean = s / count;
      final variance = math.max(0.0, (sSq / count) - mean * mean);
      final std = math.sqrt(variance);
      final threshold = mean * (1.0 + k * ((std / dynamicRange) - 1.0));
      final luma = lum[y * w + x];
      // Preserve solid bold ink interiors where local std approaches 0.
      // Soft edge around the threshold keeps thin strokes smooth instead of
      // jagged or broken.
      final int val;
      if (luma < 55 && mean < 95) {
        val = 0;
      } else {
        val = ((luma - threshold + 10) * 255 / 20).round().clamp(0, 255);
      }
      out.setPixelRgb(x, y, val, val, val);
    }
  }
  return out;
}

/// 80th percentile of luminance (sampled), kept in the bright half.
double _paperLevel(img.Image image) {
  final hist = Int32List(256);
  var total = 0;
  final step = math.max(1, math.max(image.width, image.height) ~/ 300);
  for (var y = 0; y < image.height; y += step) {
    for (var x = 0; x < image.width; x += step) {
      final p = image.getPixel(x, y);
      hist[(0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(0, 255)]++;
      total++;
    }
  }
  var acc = 0;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (acc >= total * 0.8) return math.max(128, i).toDouble();
  }
  return 255;
}

void _applyBrightnessContrastInPlace(
  img.Image image, {
  required double brightness,
  required double contrast,
  required double pivot,
}) {
  // Contrast pivots on the paper level, so paper keeps its brightness while
  // ink gets darker or lighter.
  final offset = brightness.clamp(-1.0, 1.0) * 128.0;
  final factor = contrast.clamp(0.5, 2.0);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final p = image.getPixel(x, y);
      final r = ((p.r - pivot) * factor + pivot + offset).round().clamp(0, 255);
      final g = ((p.g - pivot) * factor + pivot + offset).round().clamp(0, 255);
      final b = ((p.b - pivot) * factor + pivot + offset).round().clamp(0, 255);
      image.setPixelRgb(x, y, r, g, b);
    }
  }
}
