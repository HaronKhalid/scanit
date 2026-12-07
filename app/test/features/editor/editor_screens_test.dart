import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as pw_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/editor/document_editor_screen.dart';
import 'package:scanit/features/editor/signature_pad_screen.dart';
import 'package:scanit/features/reader/pdf_page_renderer.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ScAAAAASUVORK5CYII=',
);

Uint8List _makeSyntheticJpeg({int width = 200, int height = 280}) {
  final img = im.Image(width: width, height: height);
  im.fill(img, color: im.ColorRgb8(240, 244, 248));
  return Uint8List.fromList(im.encodeJpg(img, quality: 75));
}

class _FakePdfPageRenderer implements PdfPageRenderer {
  _FakePdfPageRenderer({required this.pageCount});

  @override
  int pageCount;
  bool opened = false;
  bool disposed = false;

  @override
  Future<void> open(String path) async {
    opened = true;
    final bytes = await File(path).readAsBytes();
    final doc = pdoc.PdfDocument.open(bytes);
    pageCount = doc.pageCount;
  }

  @override
  Future<RenderedPageSize> getPageSize(int pageIndex) async {
    return const RenderedPageSize(width: 595, height: 842);
  }

  @override
  Future<Uint8List> renderPage(
    int pageIndex, {
    required int width,
    required int height,
  }) async {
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
    tempDir = await Directory.systemTemp.createTemp('scanit_editor_ui_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'test_editor.db'),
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

  Widget wrapWithApp(Widget child, {PdfPageRenderer? renderer}) {
    return ProviderScope(
      overrides: [
        databaseHelperProvider.overrideWithValue(dbHelper),
        vaultStorageProvider.overrideWithValue(vault),
        libraryRepositoryProvider.overrideWithValue(repo),
        if (renderer != null)
          pdfPageRendererProvider.overrideWithValue(renderer),
      ],
      child: MaterialApp(
        theme: ScanItTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );
  }

  group('SignaturePadScreen', () {
    testWidgets(
      'supports stroke drawing, color/width, undo/clear, transparent PNG save, and saved picker delete',
      (tester) async {
        SignatureAsset? poppedAsset;

        await tester.pumpWidget(
          wrapWithApp(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      poppedAsset = await Navigator.of(context)
                          .push<SignatureAsset>(
                            MaterialPageRoute(
                              builder: (_) => const SignaturePadScreen(),
                            ),
                          );
                    },
                    child: const Text('Open Pad'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Pad'));
        await tester.pumpAndSettle();

        expect(find.text('Sign here'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Signature drawing canvas'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Teal pen color'), findsOneWidget);

        // Select Teal pen and Bold width
        await tester.tap(find.bySemanticsLabel('Teal pen color'));
        await tester.tap(find.text('Bold'));
        await tester.pump();

        // Draw a stroke
        final canvasFinder = find.bySemanticsLabel('Signature drawing canvas');
        await tester.drag(canvasFinder, const Offset(100, 20));
        await tester.pumpAndSettle();
        expect(find.text('Sign here'), findsNothing);

        // Undo clears the single stroke
        await tester.tap(find.bySemanticsLabel('Undo signature stroke'));
        await tester.pumpAndSettle();
        expect(find.text('Sign here'), findsOneWidget);

        // Draw again and Clear
        await tester.drag(canvasFinder, const Offset(80, 15));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Clear signature canvas'));
        await tester.pumpAndSettle();
        expect(find.text('Sign here'), findsOneWidget);

        // Draw final signature and save
        await tester.drag(canvasFinder, const Offset(110, 25));
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await tester.tap(find.text('Save & Place Signature'));
          // Allow Picture.toImage + atomic write to complete
          await Future<void>.delayed(const Duration(milliseconds: 250));
        });
        await tester.pumpAndSettle();

        expect(poppedAsset, isNotNull);
        final savedList = await repo.listSignatures();
        expect(savedList, hasLength(1));

        final pngFile = await vault.resolveFile(poppedAsset!.imageRelPath);
        expect(pngFile.existsSync(), isTrue);
        final decoded = im.decodePng(await pngFile.readAsBytes());
        expect(decoded, isNotNull);
        expect(decoded!.numChannels, 4);
        // Corner pixel should remain transparent (alpha == 0)
        expect(decoded.getPixel(0, 0).a, 0);

        // Re-open SignaturePadScreen to verify saved picker strip + delete
        await tester.tap(find.text('Open Pad'));
        await tester.pumpAndSettle();

        final savedTile = find.bySemanticsLabel(
          'Place saved signature ${poppedAsset!.name}',
        );
        expect(savedTile, findsOneWidget);

        final deleteTile = find.bySemanticsLabel(
          'Delete saved signature ${poppedAsset!.name}',
        );
        await tester.runAsync(() async {
          await tester.tap(deleteTile);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(savedTile, findsNothing);
        expect(await repo.listSignatures(), isEmpty);
      },
    );
  });

  group('DocumentEditorScreen', () {
    testWidgets(
      'rotates/deletes pages with undo/redo, configures watermark, adds Urdu text annotation, and saves scan doc',
      (tester) async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final jpeg = _makeSyntheticJpeg();

        final pages = <ScanPage>[];
        for (var i = 0; i < 2; i++) {
          final pageId = 'page-$i';
          final orig = vault.originalPageRelPath('doc-scan', pageId);
          final proc = vault.processedPageRelPath('doc-scan', pageId);
          final thumb = vault.pageThumbnailRelPath('doc-scan', pageId);
          await vault.writeBytesAtomic(orig, jpeg);
          await vault.writeBytesAtomic(proc, jpeg);
          await vault.writeBytesAtomic(thumb, jpeg);
          pages.add(
            ScanPage(
              id: pageId,
              documentId: 'doc-scan',
              pageIndex: i,
              originalRelPath: orig,
              processedRelPath: proc,
              thumbnailRelPath: thumb,
              width: 200,
              height: 280,
            ),
          );
        }

        await repo.insertDocumentWithPages(
          ScanDocument(
            id: 'doc-scan',
            title: 'Office Receipt',
            sourceType: DocumentSourceType.scan,
            pageCount: 2,
            byteSize: jpeg.length * 2,
            thumbnailRelPath: pages.first.thumbnailRelPath,
            createdAt: now,
            updatedAt: now,
          ),
          pages,
        );

        await tester.pumpWidget(
          wrapWithApp(const DocumentEditorScreen(documentId: 'doc-scan')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Office Receipt'), findsOneWidget);
        expect(find.text('Page 1'), findsOneWidget);
        expect(find.text('Page 2'), findsOneWidget);
        expect(find.bySemanticsLabel('Undo edit'), findsOneWidget);
        expect(find.bySemanticsLabel('Export document'), findsOneWidget);

        // Rotate Page 1, then test Undo & Redo
        await tester.tap(find.bySemanticsLabel('Rotate page 1'));
        await tester.pumpAndSettle();
        expect(find.textContaining('90° rotated'), findsOneWidget);

        await tester.tap(find.bySemanticsLabel('Undo edit'));
        await tester.pumpAndSettle();
        expect(find.textContaining('90° rotated'), findsNothing);

        await tester.tap(find.bySemanticsLabel('Redo edit'));
        await tester.pumpAndSettle();
        expect(find.textContaining('90° rotated'), findsOneWidget);

        // Delete Page 2, then guard against deleting last remaining page
        await tester.tap(find.bySemanticsLabel('Delete page 2'));
        await tester.pumpAndSettle();
        expect(find.text('Page 2'), findsNothing);

        await tester.tap(find.bySemanticsLabel('Delete page 1'));
        await tester.pumpAndSettle();
        expect(find.text('Page 1'), findsOneWidget);

        // Switch to Annotate tab
        await tester.tap(find.text('Annotate'));
        await tester.pumpAndSettle();

        // Open Watermark sheet & enable watermark
        await tester.tap(find.bySemanticsLabel('Watermark tool'));
        await tester.pumpAndSettle();
        expect(find.text('Watermark Configuration'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('Enable watermark'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply Watermark'));
        await tester.pumpAndSettle();

        // Add Urdu RTL text annotation
        await tester.tap(find.bySemanticsLabel('Text Box tool'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Page annotations canvas'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'تصدیق');
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(find.text('تصدیق'), findsOneWidget);

        // Save edits to SQLite
        await tester.runAsync(() async {
          await tester.tap(find.bySemanticsLabel('Save edits'));
          await Future<void>.delayed(const Duration(milliseconds: 150));
        });
        await tester.pumpAndSettle();

        final persistedPages = await repo.getPagesForDocument('doc-scan');
        expect(persistedPages, hasLength(1));
        expect(persistedPages.first.enhancement.rotationQuarterTurns, 1);
        final parsedAnns = PageAnnotation.listFromJsonString(
          persistedPages.first.annotationsJson,
        );
        expect(parsedAnns, hasLength(1));
        expect(parsedAnns.first, isA<TextAnnotation>());
        expect((parsedAnns.first as TextAnnotation).text, 'تصدیق');
      },
    );

    testWidgets(
      'handles importedPdf rotate/delete/save and splitPdf using FakePdfPageRenderer',
      (tester) async {
        final pdfDoc = pw.Document();
        for (var i = 1; i <= 3; i++) {
          pdfDoc.addPage(
            pw.Page(
              pageFormat: pw_pdf.PdfPageFormat.a4,
              build: (_) => pw.Center(child: pw.Text('PDF Page $i')),
            ),
          );
        }
        final pdfBytes = await pdfDoc.save();
        final relPath = vault.importedPdfRelPath('doc-pdf');
        await vault.writeBytesAtomic(relPath, pdfBytes);

        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        await repo.insertDocumentWithPages(
          ScanDocument(
            id: 'doc-pdf',
            title: 'Contract PDF',
            sourceType: DocumentSourceType.importedPdf,
            importedPdfRelPath: relPath,
            pageCount: 3,
            byteSize: pdfBytes.length,
            createdAt: now,
            updatedAt: now,
          ),
          const [],
        );

        final fakeRenderer = _FakePdfPageRenderer(pageCount: 3);
        await tester.pumpWidget(
          wrapWithApp(
            const DocumentEditorScreen(documentId: 'doc-pdf'),
            renderer: fakeRenderer,
          ),
        );
        await tester.pumpAndSettle();

        expect(fakeRenderer.opened, isTrue);
        expect(find.text('Page 1'), findsOneWidget);
        expect(find.text('Page 3'), findsOneWidget);

        // Rotate Page 1 and delete Page 3, then save
        await tester.tap(find.bySemanticsLabel('Rotate page 1'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Delete page 3'));
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await tester.tap(find.bySemanticsLabel('Save edits'));
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await tester.pumpAndSettle();

        final updatedDoc = await repo.getDocument('doc-pdf');
        expect(updatedDoc?.pageCount, 2);

        final savedPdfFile = await vault.resolveFile(relPath);
        final openedSaved = pdoc.PdfDocument.open(
          await savedPdfFile.readAsBytes(),
        );
        expect(openedSaved.pageCount, 2);
        expect(openedSaved.page(0).rotation, 90);

        // Split the 2-page PDF into 2 documents via Split modal
        await tester.tap(find.bySemanticsLabel('Split PDF'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, '1, 2');
        await tester.runAsync(() async {
          await tester.tap(find.text('Split'));
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await tester.pumpAndSettle();

        final allDocs = await repo.listDocuments();
        expect(allDocs.length, 3);
      },
    );
  });
}
