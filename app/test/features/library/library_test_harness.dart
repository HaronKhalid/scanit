import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/home/home_routes.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Shared sqflite-ffi backed library fixture for Home/Files widget tests.
class LibraryFixture {
  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;

  Future<void> setUp() async {
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('scanit_home_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'test_scanit.db'),
    );
    await dbHelper.database;
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);
  }

  Future<void> tearDown() async {
    await dbHelper.close();
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  List<Override> get overrides => [
    databaseHelperProvider.overrideWithValue(dbHelper),
    vaultStorageProvider.overrideWithValue(vault),
    libraryRepositoryProvider.overrideWithValue(repo),
  ];

  /// Pages pushed during the test (route locations).
  final List<String> pushed = [];

  /// Builds an app whose `/` route shows [child], with Home routes and
  /// stub reader/scanner/tool routes.
  Widget app(Widget child, {ThemeMode themeMode = ThemeMode.light}) {
    Widget stub(String name) => Scaffold(body: Center(child: Text(name)));
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => child),
        GoRoute(path: '/home', builder: (_, _) => child),
        ...homeRoutes(),
        GoRoute(
          path: '/reader/:docId',
          builder: (_, s) {
            pushed.add(s.uri.toString());
            return stub('Reader ${s.pathParameters['docId']}');
          },
        ),
        GoRoute(
          path: '/scanner',
          builder: (_, s) {
            pushed.add(s.uri.toString());
            return stub('Scanner');
          },
        ),
        GoRoute(
          path: '/tools/:tool',
          builder: (_, s) {
            pushed.add(s.uri.toString());
            return stub('Tool ${s.pathParameters['tool']}');
          },
        ),
      ],
    );
    return ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(
        theme: ScanItTheme.light(),
        darkTheme: ScanItTheme.dark(),
        themeMode: themeMode,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
  }

  Future<void> seed() async {
    final now = DateTime.now();
    await repo.createFolder(
      Folder(
        id: 'f1',
        name: 'Invoices',
        colorHex: 0xFFC2520F,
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
        ocrTextCache: 'Electricity bill paid in full',
        createdAt: now,
        updatedAt: now.subtract(const Duration(minutes: 5)),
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
        createdAt: now,
        updatedAt: now.subtract(const Duration(hours: 1)),
      ),
      const [],
    );
    await repo.insertDocumentWithPages(
      ScanDocument(
        id: 'd3',
        title: 'Passport Photo',
        sourceType: DocumentSourceType.importedImage,
        pageCount: 1,
        byteSize: 300 * 1024,
        createdAt: now,
        updatedAt: now.subtract(const Duration(days: 2)),
      ),
      const [],
    );
  }
}

/// Pumps frames while letting real async IO (sqflite ffi, files) progress.
Future<void> pumpIo(
  WidgetTester tester, {
  int steps = 150,
  Finder? until,
  Finder? untilGone,
}) async {
  for (var i = 0; i < steps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    final ready = until == null || until.evaluate().isNotEmpty;
    final gone = untilGone == null || untilGone.evaluate().isEmpty;
    if (i >= 1 && ready && gone) break;
  }
  await tester.pump(const Duration(milliseconds: 200));
}

void usePhoneSize(WidgetTester tester, [Size size = const Size(400, 860)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
