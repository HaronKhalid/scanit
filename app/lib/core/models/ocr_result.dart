import 'package:flutter/foundation.dart';

import 'enhancement_params.dart';

/// Recognized OCR word with normalized `[0.0, 1.0]` bounding box.
@immutable
class OcrWordBox {
  const OcrWordBox({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.confidence,
    this.isRtl = false,
  });

  factory OcrWordBox.fromJson(Map<String, dynamic> json) {
    return OcrWordBox(
      text: json['text'] as String,
      left: (json['left'] as num).toDouble(),
      top: (json['top'] as num).toDouble(),
      right: (json['right'] as num).toDouble(),
      bottom: (json['bottom'] as num).toDouble(),
      confidence: (json['confidence'] as num).toDouble(),
      isRtl: json['isRtl'] as bool? ?? false,
    );
  }

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double confidence;
  final bool isRtl;

  double get width => (right - left).clamp(0.0, 1.0);
  double get height => (bottom - top).clamp(0.0, 1.0);

  OcrWordBox copyWith({
    String? text,
    double? left,
    double? top,
    double? right,
    double? bottom,
    double? confidence,
    bool? isRtl,
  }) {
    return OcrWordBox(
      text: text ?? this.text,
      left: left ?? this.left,
      top: top ?? this.top,
      right: right ?? this.right,
      bottom: bottom ?? this.bottom,
      confidence: confidence ?? this.confidence,
      isRtl: isRtl ?? this.isRtl,
    );
  }

  Map<String, dynamic> toJson() => {
    'text': text,
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
    'confidence': confidence,
    'isRtl': isRtl,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OcrWordBox &&
          text == other.text &&
          left == other.left &&
          top == other.top &&
          right == other.right &&
          bottom == other.bottom &&
          confidence == other.confidence &&
          isRtl == other.isRtl;

  @override
  int get hashCode =>
      Object.hash(text, left, top, right, bottom, confidence, isRtl);
}

/// Complete offline OCR result for a single page.
@immutable
class OcrPageResult {
  const OcrPageResult({
    required this.language,
    required this.fullText,
    required this.words,
    required this.durationMs,
  });

  factory OcrPageResult.fromJson(Map<String, dynamic> json) {
    final rawWords = json['words'] as List<dynamic>? ?? const [];
    return OcrPageResult(
      language: OcrLanguage.fromCode(json['language'] as String?),
      fullText: json['fullText'] as String? ?? '',
      words: rawWords
          .map((e) => OcrWordBox.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      durationMs: json['durationMs'] as int? ?? 0,
    );
  }

  final OcrLanguage language;
  final String fullText;
  final List<OcrWordBox> words;
  final int durationMs;

  OcrPageResult copyWith({
    OcrLanguage? language,
    String? fullText,
    List<OcrWordBox>? words,
    int? durationMs,
  }) {
    return OcrPageResult(
      language: language ?? this.language,
      fullText: fullText ?? this.fullText,
      words: words ?? this.words,
      durationMs: durationMs ?? this.durationMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'language': language.tessCode,
    'fullText': fullText,
    'words': words.map((w) => w.toJson()).toList(growable: false),
    'durationMs': durationMs,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OcrPageResult &&
          language == other.language &&
          fullText == other.fullText &&
          listEquals(words, other.words) &&
          durationMs == other.durationMs;

  @override
  int get hashCode =>
      Object.hash(language, fullText, Object.hashAll(words), durationMs);
}
