import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/features/ocr/ocr_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeOcrService implements OcrService {
  final List<(String imagePath, OcrLanguage language)> calls = [];
  OcrPageResult Function(String imagePath, OcrLanguage language)? onRecognize;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<OcrPageResult> recognizeImage({
    required String imagePath,
    required OcrLanguage language,
  }) async {
    calls.add((imagePath, language));
    if (onRecognize != null) {
      return onRecognize!(imagePath, language);
    }
    return OcrPageResult(
      language: language,
      fullText: 'Recognized $imagePath',
      words: const [
        OcrWordBox(
          text: 'Recognized',
          left: 0.1,
          top: 0.1,
          right: 0.4,
          bottom: 0.18,
          confidence: 95.0,
        ),
      ],
      durationMs: 250,
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;
  late _FakeOcrService fakeOcr;
  late OcrCoordinator coordinator;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_ocr_coord_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'ocr_test.db'),
    );
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);
    fakeOcr = _FakeOcrService();
    coordinator = OcrCoordinator(
      ocrService: fakeOcr,
      libraryRepository: repo,
      vaultStorage: vault,
    );
  });

  tearDown(() async {
    await dbHelper.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('recognizePage persists OcrPageResult JSON and updates SQLite page & doc cache', () async {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    final origRel = vault.originalPageRelPath('doc1', 'p1');
    final procRel = vault.processedPageRelPath('doc1', 'p1');
    final thumbRel = vault.pageThumbnailRelPath('doc1', 'p1');

    await vault.writeBytesAtomic(origRel, Uint8List.fromList([1, 2, 3]));
    final procFile = await vault.writeBytesAtomic(
      procRel,
      Uint8List.fromList([4, 5, 6]),
    );

    final doc = ScanDocument(
      id: 'doc1',
      title: 'Urdu Receipt',
      sourceType: DocumentSourceType.scan,
      pageCount: 1,
      byteSize: 2048,
      createdAt: now,
      updatedAt: now,
    );
    final page = ScanPage(
      id: 'p1',
      documentId: 'doc1',
      pageIndex: 0,
      originalRelPath: origRel,
      processedRelPath: procRel,
      thumbnailRelPath: thumbRel,
      width: 1000,
      height: 1400,
    );
    await repo.insertDocumentWithPages(doc, [page]);

    fakeOcr.onRecognize = (_, lang) => OcrPageResult(
      language: lang,
      fullText: 'رسید ادائیگی',
      words: const [
        OcrWordBox(
          text: 'رسید',
          left: 0.55,
          top: 0.15,
          right: 0.85,
          bottom: 0.25,
          confidence: 92.0,
          isRtl: true,
        ),
        OcrWordBox(
          text: 'ادائیگی',
          left: 0.2,
          top: 0.15,
          right: 0.5,
          bottom: 0.25,
          confidence: 89.0,
          isRtl: true,
        ),
      ],
      durationMs: 610,
    );

    final outcome = await coordinator.recognizePage(
      page: page,
      language: OcrLanguage.urd,
    );

    // Prefers processed image path
    expect(fakeOcr.calls.single.$1, procFile.path);
    expect(fakeOcr.calls.single.$2, OcrLanguage.urd);

    // JSON written atomically to expected vault path
    final expectedJsonRel = vault.pageOcrJsonRelPath('doc1', 'p1');
    expect(outcome.page.ocrJsonRelPath, expectedJsonRel);
    expect(outcome.page.ocrPlainText, 'رسید ادائیگی');

    final loadedJson = await coordinator.loadPageOcrResult(outcome.page);
    expect(loadedJson, outcome.result);

    // SQLite page + document ocrTextCache updated
    final dbPages = await repo.getPagesForDocument('doc1');
    expect(dbPages.single.ocrPlainText, 'رسید ادائیگی');
    expect(dbPages.single.ocrJsonRelPath, expectedJsonRel);

    final dbDoc = await repo.getDocument('doc1');
    expect(dbDoc?.ocrTextCache, 'رسید ادائیگی');

    // Searchable via LibraryRepository
    final hits = await repo.listDocuments(searchQuery: 'ادائیگی');
    expect(hits.map((d) => d.id), ['doc1']);
  });

  test(
    'recognizeDocument runs across all pages and saveEditedText updates index',
    () async {
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final p1Orig = vault.originalPageRelPath('doc2', 'p1');
      final p2Proc = vault.processedPageRelPath('doc2', 'p2');
      await vault.writeBytesAtomic(p1Orig, Uint8List.fromList([1]));
      await vault.writeBytesAtomic(p2Proc, Uint8List.fromList([2]));

      final doc = ScanDocument(
        id: 'doc2',
        title: 'Multi Page',
        sourceType: DocumentSourceType.scan,
        pageCount: 2,
        byteSize: 4096,
        createdAt: now,
        updatedAt: now,
      );
      final page1 = ScanPage(
        id: 'p1',
        documentId: 'doc2',
        pageIndex: 0,
        originalRelPath: p1Orig,
        processedRelPath: '', // fallback to original
        thumbnailRelPath: vault.pageThumbnailRelPath('doc2', 'p1'),
        width: 800,
        height: 1200,
      );
      final page2 = ScanPage(
        id: 'p2',
        documentId: 'doc2',
        pageIndex: 1,
        originalRelPath: '',
        processedRelPath: p2Proc,
        thumbnailRelPath: vault.pageThumbnailRelPath('doc2', 'p2'),
        width: 800,
        height: 1200,
      );
      await repo.insertDocumentWithPages(doc, [page1, page2]);

      var callIndex = 0;
      fakeOcr.onRecognize = (_, lang) {
        callIndex++;
        return OcrPageResult(
          language: lang,
          fullText: 'Page $callIndex text',
          words: [
            OcrWordBox(
              text: 'Page$callIndex',
              left: 0.1,
              top: 0.1,
              right: 0.3,
              bottom: 0.2,
              confidence: 90.0,
            ),
          ],
          durationMs: 120,
        );
      };

      final progress = <(int, int)>[];
      final outcomes = await coordinator.recognizeDocument(
        documentId: 'doc2',
        language: OcrLanguage.eng,
        onProgress: (done, total) => progress.add((done, total)),
      );

      expect(outcomes.length, 2);
      expect(progress, [(1, 2), (2, 2)]);
      expect(
        (await repo.getDocument('doc2'))?.ocrTextCache,
        'Page 1 text\nPage 2 text',
      );

      // Edit page 1 text and verify word boxes are preserved & cache updated
      final editedOutcome = await coordinator.saveEditedText(
        page: outcomes.first.page,
        editedText: 'Edited page one',
        language: OcrLanguage.eng,
      );
      expect(editedOutcome.result.words.length, 1);
      expect(editedOutcome.result.durationMs, 120);
      expect(
        (await repo.getDocument('doc2'))?.ocrTextCache,
        'Edited page one\nPage 2 text',
      );
    },
  );

  test('recognizePage throws OcrException when no image exists', () async {
    const missingPage = ScanPage(
      id: 'p_missing',
      documentId: 'doc_missing',
      pageIndex: 0,
      originalRelPath: '',
      processedRelPath: '',
      thumbnailRelPath: '',
      width: 100,
      height: 100,
    );

    await expectLater(
      () => coordinator.recognizePage(
        page: missingPage,
        language: OcrLanguage.eng,
      ),
      throwsA(
        isA<OcrException>().having((e) => e.code, 'code', 'MISSING_IMAGE'),
      ),
    );
  });
}
