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

Uint8List _makeSyntheticPng({int width = 20, int height = 28}) {
  final img = im.Image(width: width, height: height, numChannels: 4);
  im.fill(img, color: im.ColorRgba8(245, 247, 250, 255));
  return Uint8List.fromList(im.encodePng(img));
}

Uint8List _makeSyntheticJpeg({int width = 200, int height = 280}) {
  final img = im.Image(width: width, height: height);
  im.fill(img, color: im.ColorRgb8(240, 244, 248));
  return Uint8List.fromList(im.encodeJpg(img, quality: 75));
}

Future<void> _pumpUntilAsync(
  WidgetTester tester, {
  Finder? waitFor,
  Finder? waitUntilGone,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final foundOk = waitFor == null || waitFor.evaluate().isNotEmpty;
    final goneOk = waitUntilGone == null || waitUntilGone.evaluate().isEmpty;
    if (foundOk && goneOk) {
      await tester.pump(const Duration(milliseconds: 50));
      return;
    }
  }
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
    return _makeSyntheticPng();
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
      for (var attempt = 0; attempt < 5; attempt++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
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
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('No saved signatures yet'),
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Sign here'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Signature drawing canvas'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Cobalt pen color'), findsOneWidget);

        // Select Teal pen and Bold width
        await tester.tap(find.bySemanticsLabel('Cobalt pen color'));
        await tester.tap(find.text('Bold'));
        await tester.pump();

        // Draw a stroke
        final canvasFinder = find.bySemanticsLabel('Signature drawing canvas');
        await tester.drag(canvasFinder, const Offset(100, 20));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Sign here'), findsNothing);

        // Undo clears the single stroke
        await tester.tap(find.bySemanticsLabel('Undo signature stroke'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Sign here'), findsOneWidget);

        // Draw again and Clear
        await tester.drag(canvasFinder, const Offset(80, 15));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.bySemanticsLabel('Clear signature canvas'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Sign here'), findsOneWidget);

        // Draw final signature and save
        await tester.drag(canvasFinder, const Offset(110, 25));
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.text('Save & Place Signature'));
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('Open Pad'),
          waitUntilGone: find.text('Add signature'),
          timeout: const Duration(seconds: 20),
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(poppedAsset, isNotNull);
        final savedList = await tester.runAsync(() => repo.listSignatures());
        expect(savedList, hasLength(1));

        final pngFile = await tester.runAsync(
          () => vault.resolveFile(poppedAsset!.imageRelPath),
        );
        expect(pngFile!.existsSync(), isTrue);
        final decoded = im.decodePng(
          (await tester.runAsync(() => pngFile.readAsBytes()))!,
        );
        expect(decoded, isNotNull);
        expect(decoded!.numChannels, 4);
        // Corner pixel should remain transparent (alpha == 0)
        expect(decoded.getPixel(0, 0).a, 0);

        // Re-open SignaturePadScreen to verify saved picker strip + delete
        await tester.tap(find.text('Open Pad'));
        final savedTile = find.bySemanticsLabel(
          'Place saved signature ${poppedAsset!.name}',
        );
        await _pumpUntilAsync(tester, waitFor: savedTile);
        expect(savedTile, findsOneWidget);

        final deleteTile = find.bySemanticsLabel(
          'Delete saved signature ${poppedAsset!.name}',
        );
        await tester.tap(deleteTile);
        await _pumpUntilAsync(tester, waitUntilGone: savedTile);

        expect(savedTile, findsNothing);
        expect(await tester.runAsync(() => repo.listSignatures()), isEmpty);
      },
    );
  });

  group('DocumentEditorScreen', () {
    testWidgets(
      'rotates/deletes pages with undo/redo, configures watermark, adds Urdu text annotation, and saves scan doc',
      (tester) async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final jpeg = _makeSyntheticJpeg(width: 200, height: 280);

        final pages = <ScanPage>[];
        await tester.runAsync(() async {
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
        });

        await tester.pumpWidget(
          wrapWithApp(
            DocumentEditorScreen(
              documentId: 'doc-scan',
              onAddPageRequested: () async {},
              useIsolate: false,
            ),
          ),
        );
        await _pumpUntilAsync(tester, waitFor: find.text('Office Receipt'));

        expect(find.text('Office Receipt'), findsOneWidget);
        expect(find.text('Page 1'), findsOneWidget);
        expect(find.text('Page 2'), findsOneWidget);
        expect(find.text('Scan Page'), findsOneWidget);
        expect(find.text('Import Image'), findsOneWidget);
        expect(find.bySemanticsLabel('Undo edit'), findsOneWidget);
        expect(find.bySemanticsLabel('Export document'), findsOneWidget);

        // Rotate Page 1, then test Undo & Redo
        await tester.tap(find.bySemanticsLabel('Rotate page 1'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('90° rotated'), findsOneWidget);

        await tester.tap(find.bySemanticsLabel('Undo edit'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('90° rotated'), findsNothing);

        await tester.tap(find.bySemanticsLabel('Redo edit'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('90° rotated'), findsOneWidget);

        // Delete Page 2, then guard against deleting last remaining page
        await tester.tap(find.bySemanticsLabel('Delete page 2'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Page 2'), findsNothing);

        await tester.tap(find.bySemanticsLabel('Delete page 1'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Page 1'), findsOneWidget);
        // Clear the "Document must contain at least 1 page" SnackBar before tapping bottom toolbar tools.
        ScaffoldMessenger.of(tester.element(find.byType(DocumentEditorScreen)))
            .removeCurrentSnackBar();
        await tester.pump(const Duration(milliseconds: 300));

        // Switch to Annotate tab
        await tester.tap(find.text('Annotate'));
        await _pumpUntilAsync(
          tester,
          waitFor: find.bySemanticsLabel('Watermark tool'),
        );

        // Open Watermark sheet & enable watermark
        final watermarkTool = find.bySemanticsLabel('Watermark tool');
        await tester.ensureVisible(watermarkTool);
        await tester.pump();
        await tester.tap(watermarkTool);
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('Watermark Configuration'),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.bySemanticsLabel('Enable watermark'));
        await tester.pump(const Duration(milliseconds: 50));
        final applyWatermark = find.widgetWithText(
          FilledButton,
          'Apply Watermark',
        );
        await tester.ensureVisible(applyWatermark);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(applyWatermark);
        await _pumpUntilAsync(
          tester,
          waitUntilGone: find.text('Watermark Configuration'),
        );
        await tester.pump(const Duration(milliseconds: 400));

        // Add Urdu RTL text annotation
        final textBoxTool = find.bySemanticsLabel('Text Box tool');
        await tester.ensureVisible(textBoxTool);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(textBoxTool);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.bySemanticsLabel('Page annotations canvas'));
        await _pumpUntilAsync(tester, waitFor: find.text('Apply'));
        await tester.enterText(find.byType(TextField).last, 'تصدیق');
        await tester.tap(find.text('Apply'));
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('تصدیق'),
          waitUntilGone: find.byType(AlertDialog),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('تصدیق'), findsOneWidget);

        // Save edits to SQLite & bake rotation in Isolate
        await tester.tap(find.bySemanticsLabel('Save edits'));
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('Changes saved offline'),
        );

        final persistedPages = await tester.runAsync(
          () => repo.getPagesForDocument('doc-scan'),
        );
        expect(persistedPages, hasLength(1));
        expect(persistedPages!.first.enhancement.rotationQuarterTurns, 1);
        // Baked 90-degree rotation swaps 200x280 -> 280x200
        expect(persistedPages.first.width, 280);
        expect(persistedPages.first.height, 200);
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
        final relPath = vault.importedPdfRelPath('doc-pdf');
        late Uint8List pdfBytes;
        await tester.runAsync(() async {
          final pdfDoc = pw.Document();
          for (var i = 1; i <= 3; i++) {
            pdfDoc.addPage(
              pw.Page(
                pageFormat: pw_pdf.PdfPageFormat.a4,
                build: (_) => pw.Center(child: pw.Text('PDF Page $i')),
              ),
            );
          }
          pdfBytes = await pdfDoc.save();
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
        });

        final fakeRenderer = _FakePdfPageRenderer(pageCount: 3);
        await tester.pumpWidget(
          wrapWithApp(
            const DocumentEditorScreen(
              documentId: 'doc-pdf',
              useIsolate: false,
            ),
            renderer: fakeRenderer,
          ),
        );
        await _pumpUntilAsync(tester, waitFor: find.text('Contract PDF'));

        expect(fakeRenderer.opened, isTrue);
        expect(find.text('Page 1'), findsOneWidget);
        expect(find.text('Page 3'), findsOneWidget);

        // Rotate Page 1 and delete Page 3, then save
        await tester.tap(find.bySemanticsLabel('Rotate page 1'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.bySemanticsLabel('Delete page 3'));
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.bySemanticsLabel('Save edits'));
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('Changes saved offline'),
        );

        final updatedDoc = await tester.runAsync(
          () => repo.getDocument('doc-pdf'),
        );
        expect(updatedDoc?.pageCount, 2);

        final savedBytes = await tester.runAsync(() async {
          final savedPdfFile = await vault.resolveFile(relPath);
          return savedPdfFile.readAsBytes();
        });
        final openedSaved = pdoc.PdfDocument.open(savedBytes!);
        expect(openedSaved.pageCount, 2);
        expect(openedSaved.page(0).rotation, 90);

        // Split the 2-page PDF into 2 documents via Split modal
        await tester.tap(find.bySemanticsLabel('Split PDF'));
        await _pumpUntilAsync(tester, waitFor: find.text('Split Document'));
        await tester.enterText(find.byType(TextField).last, '1, 2');
        await tester.tap(find.text('Split'));
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('Split into 2 documents'),
        );

        final allDocs = await tester.runAsync(() => repo.listDocuments());
        expect(allDocs!.length, 3);
      },
    );

    testWidgets(
      '360dp narrow phone: Pages cards un-squished, Annotate bar non-overflowing, tapping page unfocuses keyboard, and Save persists edited title',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        final jpeg = _makeSyntheticJpeg(width: 200, height: 280);
        await tester.runAsync(() async {
          const pageId = 'p1';
          final orig = vault.originalPageRelPath('doc-narrow', pageId);
          final proc = vault.processedPageRelPath('doc-narrow', pageId);
          final thumb = vault.pageThumbnailRelPath('doc-narrow', pageId);
          await vault.writeBytesAtomic(orig, jpeg);
          await vault.writeBytesAtomic(proc, jpeg);
          await vault.writeBytesAtomic(thumb, jpeg);
          await repo.insertDocumentWithPages(
            ScanDocument(
              id: 'doc-narrow',
              title: 'Scan 2026-12-08 00:10',
              sourceType: DocumentSourceType.scan,
              pageCount: 1,
              byteSize: jpeg.length,
              thumbnailRelPath: thumb,
              createdAt: now,
              updatedAt: now,
            ),
            [
              ScanPage(
                id: pageId,
                documentId: 'doc-narrow',
                pageIndex: 0,
                originalRelPath: orig,
                processedRelPath: proc,
                thumbnailRelPath: thumb,
                width: 200,
                height: 280,
              ),
            ],
          );
        });

        await tester.pumpWidget(
          wrapWithApp(
            DocumentEditorScreen(
              documentId: 'doc-narrow',
              onAddPageRequested: () async {},
              useIsolate: false,
            ),
          ),
        );
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('Scan 2026-12-08 00:10'),
        );

        expect(tester.takeException(), isNull);

        // Verify Pages card text has ample horizontal width (not squished vertically).
        final pageTitleSize = tester.getSize(find.text('Page 1'));
        expect(pageTitleSize.width, greaterThanOrEqualTo(50));
        expect(pageTitleSize.height, lessThanOrEqualTo(32));

        final subtitleSize = tester.getSize(
          find.text('Tap to annotate · Drag to reorder'),
        );
        expect(subtitleSize.width, greaterThanOrEqualTo(110));
        expect(subtitleSize.height, lessThanOrEqualTo(48));

        // Edit document title WITHOUT pressing Enter/submitted.
        await tester.tap(find.bySemanticsLabel('Edit document title'));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('editor_title_text_field')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('editor_title_text_field')),
          'Renamed Invoice',
        );
        await tester.pump();

        // Tapping a page card in Pages mode must unfocus keyboard & close title TextField.
        await tester.tap(find.text('Page 1'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.byKey(const ValueKey('editor_title_text_field')),
          findsNothing,
        );
        expect(find.text('Renamed Invoice'), findsOneWidget);
        expect(
          FocusManager.instance.primaryFocus?.context?.widget is EditableText,
          isFalse,
        );

        // Select Ink tool in Annotate tab on 360dp width (color + stroke dropdown must not overflow).
        await tester.tap(find.bySemanticsLabel('Ink tool'));
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Switch back to Pages tab cleanly without keyboard popping up.
        await tester.tap(find.text('Pages'));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('editor_title_text_field')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        // Tap Save -> edited title must persist to SQLite!
        await tester.tap(find.bySemanticsLabel('Save edits'));
        await _pumpUntilAsync(
          tester,
          waitFor: find.text('Changes saved offline'),
        );

        final persistedDoc = await tester.runAsync(
          () => repo.getDocument('doc-narrow'),
        );
        expect(persistedDoc?.title, 'Renamed Invoice');
      },
    );
  });
}
