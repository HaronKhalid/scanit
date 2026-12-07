import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/ocr/ocr_screen.dart';
import 'package:scanit/features/ocr/ocr_service.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _WidgetFakeOcrService implements OcrService {
  OcrLanguage? lastLanguage;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<OcrPageResult> recognizeImage({
    required String imagePath,
    required OcrLanguage language,
  }) async {
    lastLanguage = language;
    if (language == OcrLanguage.urd || language == OcrLanguage.engUrd) {
      return OcrPageResult(
        language: language,
        fullText: 'دستاویز اسکین مکمل',
        words: const [
          OcrWordBox(
            text: 'دستاویز',
            left: 0.62,
            top: 0.12,
            right: 0.88,
            bottom: 0.22,
            confidence: 94.0,
            isRtl: true,
          ),
          OcrWordBox(
            text: 'اسکین',
            left: 0.35,
            top: 0.12,
            right: 0.58,
            bottom: 0.22,
            confidence: 91.0,
            isRtl: true,
          ),
        ],
        durationMs: 1100,
      );
    }

    return const OcrPageResult(
      language: OcrLanguage.eng,
      fullText: 'Invoice Total 120',
      words: [
        OcrWordBox(
          text: 'Invoice',
          left: 0.1,
          top: 0.1,
          right: 0.35,
          bottom: 0.18,
          confidence: 97.0,
        ),
        OcrWordBox(
          text: 'Total',
          left: 0.38,
          top: 0.1,
          right: 0.56,
          bottom: 0.18,
          confidence: 95.0,
        ),
        OcrWordBox(
          text: '120',
          left: 0.6,
          top: 0.1,
          right: 0.72,
          bottom: 0.18,
          confidence: 98.0,
        ),
      ],
      durationMs: 800,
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
  late _WidgetFakeOcrService fakeOcr;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('scanit_ocr_widget_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'ocr_widget.db'),
    );
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);
    fakeOcr = _WidgetFakeOcrService();

    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    final procRel = vault.processedPageRelPath('doc1', 'p1');
    // Minimal dummy bytes; Image.file errorBuilder handles rendering cleanly in test.
    await vault.writeBytesAtomic(
      procRel,
      Uint8List.fromList([0xFF, 0xD8, 0xFF]),
    );

    final doc = ScanDocument(
      id: 'doc1',
      title: 'Test Scan',
      sourceType: DocumentSourceType.scan,
      pageCount: 1,
      byteSize: 1024,
      createdAt: now,
      updatedAt: now,
    );
    final page = ScanPage(
      id: 'p1',
      documentId: 'doc1',
      pageIndex: 0,
      originalRelPath: procRel,
      processedRelPath: procRel,
      thumbnailRelPath: procRel,
      width: 800,
      height: 1100,
    );
    await repo.insertDocumentWithPages(doc, [page]);
  });

  tearDown(() async {
    await dbHelper.close();
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } on FileSystemException {
        // Ignore transient Windows handle release delay in temp dir.
      }
    }
  });

  Future<void> settleWithRealAsync(
    WidgetTester tester, {
    bool Function()? doneWhen,
  }) async {
    for (var i = 0; i < 250; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (doneWhen != null) {
        if (doneWhen()) break;
      } else if (i >= 2 &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
  }

  Widget buildTestApp({
    Size size = const Size(412, 892),
    void Function(ScanDocument, List<ScanPage>)? onExportPdf,
    void Function(ScanDocument, List<ScanPage>)? onExportDocx,
    Future<void> Function(String, String)? onShareText,
  }) {
    return ProviderScope(
      overrides: [
        databaseHelperProvider.overrideWithValue(dbHelper),
        vaultStorageProvider.overrideWithValue(vault),
        libraryRepositoryProvider.overrideWithValue(repo),
        ocrServiceProvider.overrideWithValue(fakeOcr),
      ],
      child: MediaQuery(
        data: MediaQueryData(size: size),
        child: MaterialApp(
          theme: ScanItTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: OcrScreen(
            documentId: 'doc1',
            onExportPdf: onExportPdf,
            onExportDocx: onExportDocx,
            onShareText: onShareText,
          ),
        ),
      ),
    );
  }

  testWidgets(
    'runs English LTR OCR, switches to Urdu RTL with Noto Naskh Arabic, edits and saves',
    (tester) async {
      await tester.pumpWidget(buildTestApp());
      await settleWithRealAsync(tester);

      // Run English OCR
      await tester.tap(find.byKey(const ValueKey('ocr_run_button')));
      await settleWithRealAsync(tester);

      expect(fakeOcr.lastLanguage, OcrLanguage.eng);
      expect(find.text('3 words · 0.8s offline'), findsOneWidget);
      expect(find.text('LTR'), findsOneWidget);

      final englishField = tester.widget<TextField>(
        find.byKey(const ValueKey('ocr_text_editor_field')),
      );
      expect(englishField.textDirection, TextDirection.ltr);
      expect(englishField.controller?.text, 'Invoice Total 120');

      // Switch language to Urdu (UR) and re-run OCR
      await tester.tap(find.text('UR'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('ocr_run_button')));
      await settleWithRealAsync(tester);

      expect(fakeOcr.lastLanguage, OcrLanguage.urd);
      expect(find.text('2 words · 1.1s offline'), findsOneWidget);
      expect(find.text('RTL · Urdu'), findsOneWidget);

      final urduField = tester.widget<TextField>(
        find.byKey(const ValueKey('ocr_text_editor_field')),
      );
      expect(urduField.textDirection, TextDirection.rtl);
      expect(urduField.textAlign, TextAlign.right);
      expect(urduField.style?.fontFamily, ScanItTheme.fontFamilyUrdu);
      expect(urduField.controller?.text, 'دستاویز اسکین مکمل');

      // Edit text and save back to LibraryRepository
      await tester.enterText(
        find.byKey(const ValueKey('ocr_text_editor_field')),
        'دستاویز ترمیم شدہ',
      );
      await tester.pumpAndSettle();
      expect(find.text('Unsaved edits'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ocr_save_index_button')));
      await settleWithRealAsync(
        tester,
        doneWhen: () => find.text('Unsaved edits').evaluate().isEmpty,
      );

      expect(find.text('Unsaved edits'), findsNothing);
      final updatedPages = await tester.runAsync(
        () => repo.getPagesForDocument('doc1'),
      );
      expect(updatedPages!.single.ocrPlainText, 'دستاویز ترمیم شدہ');
      final updatedDoc = await tester.runAsync(() => repo.getDocument('doc1'));
      expect(updatedDoc?.ocrTextCache, 'دستاویز ترمیم شدہ');
      await tester.runAsync(() => dbHelper.close());
    },
  );

  testWidgets(
    'phone view mode toggles to Word Boxes overlay and tapping word selects it',
    (tester) async {
      await tester.pumpWidget(buildTestApp());
      await settleWithRealAsync(tester);

      await tester.tap(find.byKey(const ValueKey('ocr_run_button')));
      await settleWithRealAsync(tester);

      // Switch to Word Boxes view
      await tester.tap(find.text('Word Boxes'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('ocr_word_box_0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ocr_word_box_0')));
      await tester.pumpAndSettle();

      expect(find.text('Invoice (97%)'), findsOneWidget);

      // Focus word in editor returns to text pane
      await tester.tap(
        find.byKey(const ValueKey('ocr_focus_word_in_editor_button')),
      );
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('ocr_text_editor_field')),
      );
      expect(
        field.controller?.selection.textInside(field.controller!.text),
        'Invoice',
      );
      await tester.runAsync(() => dbHelper.close());
    },
  );

  testWidgets(
    'tablet width renders split pane with word boxes and editor simultaneously',
    (tester) async {
      tester.view.physicalSize = const Size(960, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var exportedPdf = false;
      var sharedTitle = '';
      var sharedText = '';

      await tester.pumpWidget(
        buildTestApp(
          size: const Size(960, 720),
          onExportPdf: (_, _) => exportedPdf = true,
          onShareText: (title, text) async {
            sharedTitle = title;
            sharedText = text;
          },
        ),
      );
      await settleWithRealAsync(tester);

      // No phone view-mode switcher on tablet
      expect(
        find.byKey(const ValueKey('ocr_view_mode_switcher')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('ocr_run_button')));
      await settleWithRealAsync(tester);

      // Both overlay and editor are simultaneously visible
      expect(find.byKey(const ValueKey('ocr_word_box_1')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('ocr_text_editor_field')),
        findsOneWidget,
      );

      // Copy, Share, and Export PDF triggers
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('ocr_copy_appbar_button')));
      await tester.pumpAndSettle();
      expect(copiedText, 'Invoice Total 120');

      // Dismiss copy confirmation SnackBar before tapping bottom dock export button.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('ocr_share_dock_button')));
      await tester.pumpAndSettle();
      expect(sharedTitle, 'Test Scan');
      expect(sharedText, 'Invoice Total 120');

      await tester.tap(find.byKey(const ValueKey('ocr_export_pdf_button')));
      await tester.pumpAndSettle();
      expect(exportedPdf, isTrue);
      await tester.runAsync(() => dbHelper.close());
    },
  );
}
