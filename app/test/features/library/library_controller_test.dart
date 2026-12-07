import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/features/library/library_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;
  late ProviderContainer container;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_lib_ctrl_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'test_scanit.db'),
    );
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);

    container = ProviderContainer(
      overrides: [
        databaseHelperProvider.overrideWithValue(dbHelper),
        vaultStorageProvider.overrideWithValue(vault),
        libraryRepositoryProvider.overrideWithValue(repo),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await dbHelper.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  ScanDocument makeDoc({
    required String id,
    required String title,
    String? folderId,
    int pageCount = 1,
    int byteSize = 1024,
    String ocrTextCache = '',
    DateTime? updatedAt,
  }) {
    final ts = updatedAt ?? DateTime.fromMillisecondsSinceEpoch(1700000000000);
    return ScanDocument(
      id: id,
      title: title,
      folderId: folderId,
      sourceType: DocumentSourceType.scan,
      pageCount: pageCount,
      byteSize: byteSize,
      ocrTextCache: ocrTextCache,
      createdAt: ts,
      updatedAt: ts,
    );
  }

  test('folder CRUD creates, renames, filters, and deletes cleanly', () async {
    final controller = container.read(libraryControllerProvider.notifier);
    await container.read(libraryControllerProvider.future);

    final folder = await controller.createFolder('Invoices');
    var state = container.read(libraryControllerProvider).requireValue;
    expect(state.folders.map((f) => f.name), ['Invoices']);

    await repo.insertDocumentWithPages(
      makeDoc(id: 'd1', title: 'Electric Bill', folderId: folder.id),
      const [],
    );
    await repo.insertDocumentWithPages(
      makeDoc(id: 'd2', title: 'Passport'),
      const [],
    );

    await controller.selectFolder(folder.id);
    state = container.read(libraryControllerProvider).requireValue;
    expect(state.documents.map((d) => d.id), ['d1']);
    expect(state.totalDocumentCount, 2);

    await controller.renameFolder(folder.id, 'Utilities');
    state = container.read(libraryControllerProvider).requireValue;
    expect(state.folders.single.name, 'Utilities');

    await controller.deleteFolder(folder.id);
    state = container.read(libraryControllerProvider).requireValue;
    expect(state.folders, isEmpty);
    expect(state.selectedFolderId, isNull);
    expect(state.documents.length, 2);
  });

  test('document rename, move, sort orders, and multi-select delete', () async {
    final t1 = DateTime.fromMillisecondsSinceEpoch(1700000001000);
    final t2 = DateTime.fromMillisecondsSinceEpoch(1700000002000);
    final t3 = DateTime.fromMillisecondsSinceEpoch(1700000003000);

    await repo.insertDocumentWithPages(
      makeDoc(
        id: 'd1',
        title: 'Charlie',
        byteSize: 500,
        pageCount: 5,
        updatedAt: t1,
      ),
      const [],
    );
    await repo.insertDocumentWithPages(
      makeDoc(
        id: 'd2',
        title: 'Alpha',
        byteSize: 3000,
        pageCount: 2,
        updatedAt: t3,
      ),
      const [],
    );
    await repo.insertDocumentWithPages(
      makeDoc(
        id: 'd3',
        title: 'Bravo',
        byteSize: 1500,
        pageCount: 10,
        updatedAt: t2,
      ),
      const [],
    );

    final controller = container.read(libraryControllerProvider.notifier);
    var state = await container.read(libraryControllerProvider.future);

    // Default updatedDesc
    expect(state.documents.map((d) => d.id), ['d2', 'd3', 'd1']);

    await controller.setSortOrder(DocumentSortOrder.nameAsc);
    state = container.read(libraryControllerProvider).requireValue;
    expect(state.documents.map((d) => d.title), ['Alpha', 'Bravo', 'Charlie']);

    await controller.setSortOrder(DocumentSortOrder.sizeDesc);
    state = container.read(libraryControllerProvider).requireValue;
    expect(state.documents.map((d) => d.id), ['d2', 'd3', 'd1']);

    await controller.setSortOrder(DocumentSortOrder.pageCountDesc);
    state = container.read(libraryControllerProvider).requireValue;
    expect(state.documents.map((d) => d.id), ['d3', 'd1', 'd2']);

    await controller.renameDocument('d1', 'Zeta Receipt');
    final folder = await controller.createFolder('Tax');
    await controller.moveDocument('d1', folder.id);
    final moved = await repo.getDocument('d1');
    expect(moved?.title, 'Zeta Receipt');
    expect(moved?.folderId, folder.id);

    // Multi-select batch delete
    controller.toggleDocumentSelection('d2');
    controller.toggleDocumentSelection('d3');
    expect(
      container
          .read(libraryControllerProvider)
          .requireValue
          .selectedDocumentIds,
      {'d2', 'd3'},
    );
    await controller.deleteSelectedDocuments();
    state = container.read(libraryControllerProvider).requireValue;
    expect(state.documents.map((d) => d.id), ['d1']);
    expect(state.selectedDocumentIds, isEmpty);
  });

  test(
    'search normalizes Urdu BiDi marks and Arabic Presentation Forms',
    () async {
      await repo.insertDocumentWithPages(
        makeDoc(
          id: 'd_urdu',
          title: 'دستاویز',
          // Arabic Presentation Forms-B for "محمد" + RLM/RLI/PDI marks
          ocrTextCache: '\u2067\u200F\uFEE3\uFEA4\uFEE4\uFEAA\u2069 کرایہ نامہ',
        ),
        const [],
      );
      await repo.insertDocumentWithPages(
        makeDoc(
          id: 'd_eng',
          title: 'Invoice 2026',
          ocrTextCache: 'Total Balance Due',
        ),
        const [],
      );

      final controller = container.read(libraryControllerProvider.notifier);
      await container.read(libraryControllerProvider.future);

      // Search canonical Urdu word "محمد"
      await controller.setSearchQuery('محمد');
      var state = container.read(libraryControllerProvider).requireValue;
      expect(state.documents.map((d) => d.id), ['d_urdu']);

      // Case-insensitive English OCR search
      await controller.setSearchQuery('balance');
      state = container.read(libraryControllerProvider).requireValue;
      expect(state.documents.map((d) => d.id), ['d_eng']);
    },
  );
}
