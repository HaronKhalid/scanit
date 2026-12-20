import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../models/models.dart';
import 'database_helper.dart';
import 'vault_storage.dart';

enum DocumentSortOrder { updatedDesc, nameAsc, sizeDesc, pageCountDesc }

/// Transactional repository managing folders, documents, pages, and signatures.
class LibraryRepository {
  LibraryRepository({
    required this._dbHelper,
    required VaultStorage vaultStorage,
  }) : _vault = vaultStorage;

  final DatabaseHelper _dbHelper;
  final VaultStorage _vault;

  // --- Folders ---

  Future<void> createFolder(Folder folder) async {
    final db = await _dbHelper.database;
    await db.insert(
      'folders',
      _folderToRow(folder),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateFolder(Folder folder) async {
    final db = await _dbHelper.database;
    await db.update(
      'folders',
      _folderToRow(folder),
      where: 'id = ?',
      whereArgs: [folder.id],
    );
  }

  Future<List<Folder>> listFolders() async {
    final db = await _dbHelper.database;
    final rows = await db.query('folders', orderBy: 'name COLLATE NOCASE ASC');
    return rows.map(_folderFromRow).toList(growable: false);
  }

  Future<void> renameFolder(String folderId, String newName) async {
    final db = await _dbHelper.database;
    await db.update(
      'folders',
      {'name': newName, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [folderId],
    );
  }

  Future<void> deleteFolder(String folderId) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.update(
        'documents',
        {'folder_id': null},
        where: 'folder_id = ?',
        whereArgs: [folderId],
      );
      await txn.delete('folders', where: 'id = ?', whereArgs: [folderId]);
    });
  }

  // --- Documents & Pages ---

  Future<void> insertDocumentWithPages(
    ScanDocument document,
    List<ScanPage> pages,
  ) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.insert(
        'documents',
        _documentToRow(document),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      for (final page in pages) {
        await txn.insert(
          'pages',
          _pageToRow(page),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<ScanDocument?> getDocument(String documentId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'documents',
      where: 'id = ?',
      whereArgs: [documentId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _documentFromRow(rows.first);
  }

  Future<List<ScanDocument>> listDocuments({
    String? folderId,
    String? searchQuery,
    DocumentSortOrder sortOrder = DocumentSortOrder.updatedDesc,
  }) async {
    final db = await _dbHelper.database;
    final whereClauses = <String>[];
    final whereArgs = <Object?>[];

    if (folderId != null) {
      whereClauses.add('folder_id = ?');
      whereArgs.add(folderId);
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final like = '%${searchQuery.trim()}%';
      whereClauses.add('(title LIKE ? OR ocr_text_cache LIKE ?)');
      whereArgs.addAll([like, like]);
    }

    final orderBy = switch (sortOrder) {
      DocumentSortOrder.updatedDesc => 'updated_at DESC',
      DocumentSortOrder.nameAsc => 'title COLLATE NOCASE ASC',
      DocumentSortOrder.sizeDesc => 'byte_size DESC',
      DocumentSortOrder.pageCountDesc => 'page_count DESC',
    };

    final rows = await db.query(
      'documents',
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: orderBy,
    );
    return rows.map(_documentFromRow).toList(growable: false);
  }

  Future<void> updateDocument(ScanDocument document) async {
    final db = await _dbHelper.database;
    await db.update(
      'documents',
      _documentToRow(document),
      where: 'id = ?',
      whereArgs: [document.id],
    );
  }

  Future<void> renameDocument(String documentId, String newTitle) async {
    final db = await _dbHelper.database;
    await db.update(
      'documents',
      {'title': newTitle, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  Future<void> moveDocumentToFolder(String documentId, String? folderId) async {
    final db = await _dbHelper.database;
    await db.update(
      'documents',
      {
        'folder_id': folderId,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  Future<void> deleteDocument(String documentId) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.delete('documents', where: 'id = ?', whereArgs: [documentId]);
    });
    await _vault.deleteDocumentDir(documentId);
  }

  Future<List<ScanPage>> getPagesForDocument(String documentId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'pages',
      where: 'document_id = ?',
      whereArgs: [documentId],
      orderBy: 'page_index ASC',
    );
    return rows.map(_pageFromRow).toList(growable: false);
  }

  Future<void> updatePage(ScanPage page) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.update(
        'pages',
        _pageToRow(page),
        where: 'id = ?',
        whereArgs: [page.id],
      );
      await _syncDocumentCachesTxn(txn, page.documentId);
    });
  }

  Future<void> reorderPages(
    String documentId,
    List<String> orderedPageIds,
  ) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      for (var i = 0; i < orderedPageIds.length; i++) {
        await txn.update(
          'pages',
          {'page_index': i},
          where: 'id = ? AND document_id = ?',
          whereArgs: [orderedPageIds[i], documentId],
        );
      }
      await txn.update(
        'documents',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [documentId],
      );
    });
  }

