import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// SQLite persistence helper (`scanit.db`, schema v1) with injectable
/// [DatabaseFactory] for host-side `sqflite_common_ffi` tests.
class DatabaseHelper {
  DatabaseHelper({DatabaseFactory? factory, this._dbPathOverride})
    : _factory = factory ?? databaseFactory;

  static const int schemaVersion = 1;
  static const String dbFileName = 'scanit.db';

  final DatabaseFactory _factory;
  final String? _dbPathOverride;
  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }
    final dbPath =
        _dbPathOverride ??
        p.join(await _factory.getDatabasesPath(), dbFileName);
    _db = await _factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
      ),
    );
    return _db!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE folders (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        parent_id TEXT,
        color_hex INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE documents (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        folder_id TEXT,
        source_type TEXT NOT NULL,
        imported_pdf_rel_path TEXT,
        page_count INTEGER NOT NULL,
        byte_size INTEGER NOT NULL,
        thumbnail_rel_path TEXT,
        ocr_text_cache TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        FOREIGN KEY(folder_id) REFERENCES folders(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE pages (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL,
        page_index INTEGER NOT NULL,
        original_rel_path TEXT NOT NULL,
        processed_rel_path TEXT NOT NULL,
        thumbnail_rel_path TEXT NOT NULL,
        width INTEGER NOT NULL,
        height INTEGER NOT NULL,
        enhancement_json TEXT NOT NULL,
        ocr_json_rel_path TEXT,
        ocr_plain_text TEXT NOT NULL DEFAULT '',
        annotations_json TEXT NOT NULL DEFAULT '[]',
        FOREIGN KEY(document_id) REFERENCES documents(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE signatures (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        image_rel_path TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_documents_folder ON documents(folder_id)',
    );
    await db.execute(
      'CREATE INDEX idx_documents_updated ON documents(updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX idx_pages_doc_order ON pages(document_id, page_index)',
    );
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }
}

final databaseHelperProvider = Provider<DatabaseHelper>((ref) {
  final helper = DatabaseHelper();
  ref.onDispose(helper.close);
  return helper;
});
