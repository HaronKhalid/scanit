import 'package:flutter/foundation.dart';

import 'enhancement_params.dart';

/// Individual page belonging to a [ScanDocument].
@immutable
class ScanPage {
  const ScanPage({
    required this.id,
    required this.documentId,
    required this.pageIndex,
    required this.originalRelPath,
    required this.processedRelPath,
    required this.thumbnailRelPath,
    required this.width,
    required this.height,
    this.enhancement = const EnhancementParams(),
    this.ocrJsonRelPath,
    this.ocrPlainText = '',
    this.annotationsJson = '[]',
  });

  factory ScanPage.fromJson(Map<String, dynamic> json) {
    return ScanPage(
      id: json['id'] as String,
      documentId: json['documentId'] as String,
      pageIndex: json['pageIndex'] as int,
      originalRelPath: json['originalRelPath'] as String,
      processedRelPath: json['processedRelPath'] as String,
      thumbnailRelPath: json['thumbnailRelPath'] as String,
      width: json['width'] as int,
      height: json['height'] as int,
      enhancement: json['enhancement'] is Map<String, dynamic>
          ? EnhancementParams.fromJson(
              json['enhancement'] as Map<String, dynamic>,
            )
          : const EnhancementParams(),
      ocrJsonRelPath: json['ocrJsonRelPath'] as String?,
      ocrPlainText: json['ocrPlainText'] as String? ?? '',
      annotationsJson: json['annotationsJson'] as String? ?? '[]',
    );
  }

  final String id;
  final String documentId;
  final int pageIndex;
  final String originalRelPath;
  final String processedRelPath;
  final String thumbnailRelPath;
  final int width;
  final int height;
  final EnhancementParams enhancement;
  final String? ocrJsonRelPath;
  final String ocrPlainText;
  final String annotationsJson;

  ScanPage copyWith({
    String? id,
    String? documentId,
    int? pageIndex,
    String? originalRelPath,
    String? processedRelPath,
    String? thumbnailRelPath,
    int? width,
    int? height,
    EnhancementParams? enhancement,
    String? ocrJsonRelPath,
    bool clearOcrJsonRelPath = false,
    String? ocrPlainText,
    String? annotationsJson,
  }) {
    return ScanPage(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      pageIndex: pageIndex ?? this.pageIndex,
      originalRelPath: originalRelPath ?? this.originalRelPath,
      processedRelPath: processedRelPath ?? this.processedRelPath,
      thumbnailRelPath: thumbnailRelPath ?? this.thumbnailRelPath,
      width: width ?? this.width,
      height: height ?? this.height,
      enhancement: enhancement ?? this.enhancement,
      ocrJsonRelPath: clearOcrJsonRelPath
          ? null
          : (ocrJsonRelPath ?? this.ocrJsonRelPath),
      ocrPlainText: ocrPlainText ?? this.ocrPlainText,
      annotationsJson: annotationsJson ?? this.annotationsJson,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'documentId': documentId,
    'pageIndex': pageIndex,
    'originalRelPath': originalRelPath,
    'processedRelPath': processedRelPath,
    'thumbnailRelPath': thumbnailRelPath,
    'width': width,
    'height': height,
    'enhancement': enhancement.toJson(),
    'ocrJsonRelPath': ocrJsonRelPath,
    'ocrPlainText': ocrPlainText,
    'annotationsJson': annotationsJson,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScanPage &&
          id == other.id &&
          documentId == other.documentId &&
          pageIndex == other.pageIndex &&
          originalRelPath == other.originalRelPath &&
          processedRelPath == other.processedRelPath &&
          thumbnailRelPath == other.thumbnailRelPath &&
          width == other.width &&
          height == other.height &&
          enhancement == other.enhancement &&
          ocrJsonRelPath == other.ocrJsonRelPath &&
          ocrPlainText == other.ocrPlainText &&
          annotationsJson == other.annotationsJson;

  @override
  int get hashCode => Object.hash(
    id,
    documentId,
    pageIndex,
    originalRelPath,
    processedRelPath,
    thumbnailRelPath,
    width,
    height,
    enhancement,
    ocrJsonRelPath,
    ocrPlainText,
    annotationsJson,
  );
}
