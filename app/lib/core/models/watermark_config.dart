import 'package:flutter/foundation.dart';

/// Watermark configuration applied during PDF rendering/flattening.
@immutable
class WatermarkConfig {
  const WatermarkConfig({
    this.enabled = false,
    this.text = 'CONFIDENTIAL',
    this.opacity = 0.2,
    this.angleDegrees = -35.0,
    this.fontSize = 32.0,
    this.tiled = false,
    this.colorHex = 0xFF334155,
  });

  factory WatermarkConfig.fromJson(Map<String, dynamic> json) {
    return WatermarkConfig(
      enabled: json['enabled'] as bool? ?? false,
      text: json['text'] as String? ?? 'CONFIDENTIAL',
      opacity: (json['opacity'] as num? ?? 0.2).toDouble(),
      angleDegrees: (json['angleDegrees'] as num? ?? -35.0).toDouble(),
      fontSize: (json['fontSize'] as num? ?? 32.0).toDouble(),
      tiled: json['tiled'] as bool? ?? false,
      colorHex: json['colorHex'] as int? ?? 0xFF334155,
    );
  }

  final bool enabled;
  final String text;
  final double opacity;
  final double angleDegrees;
  final double fontSize;
  final bool tiled;
  final int colorHex;

  WatermarkConfig copyWith({
    bool? enabled,
    String? text,
    double? opacity,
    double? angleDegrees,
    double? fontSize,
    bool? tiled,
    int? colorHex,
  }) {
    return WatermarkConfig(
      enabled: enabled ?? this.enabled,
      text: text ?? this.text,
      opacity: opacity ?? this.opacity,
      angleDegrees: angleDegrees ?? this.angleDegrees,
      fontSize: fontSize ?? this.fontSize,
      tiled: tiled ?? this.tiled,
      colorHex: colorHex ?? this.colorHex,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'text': text,
    'opacity': opacity,
    'angleDegrees': angleDegrees,
    'fontSize': fontSize,
    'tiled': tiled,
    'colorHex': colorHex,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WatermarkConfig &&
          enabled == other.enabled &&
          text == other.text &&
          opacity == other.opacity &&
          angleDegrees == other.angleDegrees &&
          fontSize == other.fontSize &&
          tiled == other.tiled &&
          colorHex == other.colorHex;

  @override
  int get hashCode => Object.hash(
    enabled,
    text,
    opacity,
    angleDegrees,
    fontSize,
    tiled,
    colorHex,
  );
}
