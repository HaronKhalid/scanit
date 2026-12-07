import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/settings_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_storage_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'test_scanit.db'),
    );
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);
  });

  tearDown(() async {
    await dbHelper.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('VaultStorage atomic writes and cleanup', () {
    test('writes bytes atomically without leftover temp files', () async {
      final rel = vault.originalPageRelPath('doc1', 'page1');
      final file = await vault.writeBytesAtomic(
        rel,
        Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(file.existsSync(), isTrue);
      expect(await file.readAsBytes(), [1, 2, 3, 4]);

      // Overwrite atomically
      await vault.writeBytesAtomic(rel, Uint8List.fromList([5, 6, 7]));
      expect(await file.readAsBytes(), [5, 6, 7]);
      final parentFiles = file.parent.listSync();
      expect(parentFiles.length, 1);
    });

    test('blocks path traversal outside vault root', () async {
      await expectLater(
        () => vault.resolveFile('../escape.txt'),
        throwsArgumentError,
      );
      await expectLater(() => vault.resolveFile(''), throwsArgumentError);
      await expectLater(() => vault.resolveFile('/'), throwsArgumentError);
      await expectLater(() => vault.resolveFile('.'), throwsArgumentError);
      await expectLater(() => vault.resolveFile(r'a\b'), throwsArgumentError);
    });

    test('concurrent writeBytesAtomic writes never collide', () async {
      final results = await Future.wait(
        List.generate(20, (i) {
          final rel = vault.tempRelPath('concurrent_$i.bin');
          return vault.writeBytesAtomic(rel, Uint8List.fromList([i, i + 1]));
        }),
      );
      expect(results.length, 20);
      for (var i = 0; i < 20; i++) {
        expect(results[i].existsSync(), isTrue);
        expect(await results[i].readAsBytes(), [i, i + 1]);
      }

      // Also stress concurrent atomic writes to the exact same path
      final sameRel = vault.tempRelPath('same_target.bin');
      final sameResults = await Future.wait(
        List.generate(
          8,
          (i) => vault.writeBytesAtomic(sameRel, Uint8List.fromList([42, i])),
        ),
      );
      expect(sameResults.length, 8);
      final finalFile = await vault.resolveFile(sameRel);
      expect(finalFile.existsSync(), isTrue);
      final leftovers = finalFile.parent
          .listSync()
          .where((e) => p.basename(e.path).contains('.tmp.'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('computes usage breakdown and clears only temp cache', () async {
      await vault.writeBytesAtomic(
        vault.originalPageRelPath('d1', 'p1'),
        Uint8List(100),
      );
      await vault.writeBytesAtomic(
        vault.processedPageRelPath('d1', 'p1'),
        Uint8List(60),
      );
      await vault.writeBytesAtomic(vault.signatureRelPath('s1'), Uint8List(40));
      await vault.writeBytesAtomic(
        vault.exportRelPath('out.pdf'),
        Uint8List(80),
      );
      await vault.writeBytesAtomic(
        vault.tempRelPath('scratch.jpg'),
        Uint8List(50),
      );

      final before = await vault.computeUsage();
      expect(before.originalsBytes, 100);
      expect(before.processedAndThumbBytes, 60);
      expect(before.signaturesBytes, 40);
      expect(before.exportsBytes, 80);
      expect(before.tempBytes, 50);
      expect(before.totalBytes, 330);

      final reclaimed = await vault.clearTempCache();
      expect(reclaimed, 50);

      final after = await vault.computeUsage();
      expect(after.tempBytes, 0);
      expect(after.originalsBytes, 100);
      expect(after.processedAndThumbBytes, 60);
      expect(after.signaturesBytes, 40);
    });
  });

  group('DatabaseHelper & LibraryRepository', () {
    test('folder CRUD sets document folder_id to null on delete', () async {
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final folder = Folder(
        id: 'f1',
        name: 'Tax',
        colorHex: 0xFF0B6B63,
        createdAt: now,
        updatedAt: now,
      );
      await repo.createFolder(folder);
      expect((await repo.listFolders()).single.name, 'Tax');

      await repo.renameFolder('f1', 'Taxes 2026');
      expect((await repo.listFolders()).single.name, 'Taxes 2026');

      final doc = ScanDocument(
        id: 'd1',
        title: 'Receipt',
        folderId: 'f1',
        sourceType: DocumentSourceType.scan,
        pageCount: 1,
        byteSize: 1024,
        createdAt: now,
        updatedAt: now,
      );
      await repo.insertDocumentWithPages(doc, const []);

      await repo.deleteFolder('f1');
      expect(await repo.listFolders(), isEmpty);
      final updatedDoc = await repo.getDocument('d1');
      expect(updatedDoc?.folderId, isNull);
    });

    test(
      'document + page transactions, reorder, OCR search & cascade delete',
      () async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final doc = ScanDocument(
          id: 'd1',
          title: 'Lease Agreement',
          sourceType: DocumentSourceType.scan,
          pageCount: 2,
          byteSize: 4096,
          thumbnailRelPath: vault.pageThumbnailRelPath('d1', 'p1'),
          createdAt: now,
          updatedAt: now,
        );
        const p1 = ScanPage(
          id: 'p1',
          documentId: 'd1',
          pageIndex: 0,
          originalRelPath: 'docs/d1/pages/p1_orig.jpg',
          processedRelPath: 'docs/d1/pages/p1_proc.jpg',
          thumbnailRelPath: 'docs/d1/pages/p1_thumb.jpg',
          width: 1000,
          height: 1400,
          ocrPlainText: 'Monthly rent details',
        );
        const p2 = ScanPage(
          id: 'p2',
          documentId: 'd1',
          pageIndex: 1,
          originalRelPath: 'docs/d1/pages/p2_orig.jpg',
          processedRelPath: 'docs/d1/pages/p2_proc.jpg',
          thumbnailRelPath: 'docs/d1/pages/p2_thumb.jpg',
          width: 1000,
          height: 1400,
          ocrPlainText: 'معاہدہ کرایہ',
        );

        await vault.writeBytesAtomic(p1.originalRelPath, Uint8List(32));
        await repo.insertDocumentWithPages(doc, [p1, p2]);
        await repo.updatePage(p2);

        // Search by OCR text (Urdu)
        final found = await repo.listDocuments(searchQuery: 'معاہدہ');
        expect(found.length, 1);
        expect(found.first.id, 'd1');
        expect(found.first.ocrTextCache, contains('Monthly rent'));
        expect(found.first.ocrTextCache, contains('معاہدہ کرایہ'));

        // Reorder pages
        await repo.reorderPages('d1', ['p2', 'p1']);
        final reordered = await repo.getPagesForDocument('d1');
        expect(reordered.map((p) => p.id).toList(), ['p2', 'p1']);
        expect(reordered.map((p) => p.pageIndex).toList(), [0, 1]);

        // Delete one page and verify re-indexing and vault file cleanup
        final p2OrigFile = await vault.writeBytesAtomic(
          p2.originalRelPath,
          Uint8List(16),
        );
        final p2ProcFile = await vault.writeBytesAtomic(
          p2.processedRelPath,
          Uint8List(16),
        );
        final p2ThumbFile = await vault.writeBytesAtomic(
          p2.thumbnailRelPath,
          Uint8List(16),
        );
        expect(p2OrigFile.existsSync(), isTrue);
        expect(p2ProcFile.existsSync(), isTrue);
        expect(p2ThumbFile.existsSync(), isTrue);

        await repo.deletePage('d1', 'p2');
        final afterDelete = await repo.getPagesForDocument('d1');
        expect(afterDelete.length, 1);
        expect(afterDelete.single.id, 'p1');
        expect(afterDelete.single.pageIndex, 0);
        expect((await repo.getDocument('d1'))?.pageCount, 1);
        expect(p2OrigFile.existsSync(), isFalse);
        expect(p2ProcFile.existsSync(), isFalse);
        expect(p2ThumbFile.existsSync(), isFalse);

        // Update document metadata without cascading-deleting remaining pages
        final currentDoc = (await repo.getDocument('d1'))!;
        await repo.updateDocument(
          currentDoc.copyWith(title: 'Lease Agreement Updated'),
        );
        expect(
          (await repo.getDocument('d1'))?.title,
          'Lease Agreement Updated',
        );
        expect((await repo.getPagesForDocument('d1')).length, 1);

        // Delete document deletes SQLite rows and vault directory
        await repo.deleteDocument('d1');
        expect(await repo.getDocument('d1'), isNull);
        expect(await repo.getPagesForDocument('d1'), isEmpty);
        final docDir = Directory(
          p.join((await vault.getVaultRoot()).path, 'docs', 'd1'),
        );
        expect(docDir.existsSync(), isFalse);
      },
    );

    test('signatures CRUD removes vault image on delete', () async {
      final rel = vault.signatureRelPath('sig1');
      final sigFile = await vault.writeBytesAtomic(rel, Uint8List(16));
      final sig = SignatureAsset(
        id: 'sig1',
        name: 'Haron',
        imageRelPath: rel,
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      await repo.saveSignature(sig);
      expect((await repo.listSignatures()).length, 1);

      await repo.deleteSignature('sig1');
      expect(await repo.listSignatures(), isEmpty);
      expect(sigFile.existsSync(), isFalse);
    });
  });

  group('SettingsRepository', () {
    test(
      'persists and restores AppSettings and handles corrupt JSON',
      () async {
        SharedPreferences.setMockInitialValues({});
        final settingsRepo = SettingsRepository();

        expect(await settingsRepo.load(), const AppSettings());

        const next = AppSettings(
          themeMode: AppThemeMode.dark,
          localeCode: 'ur',
          defaultQuality: ScanQuality.medium,
          defaultOcrLanguage: OcrLanguage.engUrd,
          autoEdgeDetect: false,
          autoSaveToGallery: true,
        );
        await settingsRepo.save(next);
        expect(await settingsRepo.load(), next);

        // Corrupt JSON falls back safely to defaults
        SharedPreferences.setMockInitialValues({
          SettingsRepository.settingsKey: '{bad-json',
        });
        final corruptRepo = SettingsRepository();
        expect(await corruptRepo.load(), const AppSettings());
      },
    );
  });
}
