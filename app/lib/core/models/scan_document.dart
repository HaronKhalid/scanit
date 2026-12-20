import 'package:flutter/foundation.dart';

/// Origin type for a document in the ScanIt library.
enum DocumentSourceType {
  scan,
  importedPdf,
  importedImage,

  /// Word/PowerPoint/Excel/OpenDocument/text file kept in its original
  /// format and shown in the in-app viewer.
  importedOffice;

  static DocumentSourceType fromName(String? value) {
    return DocumentSourceType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DocumentSourceType.scan,
    );
  }
}

/// Top-level document metadata stored in SQLite.
@immutable
class ScanDocument {
  const ScanDocument({
    required this.id,
    required this.title,
    this.folderId,
    required this.sourceType,
    this.importedPdfRelPath,
    required this.pageCount,
    required this.byteSize,
    this.thumbnailRelPath,
    this.ocrTextCache = '',
    required this.createdAt,
    required this.updatedAt,
  });

  factory ScanDocument.fromJson(Map<String, dynamic> json) {
    return ScanDocument(
      id: json['id'] as String,
      title: json['title'] as String,
      folderId: json['folderId'] as String?,
      sourceType: DocumentSourceType.fromName(json['sourceType'] as String?),
      importedPdfRelPath: json['importedPdfRelPath'] as String?,
      pageCount: json['pageCount'] as int,
      byteSize: json['byteSize'] as int,
      thumbnailRelPath: json['thumbnailRelPath'] as String?,
      ocrTextCache: json['ocrTextCache'] as String? ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(json['updatedAt'] as int),
    );
  }

  final String id;
  final String title;
  final String? folderId;
  final DocumentSourceType sourceType;
  final String? importedPdfRelPath;
  final int pageCount;
  final int byteSize;
  final String? thumbnailRelPath;
  final String ocrTextCache;
  final DateTime createdAt;
  final DateTime updatedAt;

  ScanDocument copyWith({
    String? id,
    String? title,
    String? folderId,
    bool clearFolderId = false,
    DocumentSourceType? sourceType,
    String? importedPdfRelPath,
    bool clearImportedPdfRelPath = false,
    int? pageCount,
    int? byteSize,
    String? thumbnailRelPath,
    bool clearThumbnailRelPath = false,
    String? ocrTextCache,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ScanDocument(
      id: id ?? this.id,
      title: title ?? this.title,
      folderId: clearFolderId ? null : (folderId ?? this.folderId),
      sourceType: sourceType ?? this.sourceType,
      importedPdfRelPath: clearImportedPdfRelPath
          ? null
          : (importedPdfRelPath ?? this.importedPdfRelPath),
      pageCount: pageCount ?? this.pageCount,
      byteSize: byteSize ?? this.byteSize,
      thumbnailRelPath: clearThumbnailRelPath
          ? null
          : (thumbnailRelPath ?? this.thumbnailRelPath),
      ocrTextCache: ocrTextCache ?? this.ocrTextCache,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'folderId': folderId,
    'sourceType': sourceType.name,
    'importedPdfRelPath': importedPdfRelPath,
    'pageCount': pageCount,
    'byteSize': byteSize,
    'thumbnailRelPath': thumbnailRelPath,
    'ocrTextCache': ocrTextCache,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScanDocument &&
          id == other.id &&
          title == other.title &&
          folderId == other.folderId &&
          sourceType == other.sourceType &&
          importedPdfRelPath == other.importedPdfRelPath &&
          pageCount == other.pageCount &&
          byteSize == other.byteSize &&
          thumbnailRelPath == other.thumbnailRelPath &&
          ocrTextCache == other.ocrTextCache &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    folderId,
    sourceType,
    importedPdfRelPath,
    pageCount,
    byteSize,
    thumbnailRelPath,
    ocrTextCache,
    createdAt,
    updatedAt,
  );
}
