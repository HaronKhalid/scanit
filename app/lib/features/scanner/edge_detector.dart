import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/models/enhancement_params.dart';
import '../enhancement/image_pipeline.dart';

/// Smoothed live quadrilateral edge detector for camera preview frames.
class EdgeDetector {
  EdgeDetector({
    this.smoothingAlpha = 0.35,
    this.maxMissedFramesBeforeClear = 3,
    this.lockStabilityThreshold = 0.025,
    this.minConsecutiveStableFrames = 2,
    Future<QuadPoints?> Function(
      Uint8List bytes, {
      int? width,
      int? height,
      int? rowStride,
      ImageBufferFormat format,
    })?
    detectorOverride,
  }) : _detectFn = detectorOverride ?? detectDocumentQuad;

  final double smoothingAlpha;
  final int maxMissedFramesBeforeClear;
  final double lockStabilityThreshold;
  final int minConsecutiveStableFrames;
  final Future<QuadPoints?> Function(
    Uint8List bytes, {
    int? width,
    int? height,
    int? rowStride,
    ImageBufferFormat format,
  })
  _detectFn;

  QuadPoints? _smoothedQuad;
  int _missedFrames = 0;
  int _stableFrames = 0;

  QuadPoints? get smoothedQuad => _smoothedQuad;
  bool get isStableLock =>
      _smoothedQuad != null && _stableFrames >= minConsecutiveStableFrames;

  void reset() {
    _smoothedQuad = null;
    _missedFrames = 0;
    _stableFrames = 0;
  }

  /// Processes a raw CameraX `lumaY8` plane in a background [Isolate] and
  /// updates the EMA-smoothed quadrilateral.
  Future<QuadPoints?> processLumaFrame({
    required Uint8List lumaBytes,
    required int width,
    required int height,
    required int rowStride,
  }) async {
    final raw = await _detectFn(
      lumaBytes,
      width: width,
      height: height,
      rowStride: rowStride,
      format: ImageBufferFormat.lumaY8,
    );

    if (raw == null) {
      _missedFrames++;
      _stableFrames = 0;
      if (_missedFrames >= maxMissedFramesBeforeClear) {
        _smoothedQuad = null;
      }
      return _smoothedQuad;
    }

    _missedFrames = 0;
    final prev = _smoothedQuad;
    if (prev == null) {
      _smoothedQuad = raw;
      _stableFrames = 1;
      return _smoothedQuad;
    }

    final maxDelta = _maxCornerDelta(prev, raw);
    if (maxDelta > 0.25) {
      // Scene jumped significantly: snap cleanly instead of lagging.
      _smoothedQuad = raw;
      _stableFrames = 1;
    } else {
      _smoothedQuad = _lerpQuad(prev, raw, smoothingAlpha);
      if (maxDelta <= lockStabilityThreshold) {
        _stableFrames++;
      } else {
        _stableFrames = 1;
      }
    }
    return _smoothedQuad;
  }

  static double _maxCornerDelta(QuadPoints a, QuadPoints b) {
    final ac = a.corners;
    final bc = b.corners;
    var maxD = 0.0;
    for (var i = 0; i < 4; i++) {
      final d = math.sqrt(
        (ac[i].x - bc[i].x) * (ac[i].x - bc[i].x) +
            (ac[i].y - bc[i].y) * (ac[i].y - bc[i].y),
      );
      if (d > maxD) maxD = d;
    }
    return maxD;
  }

  static QuadPoints _lerpQuad(QuadPoints a, QuadPoints b, double t) {
    NormPoint lerpPt(NormPoint p, NormPoint q) =>
        NormPoint(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t);
    return QuadPoints(
      topLeft: lerpPt(a.topLeft, b.topLeft),
      topRight: lerpPt(a.topRight, b.topRight),
      bottomRight: lerpPt(a.bottomRight, b.bottomRight),
      bottomLeft: lerpPt(a.bottomLeft, b.bottomLeft),
    );
  }
}
