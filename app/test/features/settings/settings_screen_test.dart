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
  int steps = 12,
  bool waitForSpinner = false,
}) async {
  for (var i = 0; i < steps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    if (waitForSpinner &&
        i >= 2 &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pump(const Duration(milliseconds: 200));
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
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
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
      await _pumpAsyncIo(tester, waitForSpinner: true);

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
      await tester.tap(find.text('High (2480px)'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Medium (1800px)').last);
      await _pumpAsyncIo(tester);
      expect(
        container.read(appSettingsProvider).defaultQuality,
        ScanQuality.medium,
      );

      // Change Default OCR Language -> English + Urdu
      await tester.tap(find.text('English').last);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('English + Urdu').last);
      await _pumpAsyncIo(tester);
      expect(
        container.read(appSettingsProvider).defaultOcrLanguage,
        OcrLanguage.engUrd,
      );

      // Toggle switches
      await tester.tap(find.text('Auto Edge Detection'));
      await _pumpAsyncIo(tester);
      await tester.tap(find.text('Save Copies to Gallery'));
      await _pumpAsyncIo(tester);
      expect(container.read(appSettingsProvider).autoEdgeDetect, isFalse);
      expect(container.read(appSettingsProvider).autoSaveToGallery, isTrue);

      // Switch App Language -> Urdu (RTL)
      await tester.tap(find.text('اردو (Urdu)'));
      await _pumpAsyncIo(tester);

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

    expect(find.text('Storage Management'), findsOneWidget);
    expect(find.text('7.0 KB'), findsOneWidget);
    expect(find.text('Clear Temporary Cache (4.0 KB)'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Clear Temporary Cache (4.0 KB)'));
    await tester.pump(const Duration(milliseconds: 300));

    // Confirmation dialog
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Clear Temporary Cache'),
      ),
    );
    await _pumpAsyncIo(tester);

    // Temp cleared, originals preserved, snackbar displayed
    expect(find.text('Clear Temporary Cache (0 B)'), findsOneWidget);
    expect(find.text('Clear Temporary Cache: 4.0 KB'), findsOneWidget);
    final usageAfter = await tester.runAsync(() => vault.computeUsage());
    expect(usageAfter?.tempBytes, 0);
    expect(usageAfter?.originalsBytes, 2048);
  });
}
