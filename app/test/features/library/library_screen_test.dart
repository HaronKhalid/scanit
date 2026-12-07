import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/library/library_screen.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _pumpAsyncIo(
  WidgetTester tester, {
  int steps = 150,
  bool waitForSpinner = false,
  Finder? waitForFinder,
  Finder? waitForMissing,
}) async {
  for (var i = 0; i < steps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    final spinnerGone =
        !waitForSpinner ||
        find.byType(CircularProgressIndicator).evaluate().isEmpty;
    final finderReady =
        waitForFinder == null || waitForFinder.evaluate().isNotEmpty;
    final missingGone =
        waitForMissing == null || waitForMissing.evaluate().isEmpty;
    if (i >= 1 && spinnerGone && finderReady && missingGone) {
      break;
    }
  }
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _deleteDirSafely(Directory dir) async {
  if (!dir.existsSync()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on PathAccessException {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_lib_screen_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'test_scanit.db'),
    );
    await dbHelper.database;
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);
  });

  tearDown(() async {
    await dbHelper.close();
    await _deleteDirSafely(tempDir);
  });

  void registerCleanup(WidgetTester tester) {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }

  Widget buildHarness({Widget? child}) {
    return ProviderScope(
      overrides: [
        databaseHelperProvider.overrideWithValue(dbHelper),
        vaultStorageProvider.overrideWithValue(vault),
        libraryRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        theme: ScanItTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child ?? const LibraryScreen(),
      ),
    );
  }

  Future<void> seedSampleDocs() async {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    await repo.createFolder(
      Folder(
        id: 'f1',
        name: 'Invoices',
        colorHex: 0xFF0B6B63,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.insertDocumentWithPages(
      ScanDocument(
        id: 'd1',
        title: 'Monthly Utility Bill',
        folderId: 'f1',
        sourceType: DocumentSourceType.scan,
        pageCount: 3,
        byteSize: 1200 * 1024,
        ocrTextCache: 'Electricity bill paid',
        createdAt: now,
        updatedAt: now.add(const Duration(minutes: 5)),
      ),
      const [],
    );
    await repo.insertDocumentWithPages(
      ScanDocument(
        id: 'd2',
        title: 'Rental Contract',
        sourceType: DocumentSourceType.scan,
        pageCount: 2,
        byteSize: 800 * 1024,
        ocrTextCache: '',
        createdAt: now,
        updatedAt: now,
      ),
      const [],
    );
  }

  testWidgets('renders empty state when library has no documents', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    registerCleanup(tester);

    await tester.pumpWidget(buildHarness());
    await _pumpAsyncIo(
      tester,
      waitForSpinner: true,
      waitForFinder: find.text('No documents yet'),
    );

    expect(find.text('ScanIt'), findsOneWidget);
    expect(find.text('No documents yet'), findsOneWidget);
    expect(find.text('Scan Document'), findsOneWidget);
  });

  testWidgets(
    'phone layout shows cards, badges, search, folder filter, and folder create',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      registerCleanup(tester);

      await tester.runAsync(seedSampleDocs);
      await tester.pumpWidget(buildHarness());
      await _pumpAsyncIo(
        tester,
        waitForSpinner: true,
        waitForFinder: find.text('Monthly Utility Bill'),
      );

      // Quick inspector is hidden on phone (<600dp)
      expect(find.byKey(const Key('library_quick_inspector')), findsNothing);

      expect(find.text('All (2)'), findsOneWidget);
      expect(find.text('Invoices'), findsOneWidget);
      expect(find.text('Monthly Utility Bill'), findsOneWidget);
      expect(find.text('Rental Contract'), findsOneWidget);
      expect(find.text('3p'), findsOneWidget);
      expect(find.text('OCR'), findsOneWidget);

      // Filter by folder
      final invoicesChip = find.text('Invoices');
      await tester.ensureVisible(invoicesChip);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(invoicesChip);
      await _pumpAsyncIo(tester, waitForMissing: find.text('Rental Contract'));
      expect(find.text('Monthly Utility Bill'), findsOneWidget);
      expect(find.text('Rental Contract'), findsNothing);

      // Back to All
      final allChip = find.text('All (2)');
      await tester.ensureVisible(allChip);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(allChip);
      await _pumpAsyncIo(tester, waitForFinder: find.text('Rental Contract'));
      expect(find.text('Rental Contract'), findsOneWidget);

      // Search filters live
      await tester.enterText(find.byType(TextField), 'Rental');
      await _pumpAsyncIo(
        tester,
        waitForMissing: find.text('Monthly Utility Bill'),
      );
      expect(find.text('Rental Contract'), findsOneWidget);
      expect(find.text('Monthly Utility Bill'), findsNothing);

      // Clear search
      await tester.tap(find.byIcon(Icons.clear));
      await _pumpAsyncIo(
        tester,
        waitForFinder: find.text('Monthly Utility Bill'),
      );
      expect(find.text('Monthly Utility Bill'), findsOneWidget);

      // Toggle to list view (and ensure zero overflow in list mode)
      await tester.tap(find.byIcon(Icons.view_list_outlined));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byIcon(Icons.grid_view_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Create folder via + New Folder chip (scroll chip strip if needed)
      final newFolderChip = find.text('+ New Folder');
      await tester.ensureVisible(newFolderChip);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(newFolderChip);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Passports',
      );
      await tester.tap(find.text('Save'));
      await _pumpAsyncIo(tester, waitForFinder: find.text('Passports'));
      expect(find.text('Passports'), findsOneWidget);
    },
  );

  testWidgets('tablet layout (>=600dp) shows Quick Inspector side pane', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    registerCleanup(tester);

    await tester.runAsync(seedSampleDocs);
    await tester.pumpWidget(buildHarness());
    await _pumpAsyncIo(
      tester,
      waitForSpinner: true,
      waitForFinder: find.byKey(const Key('library_quick_inspector')),
    );

    final inspector = find.byKey(const Key('library_quick_inspector'));
    expect(inspector, findsOneWidget);
    expect(
      find.descendant(of: inspector, matching: find.text('Read')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: inspector, matching: find.text('Edit')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: inspector, matching: find.text('Run OCR')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: inspector, matching: find.text('Share')),
      findsOneWidget,
    );

    // Default active document is newest ('Monthly Utility Bill')
    expect(
      find.descendant(
        of: inspector,
        matching: find.text('Monthly Utility Bill'),
      ),
      findsOneWidget,
    );

    // Tap 'Rental Contract' card to update Quick Inspector
    await tester.tap(find.text('Rental Contract'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.descendant(of: inspector, matching: find.text('Rental Contract')),
      findsOneWidget,
    );

    // Verify 600dp boundary also renders Quick Inspector without overflow
    tester.view.physicalSize = const Size(640, 800);
    await tester.pump(const Duration(milliseconds: 200));
    expect(inspector, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '360x780 narrow phone: grid and list cards render cleanly with zero overlap or overflow',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      registerCleanup(tester);

      await tester.runAsync(seedSampleDocs);
      await tester.pumpWidget(buildHarness());
      await _pumpAsyncIo(
        tester,
        waitForSpinner: true,
        waitForFinder: find.text('Monthly Utility Bill'),
      );

      expect(tester.takeException(), isNull);

      // Grid card: 3p badge sits in thumbnail area and must not overlap title text.
      final badgeRectGrid = tester.getRect(find.text('3p').first);
      final titleRectGrid = tester.getRect(find.text('Monthly Utility Bill'));
      expect(badgeRectGrid.overlaps(titleRectGrid), isFalse);

      // Toggle to List view on 360dp width.
      await tester.tap(find.byIcon(Icons.view_list_outlined));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);

      // List tile: 3p badge must not overlap title or metadata text.
      final badgeRectList = tester.getRect(find.text('3p').first);
      final titleRectList = tester.getRect(find.text('Monthly Utility Bill'));
      expect(badgeRectList.overlaps(titleRectList), isFalse);
    },
  );
}
