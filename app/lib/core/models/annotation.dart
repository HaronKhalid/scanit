import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'enhancement_params.dart';

/// Normalized `[0.0, 1.0]` rectangle in page coordinates.
@immutable
class NormRect {
  const NormRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  factory NormRect.fromJson(Map<String, dynamic> json) {
    return NormRect(
      left: (json['left'] as num).toDouble(),
      top: (json['top'] as num).toDouble(),
      right: (json['right'] as num).toDouble(),
      bottom: (json['bottom'] as num).toDouble(),
    );
  }

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;

  Map<String, dynamic> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NormRect &&
          left == other.left &&
          top == other.top &&
          right == other.right &&
          bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// Vector stroke consisting of normalized points.
@immutable
class InkStroke {
  const InkStroke(this.points);

  factory InkStroke.fromJson(Map<String, dynamic> json) {
    final pts = json['points'] as List<dynamic>? ?? const [];
    return InkStroke(
      pts
          .map((e) => NormPoint.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  final List<NormPoint> points;

  Map<String, dynamic> toJson() => {
    'points': points.map((p) => p.toJson()).toList(growable: false),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InkStroke && listEquals(points, other.points);

  @override
  int get hashCode => Object.hashAll(points);
}

enum AnnotationShapeType {
  rectangle,
  arrow;

  static AnnotationShapeType fromName(String? value) {
    return AnnotationShapeType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AnnotationShapeType.rectangle,
    );
  }
}

/// Polymorphic sealed hierarchy for page annotations.
@immutable
sealed class PageAnnotation {
  const PageAnnotation({required this.id});

  factory PageAnnotation.fromJson(Map<String, dynamic> json) {
    return switch (json['type'] as String?) {
      'highlight' => HighlightAnnotation.fromJson(json),
      'ink' => InkAnnotation.fromJson(json),
      'text' => TextAnnotation.fromJson(json),
      'shape' => ShapeAnnotation.fromJson(json),
      'signature' => SignatureAnnotation.fromJson(json),
      final other => throw FormatException('Unknown annotation type: $other'),
    };
  }

  static List<PageAnnotation> listFromJsonString(String raw) {
    if (raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => PageAnnotation.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  static String listToJsonString(List<PageAnnotation> annotations) {
    return jsonEncode(
      annotations.map((a) => a.toJson()).toList(growable: false),
    );
  }

  final String id;

  Map<String, dynamic> toJson();
}

@immutable
final class HighlightAnnotation extends PageAnnotation {
  const HighlightAnnotation({
    required super.id,
    required this.rects,
    required this.colorHex,
    this.opacity = 0.42,
  });

  factory HighlightAnnotation.fromJson(Map<String, dynamic> json) {
    final rawRects = json['rects'] as List<dynamic>? ?? const [];
    return HighlightAnnotation(
      id: json['id'] as String,
      rects: rawRects
          .map((e) => NormRect.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      colorHex: json['colorHex'] as int,
      opacity: (json['opacity'] as num? ?? 0.42).toDouble(),
    );
  }

  final List<NormRect> rects;
  final int colorHex;
  final double opacity;

  HighlightAnnotation copyWith({
    String? id,
    List<NormRect>? rects,
    int? colorHex,
    double? opacity,
  }) {
    return HighlightAnnotation(
      id: id ?? this.id,
      rects: rects ?? this.rects,
      colorHex: colorHex ?? this.colorHex,
      opacity: opacity ?? this.opacity,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'type': 'highlight',
    'id': id,
    'rects': rects.map((r) => r.toJson()).toList(growable: false),
    'colorHex': colorHex,
    'opacity': opacity,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HighlightAnnotation &&
          id == other.id &&
          listEquals(rects, other.rects) &&
          colorHex == other.colorHex &&
          opacity == other.opacity;

  @override
  int get hashCode =>
      Object.hash('highlight', id, Object.hashAll(rects), colorHex, opacity);
}

@immutable
final class InkAnnotation extends PageAnnotation {
  const InkAnnotation({
    required super.id,
    required this.strokes,
    required this.colorHex,
    this.strokeWidth = 3.0,
  });

  factory InkAnnotation.fromJson(Map<String, dynamic> json) {
    final rawStrokes = json['strokes'] as List<dynamic>? ?? const [];
    return InkAnnotation(
      id: json['id'] as String,
      strokes: rawStrokes
          .map((e) => InkStroke.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      colorHex: json['colorHex'] as int,
      strokeWidth: (json['strokeWidth'] as num? ?? 3.0).toDouble(),
    );
  }

  final List<InkStroke> strokes;
  final int colorHex;
  final double strokeWidth;

  InkAnnotation copyWith({
    String? id,
    List<InkStroke>? strokes,
    int? colorHex,
    double? strokeWidth,
  }) {
    return InkAnnotation(
      id: id ?? this.id,
      strokes: strokes ?? this.strokes,
      colorHex: colorHex ?? this.colorHex,
      strokeWidth: strokeWidth ?? this.strokeWidth,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'type': 'ink',
    'id': id,
    'strokes': strokes.map((s) => s.toJson()).toList(growable: false),
    'colorHex': colorHex,
    'strokeWidth': strokeWidth,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InkAnnotation &&
          id == other.id &&
          listEquals(strokes, other.strokes) &&
          colorHex == other.colorHex &&
          strokeWidth == other.strokeWidth;

  @override
  int get hashCode =>
      Object.hash('ink', id, Object.hashAll(strokes), colorHex, strokeWidth);
}

@immutable
final class TextAnnotation extends PageAnnotation {
  const TextAnnotation({
    required super.id,
    required this.text,
    required this.x,
    required this.y,
    this.fontSize = 14.0,
    required this.colorHex,
    this.isRtl = false,
  });

  factory TextAnnotation.fromJson(Map<String, dynamic> json) {
    return TextAnnotation(
      id: json['id'] as String,
      text: json['text'] as String,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      fontSize: (json['fontSize'] as num? ?? 14.0).toDouble(),
      colorHex: json['colorHex'] as int,
      isRtl: json['isRtl'] as bool? ?? false,
    );
  }

  final String text;
  final double x;
  final double y;
  final double fontSize;
  final int colorHex;
  final bool isRtl;

  TextAnnotation copyWith({
    String? id,
    String? text,
    double? x,
    double? y,
    double? fontSize,
    int? colorHex,
    bool? isRtl,
  }) {
    return TextAnnotation(
      id: id ?? this.id,
      text: text ?? this.text,
      x: x ?? this.x,
      y: y ?? this.y,
      fontSize: fontSize ?? this.fontSize,
      colorHex: colorHex ?? this.colorHex,
      isRtl: isRtl ?? this.isRtl,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'type': 'text',
    'id': id,
    'text': text,
    'x': x,
    'y': y,
    'fontSize': fontSize,
    'colorHex': colorHex,
    'isRtl': isRtl,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TextAnnotation &&
          id == other.id &&
          text == other.text &&
          x == other.x &&
          y == other.y &&
          fontSize == other.fontSize &&
          colorHex == other.colorHex &&
          isRtl == other.isRtl;

  @override
  int get hashCode =>
      Object.hash('text', id, text, x, y, fontSize, colorHex, isRtl);
}

@immutable
final class ShapeAnnotation extends PageAnnotation {
  const ShapeAnnotation({
    required super.id,
    required this.shapeType,
    required this.rect,
    required this.colorHex,
    this.strokeWidth = 2.5,
  });

  factory ShapeAnnotation.fromJson(Map<String, dynamic> json) {
    return ShapeAnnotation(
      id: json['id'] as String,
      shapeType: AnnotationShapeType.fromName(json['shapeType'] as String?),
      rect: NormRect.fromJson(json['rect'] as Map<String, dynamic>),
      colorHex: json['colorHex'] as int,
      strokeWidth: (json['strokeWidth'] as num? ?? 2.5).toDouble(),
    );
  }

  final AnnotationShapeType shapeType;
  final NormRect rect;
  final int colorHex;
  final double strokeWidth;

  ShapeAnnotation copyWith({
    String? id,
    AnnotationShapeType? shapeType,
    NormRect? rect,
    int? colorHex,
    double? strokeWidth,
  }) {
    return ShapeAnnotation(
      id: id ?? this.id,
      shapeType: shapeType ?? this.shapeType,
      rect: rect ?? this.rect,
      colorHex: colorHex ?? this.colorHex,
      strokeWidth: strokeWidth ?? this.strokeWidth,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'type': 'shape',
    'id': id,
    'shapeType': shapeType.name,
    'rect': rect.toJson(),
    'colorHex': colorHex,
    'strokeWidth': strokeWidth,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShapeAnnotation &&
          id == other.id &&
          shapeType == other.shapeType &&
          rect == other.rect &&
          colorHex == other.colorHex &&
          strokeWidth == other.strokeWidth;

  @override
  int get hashCode =>
      Object.hash('shape', id, shapeType, rect, colorHex, strokeWidth);
}

@immutable
final class SignatureAnnotation extends PageAnnotation {
  const SignatureAnnotation({
    required super.id,
    required this.signatureAssetId,
    required this.rect,
  });

  factory SignatureAnnotation.fromJson(Map<String, dynamic> json) {
    return SignatureAnnotation(
      id: json['id'] as String,
      signatureAssetId: json['signatureAssetId'] as String,
      rect: NormRect.fromJson(json['rect'] as Map<String, dynamic>),
    );
  }

  final String signatureAssetId;
  final NormRect rect;

  SignatureAnnotation copyWith({
    String? id,
    String? signatureAssetId,
    NormRect? rect,
  }) {
    return SignatureAnnotation(
      id: id ?? this.id,
      signatureAssetId: signatureAssetId ?? this.signatureAssetId,
      rect: rect ?? this.rect,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'type': 'signature',
    'id': id,
    'signatureAssetId': signatureAssetId,
    'rect': rect.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SignatureAnnotation &&
          id == other.id &&
          signatureAssetId == other.signatureAssetId &&
          rect == other.rect;

  @override
  int get hashCode => Object.hash('signature', id, signatureAssetId, rect);
}
