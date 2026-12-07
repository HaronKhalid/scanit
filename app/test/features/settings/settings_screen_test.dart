import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/settings_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/settings/settings_screen.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpAsyncIo(
  WidgetTester tester, {
  int steps = 150,
  bool waitForSpinner = false,
  Finder? waitForFinder,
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
    if (i >= 1 && spinnerGone && finderReady) {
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
  late Directory tempDir;
  late VaultStorage vault;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('scanit_settings_test_');
    vault = VaultStorage(rootDirOverride: tempDir);
  });

  tearDown(() async {
    await _deleteDirSafely(tempDir);
  });

  Widget buildHarness() {
    return ProviderScope(
      overrides: [vaultStorageProvider.overrideWithValue(vault)],
      child: Consumer(
        builder: (context, ref, _) {
          final settings = ref.watch(appSettingsProvider);
          return MaterialApp(
            themeMode: settings.themeMode.toFlutterThemeMode(),
            theme: ScanItTheme.light(isRtl: settings.isRtl),
            darkTheme: ScanItTheme.dark(isRtl: settings.isRtl),
            locale: settings.locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const SettingsScreen(),
          );
        },
      ),
    );
  }

  testWidgets(
    'updates theme, Urdu RTL language, quality/OCR defaults, and persists settings',
    (tester) async {
      await tester.pumpWidget(buildHarness());
      await _pumpAsyncIo(
        tester,
        waitForSpinner: true,
        waitForFinder: find.text('Dark'),
      );

      // Offline badge banner
      expect(
        find.text('100% Offline · No Account · No Trackers'),
        findsOneWidget,
      );

      // Theme switching -> Dark
      await tester.tap(find.text('Dark'));
      await _pumpAsyncIo(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      expect(container.read(appSettingsProvider).themeMode, AppThemeMode.dark);

      // Change Default Scan Quality -> Medium (1800px)
      final qualityDropdown = find.text('High (2480px)');
      await tester.scrollUntilVisible(qualityDropdown, 200);
      await tester.tap(qualityDropdown);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Medium (1800px)').last);
      await _pumpAsyncIo(tester);
      expect(
        container.read(appSettingsProvider).defaultQuality,
        ScanQuality.medium,
      );

      // Change Default OCR Language -> English + Urdu
      final ocrDropdown = find.text('English').last;
      await tester.scrollUntilVisible(ocrDropdown, 200);
      await tester.tap(ocrDropdown);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('English + Urdu').last);
      await _pumpAsyncIo(tester);
      expect(
        container.read(appSettingsProvider).defaultOcrLanguage,
        OcrLanguage.engUrd,
      );

      // Toggle switches (scroll into view on 800x600 test viewport)
      final autoEdge = find.text('Auto Edge Detection');
      await tester.scrollUntilVisible(autoEdge, 200);
      await tester.tap(autoEdge);
      await _pumpAsyncIo(tester);

      final autoSave = find.text('Save Copies to Gallery');
      await tester.scrollUntilVisible(autoSave, 200);
      await tester.tap(autoSave);
      await _pumpAsyncIo(tester);

      expect(container.read(appSettingsProvider).autoEdgeDetect, isFalse);
      expect(container.read(appSettingsProvider).autoSaveToGallery, isTrue);

      // Scroll back up and switch App Language -> Urdu (RTL)
      final urduOption = find.text('اردو (Urdu)');
      await tester.scrollUntilVisible(urduOption, -200);
      await tester.tap(urduOption);
      await _pumpAsyncIo(tester, waitForFinder: find.text('ترتیبات'));

      expect(container.read(appSettingsProvider).localeCode, 'ur');
      expect(find.text('ترتیبات'), findsOneWidget);
      final dir = Directionality.of(
        tester.element(find.byType(SettingsScreen)),
      );
      expect(dir, TextDirection.rtl);

      // Verify persistence in SettingsRepository
      final persisted = await tester.runAsync(
        () => SettingsRepository().load(),
      );
      expect(persisted?.themeMode, AppThemeMode.dark);
      expect(persisted?.localeCode, 'ur');
      expect(persisted?.defaultQuality, ScanQuality.medium);
      expect(persisted?.defaultOcrLanguage, OcrLanguage.engUrd);
      expect(persisted?.autoEdgeDetect, isFalse);
      expect(persisted?.autoSaveToGallery, isTrue);
    },
  );

  testWidgets('displays vault storage breakdown and clears temp cache safely', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await vault.writeBytesAtomic(
        vault.originalPageRelPath('d1', 'p1'),
        Uint8List(2048),
      );
      await vault.writeBytesAtomic(
        vault.processedPageRelPath('d1', 'p1'),
        Uint8List(1024),
      );
      await vault.writeBytesAtomic(
        vault.tempRelPath('scratch.tmp'),
        Uint8List(4096),
      );
    });

    await tester.pumpWidget(buildHarness());
    await _pumpAsyncIo(tester, waitForSpinner: true);

    await tester.scrollUntilVisible(find.text('Storage Management'), 200);
    await _pumpAsyncIo(
      tester,
      waitForSpinner: true,
      waitForFinder: find.text('Clear Temporary Cache (4.0 KB)'),
    );

    expect(find.text('Storage Management'), findsOneWidget);
    expect(find.text('7.0 KB'), findsOneWidget);
    expect(find.text('Clear Temporary Cache (4.0 KB)'), findsOneWidget);

    final clearCacheButton = find.ancestor(
      of: find.text('Clear Temporary Cache (4.0 KB)'),
      matching: find.byWidgetPredicate((w) => w is OutlinedButton),
    );
    await tester.scrollUntilVisible(
      clearCacheButton,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(clearCacheButton);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(clearCacheButton);
    await tester.pump(const Duration(milliseconds: 300));

    // Confirmation dialog
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Clear Temporary Cache'),
      ),
    );
    await _pumpAsyncIo(
      tester,
      waitForSpinner: true,
      waitForFinder: find.text('Clear Temporary Cache (0 B)'),
    );

    // Temp cleared, originals preserved, snackbar displayed
    expect(find.text('Clear Temporary Cache (0 B)'), findsOneWidget);
    expect(find.text('Clear Temporary Cache: 4.0 KB'), findsOneWidget);
    final usageAfter = await tester.runAsync(() => vault.computeUsage());
    expect(usageAfter?.tempBytes, 0);
    expect(usageAfter?.originalsBytes, 2048);
  });
}
