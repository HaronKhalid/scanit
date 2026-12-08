import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/models/enhancement_params.dart';
import '../enhancement/image_pipeline.dart';

/// Smoothed live quadrilateral edge detector for camera preview frames.
class EdgeDetector {
  EdgeDetector({
    this.smoothingAlpha = 0.35,
    this.maxMissedFramesBeforeClear = 2,
    this.lockStabilityThreshold = 0.025,
    this.minConsecutiveStableFrames = 2,
    this.minConsecutiveDetectionsBeforeShow = 2,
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
  final int minConsecutiveDetectionsBeforeShow;
  final Future<QuadPoints?> Function(
    Uint8List bytes, {
    int? width,
    int? height,
    int? rowStride,
    ImageBufferFormat format,
  })
  _detectFn;

  QuadPoints? _smoothedQuad;
  QuadPoints? _pendingQuad;
  int _pendingDetectionCount = 0;
  int _missedFrames = 0;
  int _stableFrames = 0;

  QuadPoints? get smoothedQuad => _smoothedQuad;
  bool get isStableLock =>
      _smoothedQuad != null && _stableFrames >= minConsecutiveStableFrames;

  void reset() {
    _smoothedQuad = null;
    _pendingQuad = null;
    _pendingDetectionCount = 0;
    _missedFrames = 0;
    _stableFrames = 0;
  }

  /// Rotates normalized [QuadPoints] clockwise by [quarterTurns] (90° steps)
  /// to map raw sensor coordinates into upright display coordinates.
  static QuadPoints rotateQuadClockwise(QuadPoints quad, int quarterTurns) {
    final turns = ((quarterTurns % 4) + 4) % 4;
    if (turns == 0) return quad;
    NormPoint rot90(NormPoint p) => NormPoint(1.0 - p.y, p.x);
    var current = quad;
    for (var i = 0; i < turns; i++) {
      current = QuadPoints(
        topLeft: rot90(current.bottomLeft),
        topRight: rot90(current.topLeft),
        bottomRight: rot90(current.topRight),
        bottomLeft: rot90(current.bottomRight),
      );
    }
    return current;
  }

  /// Processes a raw CameraX `lumaY8` plane in a background [Isolate] and
  /// updates the EMA-smoothed quadrilateral with appearance hysteresis.
  Future<QuadPoints?> processLumaFrame({
    required Uint8List lumaBytes,
    required int width,
    required int height,
    required int rowStride,
    int rotationQuarterTurns = 0,
  }) async {
    final detectedRaw = await _detectFn(
      lumaBytes,
      width: width,
      height: height,
      rowStride: rowStride,
      format: ImageBufferFormat.lumaY8,
    );
    final raw = detectedRaw == null
        ? null
        : rotateQuadClockwise(detectedRaw, rotationQuarterTurns);

    if (raw == null) {
      _pendingQuad = null;
      _pendingDetectionCount = 0;
      _stableFrames = 0;
      if (_smoothedQuad != null) {
        _missedFrames++;
        if (_missedFrames >= maxMissedFramesBeforeClear) {
          _smoothedQuad = null;
        }
      }
      return _smoothedQuad;
    }

    _missedFrames = 0;
    final prev = _smoothedQuad;
    if (prev == null) {
      if (minConsecutiveDetectionsBeforeShow <= 1) {
        _smoothedQuad = raw;
        _pendingQuad = null;
        _pendingDetectionCount = 0;
        _stableFrames = 1;
        return _smoothedQuad;
      }

      final pending = _pendingQuad;
      if (pending == null) {
        _pendingQuad = raw;
        _pendingDetectionCount = 1;
        return null;
      }

      final delta = _maxCornerDelta(pending, raw);
      if (delta > 0.25) {
        // Spurious jump: restart hysteresis count on the new candidate.
        _pendingQuad = raw;
        _pendingDetectionCount = 1;
        return null;
      }

      _pendingQuad = _lerpQuad(pending, raw, smoothingAlpha);
      _pendingDetectionCount++;
      if (_pendingDetectionCount >= minConsecutiveDetectionsBeforeShow) {
        _smoothedQuad = _pendingQuad;
        _pendingQuad = null;
        _pendingDetectionCount = 0;
        _stableFrames = delta <= lockStabilityThreshold ? 2 : 1;
        return _smoothedQuad;
      }
      return null;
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
