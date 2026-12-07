import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:scanit/app.dart';
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/settings_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_tokens.dart';
import 'package:scanit/core/utils/lru_memory_cache.dart';
import 'package:scanit/core/utils/perf_tracer.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Directory _resolveFixturesDir() {
  final candidates = [
    p.normalize(p.join(Directory.current.path, '..', 'tests', 'fixtures')),
    p.normalize(p.join(Directory.current.path, 'tests', 'fixtures')),
  ];
  for (final candidate in candidates) {
    final dir = Directory(candidate);
    if (dir.existsSync()) {
      return dir;
    }
  }
  throw StateError(
    'Could not locate tests/fixtures from ${Directory.current.path}',
  );
}

Future<double> _measureAverageFrameBuildMs(
  WidgetTester tester, {
  required int frames,
  Future<void> Function(int frameIndex)? onFrame,
}) async {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final previousPolicy = binding.framePolicy;
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmark;

  try {
    // Warm up 3 frames so initial layout/font load does not skew steady-state timing.
    for (var i = 0; i < 3; i++) {
      binding.handleBeginFrame(Duration(milliseconds: (i + 1) * 16));
      binding.handleDrawFrame();
    }

    final sw = Stopwatch();
    var totalMicroseconds = 0;
    for (var i = 0; i < frames; i++) {
      if (onFrame != null) {
        await onFrame(i);
      }
      final ts = Duration(milliseconds: (i + 4) * 16);
      sw
        ..reset()
        ..start();
      binding.handleBeginFrame(ts);
      binding.handleDrawFrame();
      sw.stop();
      totalMicroseconds += sw.elapsedMicroseconds;
    }
    return (totalMicroseconds / frames) / 1000.0;
  } finally {
    binding.framePolicy = previousPolicy;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;
  late Directory fixturesDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('scanit_e2e_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'scanit_e2e.db'),
    );
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);
    fixturesDir = _resolveFixturesDir();
  });

  tearDown(() async {
    await dbHelper.close();
    if (tempDir.existsSync()) {
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
  });

  ProviderScope buildTestApp() {
    return ProviderScope(
      overrides: [
        databaseHelperProvider.overrideWithValue(dbHelper),
        vaultStorageProvider.overrideWithValue(vault),
        settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
      ],
      child: const ScanItApp(),
    );
  }

  group('ScanIt E2E Integration Suite', () {
    testWidgets(
      'boots non-blocking first frame cleanly within cold-start budget',
      (tester) async {
        final bootStopwatch = Stopwatch()..start();
        await tester.pumpWidget(buildTestApp());
        await tester.pump();
        bootStopwatch.stop();
        debugPrint(
          'BENCHMARK_COLD_START_FIRST_FRAME_MS=${bootStopwatch.elapsedMilliseconds}',
        );

        expect(find.byType(MaterialApp), findsOneWidget);
        expect(find.text('ScanIt'), findsOneWidget);
        expect(bootStopwatch.elapsedMilliseconds, lessThan(2000));
        expect(tester.takeException(), isNull);

        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'adapts phone vs tablet layout, light/dark themes, and EN LTR / UR RTL',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.devicePixelRatio = 1.0;

        // Phone viewport (390x844 -> bottom NavigationBar)
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpWidget(buildTestApp());
        await tester.pumpAndSettle();

        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(NavigationRail), findsNothing);

        final phoneScaffold = tester.element(find.byType(Scaffold).first);
        expect(Directionality.of(phoneScaffold), TextDirection.ltr);

        // Tablet viewport (1024x768 -> start-edge NavigationRail)
        tester.view.physicalSize = const Size(1024, 768);
        await tester.pumpAndSettle();

        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.byType(NavigationBar), findsNothing);

        // Switch to Dark theme + Urdu RTL
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ScanItApp)),
        );
        await container
            .read(appSettingsProvider.notifier)
            .update(
              const AppSettings(themeMode: AppThemeMode.dark, localeCode: 'ur'),
            );
        await tester.pumpAndSettle();

        final darkUrElement = tester.element(find.byType(Scaffold).first);
        expect(Directionality.of(darkUrElement), TextDirection.rtl);
        expect(AppLocalizations.of(darkUrElement).localeName, 'ur');
        expect(Theme.of(darkUrElement).brightness, Brightness.dark);
        expect(
          Theme.of(darkUrElement).extension<ScanItTokens>(),
          ScanItTokens.dark,
        );
        expect(find.text('اسکین اِٹ'), findsOneWidget);

        // Switch to Light theme + English LTR
        await container
            .read(appSettingsProvider.notifier)
            .update(
              const AppSettings(
                themeMode: AppThemeMode.light,
                localeCode: 'en',
              ),
            );
        await tester.pumpAndSettle();

        final lightEnElement = tester.element(find.byType(Scaffold).first);
        expect(Directionality.of(lightEnElement), TextDirection.ltr);
        expect(Theme.of(lightEnElement).brightness, Brightness.light);
        expect(
          Theme.of(lightEnElement).extension<ScanItTokens>(),
          ScanItTokens.light,
        );
      },
    );

    test('offline repository & vault lifecycle with EN/UR fixtures and cascade cleanup', () async {
      final enFixture = File(
        p.join(fixturesDir.path, 'sample_english_doc.png'),
      );
      final urFixture = File(p.join(fixturesDir.path, 'sample_urdu_doc.png'));
      final quadFixture = File(
        p.join(fixturesDir.path, 'sample_skewed_quad.png'),
      );
      final pdfFixture = File(
        p.join(fixturesDir.path, 'sample_multi_page.pdf'),
      );

      expect(enFixture.existsSync(), isTrue);
      expect(urFixture.existsSync(), isTrue);
      expect(quadFixture.existsSync(), isTrue);
      expect(pdfFixture.existsSync(), isTrue);

      final now = DateTime.fromMillisecondsSinceEpoch(1733550000000);
      final folder = Folder(
        id: 'folder-invoices',
        name: 'Invoices',
        colorHex: 0xFF0B6B63,
        createdAt: now,
        updatedAt: now,
      );
      await repo.createFolder(folder);
      expect((await repo.listFolders()).map((f) => f.id), [folder.id]);

      const docId = 'doc-bilingual-1042';
      final p1OrigRel = vault.originalPageRelPath(docId, 'p1');
      final p1ProcRel = vault.processedPageRelPath(docId, 'p1');
      final p1ThumbRel = vault.pageThumbnailRelPath(docId, 'p1');
      final p2OrigRel = vault.originalPageRelPath(docId, 'p2');
      final p2ProcRel = vault.processedPageRelPath(docId, 'p2');
      final p2ThumbRel = vault.pageThumbnailRelPath(docId, 'p2');

      final p1File = await vault.copyFileAtomic(enFixture.path, p1OrigRel);
      await vault.copyFileAtomic(enFixture.path, p1ProcRel);
      await vault.copyFileAtomic(enFixture.path, p1ThumbRel);
      final p2File = await vault.copyFileAtomic(urFixture.path, p2OrigRel);
      await vault.copyFileAtomic(urFixture.path, p2ProcRel);
      await vault.copyFileAtomic(urFixture.path, p2ThumbRel);

      // Verify atomic copy left zero .tmp files
      final pageDirFiles = p1File.parent.listSync();
      expect(
        pageDirFiles.any((e) => p.basename(e.path).contains('.tmp.')),
        isFalse,
      );

      final totalBytes = await p1File.length() + await p2File.length();
      final doc = ScanDocument(
        id: docId,
        title: 'Invoice #1042',
        folderId: folder.id,
        sourceType: DocumentSourceType.scan,
        pageCount: 2,
        byteSize: totalBytes,
        thumbnailRelPath: p1ThumbRel,
        ocrTextCache: 'SCANIT OFFLINE OCR TEST Invoice #1042\nاسکین اٹ آف لائن دستاویز پاکستان زندہ باد',
        createdAt: now,
        updatedAt: now,
      );

      final page1 = ScanPage(
        id: 'p1',
        documentId: docId,
        pageIndex: 0,
        originalRelPath: p1OrigRel,
        processedRelPath: p1ProcRel,
        thumbnailRelPath: p1ThumbRel,
        width: 1240,
        height: 1754,
        ocrPlainText: 'SCANIT OFFLINE OCR TEST Invoice #1042 Total: \$250.00',
      );
      final page2 = ScanPage(
        id: 'p2',
        documentId: docId,
        pageIndex: 1,
        originalRelPath: p2OrigRel,
        processedRelPath: p2ProcRel,
        thumbnailRelPath: p2ThumbRel,
        width: 1240,
        height: 1754,
        ocrPlainText: 'اسکین اٹ آف لائن دستاویز پاکستان زندہ باد',
      );

      await repo.insertDocumentWithPages(doc, [page1, page2]);

      // Search English & Urdu OCR text
      final enMatches = await repo.listDocuments(
        folderId: folder.id,
        searchQuery: 'Invoice',
      );
      expect(enMatches.length, 1);
      expect(enMatches.single.id, docId);

      final urMatches = await repo.listDocuments(searchQuery: 'پاکستان');
      expect(urMatches.length, 1);
      expect(urMatches.single.id, docId);

      // Update page 2 OCR text and verify parent ocrTextCache sync
      await repo.updatePage(
        page2.copyWith(ocrPlainText: 'پاکستان زندہ باد انوائس ۱۰۴۲'),
      );
      final refreshed = await repo.getDocument(docId);
      expect(refreshed?.ocrTextCache, contains('۱۰۴۲'));

      // Reorder pages and verify contiguous pageIndex
      await repo.reorderPages(docId, ['p2', 'p1']);
      final reordered = await repo.getPagesForDocument(docId);
      expect(reordered.map((e) => e.id).toList(), ['p2', 'p1']);
      expect(reordered.map((e) => e.pageIndex).toList(), [0, 1]);

      // Temp cache cleanup preserves originals/processed
      await vault.writeBytesAtomic(
        vault.tempRelPath('scratch.tmp'),
        Uint8List(256),
      );
      final usageBefore = await vault.computeUsage();
      expect(usageBefore.tempBytes, 256);
      expect(usageBefore.originalsBytes, greaterThan(0));
      expect(usageBefore.processedAndThumbBytes, greaterThan(0));

      final reclaimed = await vault.clearTempCache();
      expect(reclaimed, 256);
      expect((await vault.computeUsage()).tempBytes, 0);

      // Cascade delete document removes SQLite rows and vault directory
      await repo.deleteDocument(docId);
      expect(await repo.getDocument(docId), isNull);
      expect(await repo.getPagesForDocument(docId), isEmpty);
      final docVaultDir = Directory(
        p.join((await vault.getVaultRoot()).path, 'docs', docId),
      );
      expect(docVaultDir.existsSync(), isFalse);

      await repo.deleteFolder(folder.id);
      expect(await repo.listFolders(), isEmpty);
    });

    testWidgets('frame-build timing stays within 60 fps budget (< 16.67 ms)', (
      tester,
    ) async {
      PerfTracer.clear();
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Warm up both routes so debug-JIT compilation does not skew steady-state frames.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();

      final avgMs = await PerfTracer.traceAsync(
        'e2e_frame_build_avg',
        () => _measureAverageFrameBuildMs(
          tester,
          frames: 20,
          onFrame: (idx) async {
            if (idx == 5) {
              await tester.tap(find.text('Settings'));
            } else if (idx == 12) {
              await tester.tap(find.text('Library'));
            }
          },
        ),
      );

      debugPrint('BENCHMARK_FRAME_BUILD_AVG_MS=${avgMs.toStringAsFixed(3)}');
      expect(avgMs, lessThan(16.67));
      expect(PerfTracer.samples, isNotEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    test('Isolate CV pipeline benchmarks on deterministic fixtures', () async {
      final enFile = File(p.join(fixturesDir.path, 'sample_english_doc.png'));
      final urFile = File(p.join(fixturesDir.path, 'sample_urdu_doc.png'));
      final quadFile = File(p.join(fixturesDir.path, 'sample_skewed_quad.png'));

      final quadBytes = await quadFile.readAsBytes();
      final detectSw = Stopwatch()..start();
      final detectedQuad = await detectDocumentQuad(quadBytes);
      detectSw.stop();
      expect(detectedQuad, isNotNull);
      debugPrint(
        'BENCHMARK_DETECT_QUAD_SKEWED_MS=${detectSw.elapsedMilliseconds}',
      );

      final outDir = Directory(p.join(tempDir.path, 'cv_bench'))
        ..createSync(recursive: true);

      final enSw = Stopwatch()..start();
      final enRes = await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: enFile.path,
          outputPath: p.join(outDir.path, 'en_proc.jpg'),
          thumbPath: p.join(outDir.path, 'en_thumb.jpg'),
          params: const EnhancementParams(filter: FilterPreset.magic),
        ),
      );
      enSw.stop();
      expect(enRes.byteSize, greaterThan(0));
      debugPrint(
        'BENCHMARK_PROCESS_ENGLISH_MAGIC_MS=${enSw.elapsedMilliseconds}',
      );

      final urSw = Stopwatch()..start();
      final urRes = await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: urFile.path,
          outputPath: p.join(outDir.path, 'ur_proc.jpg'),
          thumbPath: p.join(outDir.path, 'ur_thumb.jpg'),
          params: const EnhancementParams(filter: FilterPreset.bw),
        ),
      );
      urSw.stop();
      expect(urRes.byteSize, greaterThan(0));
      debugPrint('BENCHMARK_PROCESS_URDU_BW_MS=${urSw.elapsedMilliseconds}');

      final warpSw = Stopwatch()..start();
      final warpRes = await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: quadFile.path,
          outputPath: p.join(outDir.path, 'quad_proc.jpg'),
          thumbPath: p.join(outDir.path, 'quad_thumb.jpg'),
          params: EnhancementParams(
            filter: FilterPreset.color,
            cropQuad: detectedQuad!,
          ),
        ),
      );
      warpSw.stop();
      expect(warpRes.byteSize, greaterThan(0));
      debugPrint(
        'BENCHMARK_PROCESS_SKEWED_WARP_COLOR_MS=${warpSw.elapsedMilliseconds}',
      );
    });

    test(
      'LruMemoryCache enforces byte and entry limits on fixture buffers',
      () {
        final enBytes = File(p.join(fixturesDir.path, 'sample_english_doc.png'))
            .readAsBytesSync();
        final urBytes = File(p.join(fixturesDir.path, 'sample_urdu_doc.png'))
            .readAsBytesSync();
        final quadBytes = File(
          p.join(fixturesDir.path, 'sample_skewed_quad.png'),
        ).readAsBytesSync();

        // Budget large enough for enBytes + urBytes, too small for all three
        final budget = enBytes.length + urBytes.length + 1024;
        final cache = LruMemoryCache<String, Uint8List>(
          maxBytes: budget,
          maxEntries: 3,
        );

        cache.put('en', enBytes);
        cache.put('ur', urBytes);
        expect(cache.length, 2);
        expect(cache.currentBytes, enBytes.length + urBytes.length);

        // Touch 'en' so 'ur' is LRU
        expect(cache.get('en'), isNotNull);

        // Putting quadBytes (493 KB) exceeds budget -> skips oversized single item or evicts LRU
        if (quadBytes.length <= budget) {
          cache.put('quad', quadBytes);
          expect(cache.currentBytes, lessThanOrEqualTo(budget));
          expect(cache.length, lessThanOrEqualTo(3));
        } else {
          // Slice a 100 KB preview buffer to test eviction cleanly
          final slice = Uint8List.sublistView(quadBytes, 0, 100 * 1024);
          cache.put('quad_slice', slice);
          expect(cache.containsKey('ur'), isFalse);
          expect(cache.currentBytes, lessThanOrEqualTo(budget));
        }
      },
    );
  });
}
