import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as pw_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/core/theme/scanit_tokens.dart';
import 'package:scanit/features/reader/document_reader_screen.dart';
import 'package:scanit/features/reader/pdf_page_renderer.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Deterministic 1x1 transparent PNG bytes valid for Flutter's image codec.
final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ScAAAAASUVORK5CYII=',
);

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

class FakePdfPageRenderer implements PdfPageRenderer {
  FakePdfPageRenderer({required this.pageCount});

  @override
  final int pageCount;
  bool opened = false;
  bool disposed = false;
  final List<int> renderedPageIndices = [];

  @override
  Future<void> open(String path) async {
    opened = true;
  }

  @override
  Future<RenderedPageSize> getPageSize(int pageIndex) async {
    return const RenderedPageSize(width: 600, height: 800);
  }

  @override
  Future<Uint8List> renderPage(
    int pageIndex, {
    required int width,
    required int height,
  }) async {
    renderedPageIndices.add(pageIndex);
    return _kTinyPng;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_reader_test_');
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

  testWidgets(
    'FakePdfPageRenderer renders PDF, supports BiDi search highlights, zoom stepper, and page scrubber',
    (tester) async {
      await tester.runAsync(() async {
        final pdfDoc = pw.Document();
        pdfDoc.addPage(
          pw.Page(
            pageFormat: pw_pdf.PdfPageFormat.a4,
            build: (_) => pw.Center(child: pw.Text('Contract Clause Alpha')),
          ),
        );
        pdfDoc.addPage(
          pw.Page(
            pageFormat: pw_pdf.PdfPageFormat.a4,
            build: (_) => pw.Center(child: pw.Text('Clause Two Details')),
          ),
        );
        final pdfBytes = await pdfDoc.save();
        final pdfRel = vault.importedPdfRelPath('doc_pdf');
        await vault.writeBytesAtomic(pdfRel, pdfBytes);

        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        await repo.insertDocumentWithPages(
          ScanDocument(
            id: 'doc_pdf',
            title: 'Vendor Agreement',
            sourceType: DocumentSourceType.importedPdf,
            importedPdfRelPath: pdfRel,
            pageCount: 2,
            byteSize: pdfBytes.length,
            createdAt: now,
            updatedAt: now,
          ),
          const [],
        );
      });

      final fakeRenderer = FakePdfPageRenderer(pageCount: 2);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseHelperProvider.overrideWithValue(dbHelper),
            vaultStorageProvider.overrideWithValue(vault),
            libraryRepositoryProvider.overrideWithValue(repo),
            pdfPageRendererProvider.overrideWithValue(fakeRenderer),
          ],
          child: MaterialApp(
            theme: ScanItTheme.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DocumentReaderScreen(documentId: 'doc_pdf'),
          ),
        ),
      );
      await _pumpAsyncIo(tester, waitForSpinner: true);

      expect(fakeRenderer.opened, isTrue);
      expect(fakeRenderer.renderedPageIndices, contains(0));
      expect(find.text('Vendor Agreement'), findsOneWidget);
      expect(find.text('Page 1 of 2'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);

      // Zoom stepper + / - / reset
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('125%'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.remove));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('100%'), findsOneWidget);

      // Open search bar & search 'clause' (matches page 0 and page 1)
      await tester.tap(find.byIcon(Icons.search));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'clause');
      await _pumpAsyncIo(tester);

      expect(find.text('1 / 2'), findsOneWidget);

      // Active highlight box rendered on page 0
      final activeHighlight = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).color ==
                ScanItTokens.light.ocrHighlightActiveFill,
      );
      expect(activeHighlight, findsWidgets);

      // Next match jumps to page 2 ('2 / 2')
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await _pumpAsyncIo(tester);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('Page 2 of 2'), findsOneWidget);

      // Prev match returns to page 1 ('1 / 2')
      await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
      await _pumpAsyncIo(tester);
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.text('Page 1 of 2'), findsOneWidget);

      // Page scrubber slider jumps to page 2
      await tester.drag(find.byType(Slider), const Offset(300, 0));
      await _pumpAsyncIo(tester);
      expect(find.text('Page 2 of 2'), findsOneWidget);
    },
  );

  testWidgets('renders scanned ScanPage image with Urdu OCR word highlight', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final procRel = vault.processedPageRelPath('doc_scan', 'p1');
      final ocrRel = vault.pageOcrJsonRelPath('doc_scan', 'p1');
      await vault.writeBytesAtomic(procRel, _kTinyPng);
      const ocrResult = OcrPageResult(
        language: OcrLanguage.engUrd,
        fullText: '\uFEE3\uFEA4\uFEE4\uFEAA',
        words: [
          OcrWordBox(
            text: '\u200F\uFEE3\uFEA4\uFEE4\uFEAA',
            left: 0.2,
            top: 0.3,
            right: 0.5,
            bottom: 0.4,
            confidence: 94,
            isRtl: true,
          ),
        ],
        durationMs: 100,
      );
      await vault.writeStringAtomic(ocrRel, jsonEncode(ocrResult.toJson()));

      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      await repo.insertDocumentWithPages(
        ScanDocument(
          id: 'doc_scan',
          title: 'Urdu Scan',
          sourceType: DocumentSourceType.scan,
          pageCount: 1,
          byteSize: 2048,
          createdAt: now,
          updatedAt: now,
        ),
        [
          ScanPage(
            id: 'p1',
            documentId: 'doc_scan',
            pageIndex: 0,
            originalRelPath: procRel,
            processedRelPath: procRel,
            thumbnailRelPath: procRel,
            width: 600,
            height: 800,
            ocrJsonRelPath: ocrRel,
            ocrPlainText: 'محمد',
          ),
        ],
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseHelperProvider.overrideWithValue(dbHelper),
          vaultStorageProvider.overrideWithValue(vault),
          libraryRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: ScanItTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DocumentReaderScreen(documentId: 'doc_scan'),
        ),
      ),
    );
    await _pumpAsyncIo(tester, waitForSpinner: true);

    expect(find.text('Page 1 of 1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.search));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField), 'محمد');
    await _pumpAsyncIo(tester);

    expect(find.text('1 / 1'), findsOneWidget);
  });
}