  Future<void> deletePage(String documentId, String pageId) async {
    final db = await _dbHelper.database;
    final pathsToDelete = <String>[];
    await db.transaction((txn) async {
      final rows = await txn.query(
        'pages',
        columns: [
          'original_rel_path',
          'processed_rel_path',
          'thumbnail_rel_path',
          'ocr_json_rel_path',
        ],
        where: 'id = ? AND document_id = ?',
        whereArgs: [pageId, documentId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final row = rows.first;
        for (final col in const [
          'original_rel_path',
          'processed_rel_path',
          'thumbnail_rel_path',
          'ocr_json_rel_path',
        ]) {
          final relPath = row[col] as String?;
          if (relPath != null && relPath.trim().isNotEmpty) {
            pathsToDelete.add(relPath);
          }
        }
      }
      await txn.delete(
        'pages',
        where: 'id = ? AND document_id = ?',
        whereArgs: [pageId, documentId],
      );
      final remaining = await txn.query(
        'pages',
        columns: ['id'],
        where: 'document_id = ?',
        whereArgs: [documentId],
        orderBy: 'page_index ASC',
      );
      for (var i = 0; i < remaining.length; i++) {
        await txn.update(
          'pages',
          {'page_index': i},
          where: 'id = ?',
          whereArgs: [remaining[i]['id']],
        );
      }
      await _syncDocumentCachesTxn(txn, documentId);
    });
    for (final relPath in pathsToDelete) {
      await _vault.deleteRelativeFile(relPath);
    }
  }

  // --- Signatures ---

  Future<void> saveSignature(SignatureAsset signature) async {
    final db = await _dbHelper.database;
    await db.insert('signatures', {
      'id': signature.id,
      'name': signature.name,
      'image_rel_path': signature.imageRelPath,
      'created_at': signature.createdAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<SignatureAsset>> listSignatures() async {
    final db = await _dbHelper.database;
    final rows = await db.query('signatures', orderBy: 'created_at DESC');
    return rows
        .map(
          (r) => SignatureAsset(
            id: r['id'] as String,
            name: r['name'] as String,
            imageRelPath: r['image_rel_path'] as String,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              r['created_at'] as int,
            ),
          ),
        )
        .toList(growable: false);
  }

  Future<void> deleteSignature(String signatureId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'signatures',
      columns: ['image_rel_path'],
      where: 'id = ?',
      whereArgs: [signatureId],
      limit: 1,
    );
    await db.delete('signatures', where: 'id = ?', whereArgs: [signatureId]);
    if (rows.isNotEmpty) {
      await _vault.deleteRelativeFile(rows.first['image_rel_path'] as String);
    }
  }

  Future<void> _syncDocumentCachesTxn(
    Transaction txn,
    String documentId,
  ) async {
    final pages = await txn.query(
      'pages',
      columns: ['ocr_plain_text', 'thumbnail_rel_path'],
      where: 'document_id = ?',
      whereArgs: [documentId],
      orderBy: 'page_index ASC',
    );
    final ocrJoined = pages
        .map((r) => (r['ocr_plain_text'] as String? ?? '').trim())
        .where((t) => t.isNotEmpty)
        .join('\n');
    final firstThumb = pages.isNotEmpty
        ? (pages.first['thumbnail_rel_path'] as String?)
        : null;
    await txn.update(
      'documents',
      {
        'page_count': pages.length,
        'ocr_text_cache': ocrJoined,
        if (firstThumb != null && firstThumb.isNotEmpty)
          'thumbnail_rel_path': firstThumb,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  Map<String, Object?> _folderToRow(Folder f) => {
    'id': f.id,
    'name': f.name,
    'parent_id': f.parentId,
    'color_hex': f.colorHex,
    'created_at': f.createdAt.millisecondsSinceEpoch,
    'updated_at': f.updatedAt.millisecondsSinceEpoch,
  };

  Folder _folderFromRow(Map<String, Object?> r) => Folder(
    id: r['id'] as String,
    name: r['name'] as String,
    parentId: r['parent_id'] as String?,
    colorHex: r['color_hex'] as int,
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
  );

  Map<String, Object?> _documentToRow(ScanDocument d) => {
    'id': d.id,
    'title': d.title,
    'folder_id': d.folderId,
    'source_type': d.sourceType.name,
    'imported_pdf_rel_path': d.importedPdfRelPath,
    'page_count': d.pageCount,
    'byte_size': d.byteSize,
    'thumbnail_rel_path': d.thumbnailRelPath,
    'ocr_text_cache': d.ocrTextCache,
    'created_at': d.createdAt.millisecondsSinceEpoch,
    'updated_at': d.updatedAt.millisecondsSinceEpoch,
  };

  ScanDocument _documentFromRow(Map<String, Object?> r) => ScanDocument(
    id: r['id'] as String,
    title: r['title'] as String,
    folderId: r['folder_id'] as String?,
    sourceType: DocumentSourceType.fromName(r['source_type'] as String?),
    importedPdfRelPath: r['imported_pdf_rel_path'] as String?,
    pageCount: r['page_count'] as int,
    byteSize: r['byte_size'] as int,
    thumbnailRelPath: r['thumbnail_rel_path'] as String?,
    ocrTextCache: r['ocr_text_cache'] as String? ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
  );

  Map<String, Object?> _pageToRow(ScanPage p) => {
    'id': p.id,
    'document_id': p.documentId,
    'page_index': p.pageIndex,
    'original_rel_path': p.originalRelPath,
    'processed_rel_path': p.processedRelPath,
    'thumbnail_rel_path': p.thumbnailRelPath,
    'width': p.width,
    'height': p.height,
    'enhancement_json': jsonEncode(p.enhancement.toJson()),
    'ocr_json_rel_path': p.ocrJsonRelPath,
    'ocr_plain_text': p.ocrPlainText,
    'annotations_json': p.annotationsJson,
  };

  ScanPage _pageFromRow(Map<String, Object?> r) => ScanPage(
    id: r['id'] as String,
    documentId: r['document_id'] as String,
    pageIndex: r['page_index'] as int,
    originalRelPath: r['original_rel_path'] as String,
    processedRelPath: r['processed_rel_path'] as String,
    thumbnailRelPath: r['thumbnail_rel_path'] as String,
    width: r['width'] as int,
    height: r['height'] as int,
    enhancement: EnhancementParams.fromJson(
      jsonDecode(r['enhancement_json'] as String) as Map<String, dynamic>,
    ),
    ocrJsonRelPath: r['ocr_json_rel_path'] as String?,
    ocrPlainText: r['ocr_plain_text'] as String? ?? '',
    annotationsJson: r['annotations_json'] as String? ?? '[]',
  );
}

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return LibraryRepository(
    dbHelper: ref.watch(databaseHelperProvider),
    vaultStorage: ref.watch(vaultStorageProvider),
  );
});
