import 'package:flutter/foundation.dart';

/// Output scan quality presets controlling max pixel dimension and JPEG quality.
enum ScanQuality {
  low(maxDim: 1200, jpegQuality: 70),
  medium(maxDim: 1800, jpegQuality: 82),
  high(maxDim: 2480, jpegQuality: 92),
  original(maxDim: 0, jpegQuality: 95);

  const ScanQuality({required this.maxDim, required this.jpegQuality});

  final int maxDim;
  final int jpegQuality;

  static ScanQuality fromName(String? value) {
    return ScanQuality.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ScanQuality.high,
    );
  }
}

/// Image enhancement filter presets.
enum FilterPreset {
  original,
  bw,
  grayscale,
  color,
  magic,

  /// Whiteboard: evens out lighting to a white board and boosts marker ink.
  whiteboard,

  /// Natural colours with shadows and uneven lighting removed.
  noShadow,

  /// Rich, saturated colours for coloured documents, flyers and charts.
  vivid,

  /// Strong local contrast for faded receipts and light print (grayscale).
  sharpText;

  static FilterPreset fromName(String? value) {
    return FilterPreset.values.firstWhere(
      (e) => e.name == value,
      orElse: () => FilterPreset.magic,
    );
  }
}

/// Supported offline Tesseract OCR language configurations.
enum OcrLanguage {
  eng('eng'),
  urd('urd'),
  engUrd('eng+urd');

  const OcrLanguage(this.tessCode);

  final String tessCode;

  static OcrLanguage fromCode(String? value) {
    return OcrLanguage.values.firstWhere(
      (e) => e.tessCode == value || e.name == value,
      orElse: () => OcrLanguage.eng,
    );
  }
}

/// Normalized 2D point in `[0.0, 1.0]` image-relative coordinates.
@immutable
class NormPoint {
  const NormPoint(this.x, this.y);

  factory NormPoint.fromJson(Map<String, dynamic> json) {
    return NormPoint(
      (json['x'] as num).toDouble(),
      (json['y'] as num).toDouble(),
    );
  }

  final double x;
  final double y;

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NormPoint && x == other.x && y == other.y;

  @override
  int get hashCode => Object.hash(x, y);
}

/// Four normalized quadrilateral corners `[topLeft, topRight, bottomRight, bottomLeft]`.
@immutable
class QuadPoints {
  const QuadPoints({
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
  });

  factory QuadPoints.fromJson(Map<String, dynamic> json) {
    return QuadPoints(
      topLeft: NormPoint.fromJson(json['topLeft'] as Map<String, dynamic>),
      topRight: NormPoint.fromJson(json['topRight'] as Map<String, dynamic>),
      bottomRight: NormPoint.fromJson(
        json['bottomRight'] as Map<String, dynamic>,
      ),
      bottomLeft: NormPoint.fromJson(
        json['bottomLeft'] as Map<String, dynamic>,
      ),
    );
  }

  static const QuadPoints fullFrame = QuadPoints(
    topLeft: NormPoint(0, 0),
    topRight: NormPoint(1, 0),
    bottomRight: NormPoint(1, 1),
    bottomLeft: NormPoint(0, 1),
  );

  final NormPoint topLeft;
  final NormPoint topRight;
  final NormPoint bottomRight;
  final NormPoint bottomLeft;

  List<NormPoint> get corners => [topLeft, topRight, bottomRight, bottomLeft];

  bool get isFullFrame => this == fullFrame;

  QuadPoints copyWith({
    NormPoint? topLeft,
    NormPoint? topRight,
    NormPoint? bottomRight,
    NormPoint? bottomLeft,
  }) {
    return QuadPoints(
      topLeft: topLeft ?? this.topLeft,
      topRight: topRight ?? this.topRight,
      bottomRight: bottomRight ?? this.bottomRight,
      bottomLeft: bottomLeft ?? this.bottomLeft,
    );
  }

  Map<String, dynamic> toJson() => {
    'topLeft': topLeft.toJson(),
    'topRight': topRight.toJson(),
    'bottomRight': bottomRight.toJson(),
    'bottomLeft': bottomLeft.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QuadPoints &&
          topLeft == other.topLeft &&
          topRight == other.topRight &&
          bottomRight == other.bottomRight &&
          bottomLeft == other.bottomLeft;

  @override
  int get hashCode => Object.hash(topLeft, topRight, bottomRight, bottomLeft);
}

/// Non-destructive per-page enhancement parameters.
@immutable
class EnhancementParams {
  const EnhancementParams({
    this.filter = FilterPreset.magic,
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.rotationQuarterTurns = 0,
    this.fineSkewDegrees = 0.0,
    this.autoDeskew = false,
    this.shadowRemoval = true,
    this.cropQuad = QuadPoints.fullFrame,
  });

  factory EnhancementParams.fromJson(Map<String, dynamic> json) {
    return EnhancementParams(
      filter: FilterPreset.fromName(json['filter'] as String?),
      brightness: (json['brightness'] as num? ?? 0.0).toDouble(),
      contrast: (json['contrast'] as num? ?? 1.0).toDouble(),
      rotationQuarterTurns: (json['rotationQuarterTurns'] as int? ?? 0) % 4,
      fineSkewDegrees: (json['fineSkewDegrees'] as num? ?? 0.0).toDouble(),
      autoDeskew: json['autoDeskew'] as bool? ?? false,
      shadowRemoval: json['shadowRemoval'] as bool? ?? true,
      cropQuad: json['cropQuad'] is Map<String, dynamic>
          ? QuadPoints.fromJson(json['cropQuad'] as Map<String, dynamic>)
          : QuadPoints.fullFrame,
    );
  }

  final FilterPreset filter;
  final double brightness;
  final double contrast;
  final int rotationQuarterTurns;
  final double fineSkewDegrees;
  final bool autoDeskew;
  final bool shadowRemoval;
  final QuadPoints cropQuad;

  EnhancementParams copyWith({
    FilterPreset? filter,
    double? brightness,
    double? contrast,
    int? rotationQuarterTurns,
    double? fineSkewDegrees,
    bool? autoDeskew,
    bool? shadowRemoval,
    QuadPoints? cropQuad,
  }) {
    return EnhancementParams(
      filter: filter ?? this.filter,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      rotationQuarterTurns:
          (rotationQuarterTurns ?? this.rotationQuarterTurns) % 4,
      fineSkewDegrees: fineSkewDegrees ?? this.fineSkewDegrees,
      autoDeskew: autoDeskew ?? this.autoDeskew,
      shadowRemoval: shadowRemoval ?? this.shadowRemoval,
      cropQuad: cropQuad ?? this.cropQuad,
    );
  }

  Map<String, dynamic> toJson() => {
    'filter': filter.name,
    'brightness': brightness,
    'contrast': contrast,
    'rotationQuarterTurns': rotationQuarterTurns,
    'fineSkewDegrees': fineSkewDegrees,
    'autoDeskew': autoDeskew,
    'shadowRemoval': shadowRemoval,
    'cropQuad': cropQuad.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EnhancementParams &&
          filter == other.filter &&
          brightness == other.brightness &&
          contrast == other.contrast &&
          rotationQuarterTurns == other.rotationQuarterTurns &&
          fineSkewDegrees == other.fineSkewDegrees &&
          autoDeskew == other.autoDeskew &&
          shadowRemoval == other.shadowRemoval &&
          cropQuad == other.cropQuad;

  @override
  int get hashCode => Object.hash(
    filter,
    brightness,
    contrast,
    rotationQuarterTurns,
    fineSkewDegrees,
    autoDeskew,
    shadowRemoval,
    cropQuad,
  );
}
