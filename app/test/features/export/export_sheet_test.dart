import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:pdf_graphics/pdf_graphics.dart' as pg;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/export/export_sheet.dart';
import 'package:scanit/features/export/pdf_export_service.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List _makeSyntheticJpeg() {
  final img = im.Image(width: 160, height: 220);
  im.fill(img, color: im.ColorRgb8(250, 250, 250));
  return Uint8List.fromList(im.encodeJpg(img, quality: 75));
}

PdfExportFontBundle _loadFontsFromDisk() {
  final root = Directory.current.path;
  return PdfExportFontBundle(
    interRegularBytes: File(
      p.join(root, 'assets', 'fonts', 'Inter-Regular.ttf'),
    ).readAsBytesSync(),
    notoNaskhArabicBytes: File(
      p.join(root, 'assets', 'fonts', 'NotoNaskhArabic-Regular.ttf'),
    ).readAsBytesSync(),
  );
}

Future<void> _pumpIoUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 120,
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
  }
  await tester.pump(const Duration(milliseconds: 20));
}

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;
  late PdfExportFontBundle fonts;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_export_sheet_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'test.db'),
    );
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);
    fonts = _loadFontsFromDisk();

    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    final procRel = vault.processedPageRelPath('doc1', 'p1');
    final origRel = vault.originalPageRelPath('doc1', 'p1');
    final thumbRel = vault.pageThumbnailRelPath('doc1', 'p1');
    final ocrRel = vault.pageOcrJsonRelPath('doc1', 'p1');

    final jpeg = _makeSyntheticJpeg();
    await vault.writeBytesAtomic(origRel, jpeg);
    await vault.writeBytesAtomic(procRel, jpeg);
    await vault.writeBytesAtomic(thumbRel, jpeg);
    await vault.writeStringAtomic(
      ocrRel,
      jsonEncode(
        const OcrPageResult(
          language: OcrLanguage.engUrd,
          fullText: 'Receipt سلام',
          words: [
            OcrWordBox(
              text: 'Receipt',
              left: 0.1,
              top: 0.1,
              right: 0.4,
              bottom: 0.16,
              confidence: 95,
            ),
            OcrWordBox(
              text: 'سلام',
              left: 0.5,
              top: 0.1,
              right: 0.7,
              bottom: 0.16,
              confidence: 92,
              isRtl: true,
            ),
          ],
          durationMs: 100,
        ).toJson(),
      ),
    );

    await repo.insertDocumentWithPages(
      ScanDocument(
        id: 'doc1',
        title: 'Receipt 2026',
        sourceType: DocumentSourceType.scan,
        pageCount: 1,
        byteSize: jpeg.length,
        thumbnailRelPath: thumbRel,
        ocrTextCache: 'Receipt سلام',
        createdAt: now,
        updatedAt: now,
      ),
      [
        ScanPage(
          id: 'p1',
          documentId: 'doc1',
          pageIndex: 0,
          originalRelPath: origRel,
          processedRelPath: procRel,
          thumbnailRelPath: thumbRel,
          width: 160,
          height: 220,
          ocrJsonRelPath: ocrRel,
          ocrPlainText: 'Receipt سلام',
        ),
      ],
    );
  });

  tearDown(() async {
    await dbHelper.close();
    if (tempDir.existsSync()) {
      for (var i = 0; i < 5; i++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
  });

  Widget buildHarness({required Widget child}) {
    return ProviderScope(
      overrides: [
        vaultStorageProvider.overrideWithValue(vault),
        libraryRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        theme: ScanItTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    );
  }

  group('ExportSheet', () {
    testWidgets(
      'exports searchable watermarked PDF to vault and invokes shareHandler',
      (tester) async {
        final shared = <File>[];

        await tester.pumpWidget(
          buildHarness(
            child: ExportSheet(
              documentId: 'doc1',
              fontLoader: () async => fonts,
              useIsolate: false,
              shareHandler: (file, title) async {
                shared.add(file);
              },
            ),
          ),
        );

        await _pumpIoUntil(
          tester,
          () => find.text('Export "Receipt 2026"').evaluate().isNotEmpty,
        );
        expect(find.text('Export "Receipt 2026"'), findsOneWidget);
        expect(find.text('Searchable OCR PDF'), findsOneWidget);

        // Enable watermark toggle.
        await tester.tap(find.text('Add Watermark'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Watermark text'), findsOneWidget);

        // Tap Share (exports PDF and invokes shareHandler).
        await tester.tap(find.text('Share'));
        await _pumpIoUntil(
          tester,
          () => find.textContaining('Saved to vault:').evaluate().isNotEmpty,
        );

        expect(shared, hasLength(1));
        final outFile = shared.single;
        expect(outFile.existsSync(), isTrue);
        expect(outFile.path, endsWith('.pdf'));
        final bytes = await tester.runAsync(() => outFile.readAsBytes());
        expect(ascii.decode(bytes!.sublist(0, 5)), '%PDF-');
        expect(find.textContaining('Saved to vault:'), findsOneWidget);
      },
    );

    for (final (label, ext) in [('JPG', '.jpg'), ('Text', '.txt')]) {
      testWidgets('exports $label with a custom file name', (tester) async {
        final shared = <File>[];
        await tester.pumpWidget(
          buildHarness(
            child: ExportSheet(
              documentId: 'doc1',
              fontLoader: () async => fonts,
              useIsolate: false,
              shareHandler: (file, title) async => shared.add(file),
            ),
          ),
        );
        await _pumpIoUntil(
          tester,
          () => find.text('Export "Receipt 2026"').evaluate().isNotEmpty,
        );
        await tester.tap(find.text(label));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.enterText(
          find.byKey(const ValueKey('export-file-name')),
          'My receipt',
        );
        await tester.tap(find.text('Share'));
        await _pumpIoUntil(
          tester,
          () => find.textContaining('Saved to vault:').evaluate().isNotEmpty,
        );
        expect(shared, hasLength(1));
        final file = shared.single;
        expect(p.basename(file.path), startsWith('My_receipt_'));
        expect(file.path, endsWith(ext));
        final bytes = await tester.runAsync(() => file.readAsBytes());
        if (ext == '.txt') {
          expect(utf8.decode(bytes!), contains('Receipt'));
        } else {
          expect(bytes!.sublist(0, 2), [0xFF, 0xD8]);
        }
      });
    }

    testWidgets('switches to DOCX format and saves valid OOXML ZIP to vault', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildHarness(
          child: ExportSheet(
            documentId: 'doc1',
            fontLoader: () async => fonts,
            useIsolate: false,
          ),
        ),
      );

      await _pumpIoUntil(
        tester,
        () => find.text('Export "Receipt 2026"').evaluate().isNotEmpty,
      );

      await tester.tap(find.text('Export Word (.docx)'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Include Scan Images'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await _pumpIoUntil(
        tester,
        () => find.textContaining('Saved to vault:').evaluate().isNotEmpty,
      );

      expect(find.textContaining('Saved to vault:'), findsOneWidget);
      final docxBytes = await tester.runAsync(() async {
        final exportsDir = Directory(
          p.join((await vault.getVaultRoot()).path, 'exports'),
        );
        final files = exportsDir.listSync().whereType<File>().toList();
        expect(files, hasLength(1));
        expect(files.single.path, endsWith('.docx'));
        return files.single.readAsBytes();
      });

      final archive = ZipDecoder().decodeBytes(docxBytes!);
      expect(archive.findFile('word/document.xml'), isNotNull);
      expect(archive.findFile('word/media/page_1.jpg'), isNotNull);
    });

    testWidgets(
      'applies initialWatermark and exports importedPdf to watermarked PDF and DOCX',
      (tester) async {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        await tester.runAsync(() async {
          final seedDoc = ScanDocument(
            id: 'seed',
            title: 'Seed',
            sourceType: DocumentSourceType.scan,
            pageCount: 1,
            byteSize: 256,
            createdAt: now,
            updatedAt: now,
          );
          const seedPage = ScanPage(
            id: 'sp1',
            documentId: 'seed',
            pageIndex: 0,
            originalRelPath: 'o.jpg',
            processedRelPath: 'p.jpg',
            thumbnailRelPath: 't.jpg',
            width: 160,
            height: 220,
          );
          final pdfBytes = await const PdfExportService().exportToBytes(
            document: seedDoc,
            pages: const [seedPage],
            fonts: fonts,
            ocrResults: {
              'sp1': const OcrPageResult(
                language: OcrLanguage.eng,
                fullText: 'ImportedContract',
                words: [
                  OcrWordBox(
                    text: 'ImportedContract',
                    left: 0.1,
                    top: 0.1,
                    right: 0.6,
                    bottom: 0.18,
                    confidence: 98,
                  ),
                ],
                durationMs: 40,
              ),
            },
            pageImages: {'sp1': _makeSyntheticJpeg()},
            useIsolate: false,
          );

          final pdfRel = vault.importedPdfRelPath('impDoc');
          await vault.writeBytesAtomic(pdfRel, pdfBytes);

          await repo.insertDocumentWithPages(
            ScanDocument(
              id: 'impDoc',
              title: 'Imported Contract',
              sourceType: DocumentSourceType.importedPdf,
              importedPdfRelPath: pdfRel,
              pageCount: 1,
              byteSize: pdfBytes.length,
              createdAt: now,
              updatedAt: now,
            ),
            const [
              ScanPage(
                id: 'ip1',
                documentId: 'impDoc',
                pageIndex: 0,
                originalRelPath: '',
                processedRelPath: '',
                thumbnailRelPath: '',
                width: 160,
                height: 220,
              ),
            ],
          );
        });

        await tester.pumpWidget(
          buildHarness(
            child: ExportSheet(
              documentId: 'impDoc',
              initialWatermark: const WatermarkConfig(
                enabled: true,
                text: 'DRAFT_WM',
                opacity: 0.25,
                tiled: false,
              ),
              fontLoader: () async => fonts,
              useIsolate: false,
            ),
          ),
        );

        await _pumpIoUntil(
          tester,
          () => find.text('Export "Imported Contract"').evaluate().isNotEmpty,
        );
        expect(find.text('DRAFT_WM'), findsOneWidget);

        // Save watermarked PDF.
        await tester.tap(find.text('Save'));
        await _pumpIoUntil(
          tester,
          () => find.textContaining('Saved to vault:').evaluate().isNotEmpty,
        );

        final pdfBytesOut = await tester.runAsync(() async {
          final exportsDir = Directory(
            p.join((await vault.getVaultRoot()).path, 'exports'),
          );
          final pdfOut = exportsDir.listSync().whereType<File>().firstWhere(
            (f) => f.path.endsWith('.pdf'),
          );
          return pdfOut.readAsBytes();
        });
        final reopened = pdoc.PdfDocument.open(pdfBytesOut!);
        final extractedPdf = pg.PdfTextExtractor.extract(reopened, 0);
        expect(extractedPdf.text, contains('ImportedContract'));
        expect(extractedPdf.text, contains('DRAFT_WM'));

        // Switch to DOCX and save from importedPdf.
        await tester.tap(find.text('Export Word (.docx)'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.text('Save'));
        await _pumpIoUntil(
          tester,
          () => find
              .byWidgetPredicate(
                (w) =>
                    w is Text &&
                    (w.data ?? '').contains('Saved to vault:') &&
                    (w.data ?? '').endsWith('.docx'),
              )
              .evaluate()
              .isNotEmpty,
        );

        final docxBytesOut = await tester.runAsync(() async {
          final exportsDir = Directory(
            p.join((await vault.getVaultRoot()).path, 'exports'),
          );
          final docxOut = exportsDir.listSync().whereType<File>().firstWhere(
            (f) => f.path.endsWith('.docx'),
          );
          return docxOut.readAsBytes();
        });
        final archive = ZipDecoder().decodeBytes(docxBytesOut!);
        final docXml = utf8.decode(
          archive.findFile('word/document.xml')!.content as List<int>,
        );
        expect(docXml, contains('ImportedContract'));
      },
    );

    testWidgets(
      'Save invokes user-visible publicSaveHandler for PDF and DOCX and shows Downloads/ScanIt path on 360dp phone',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final savedCalls =
            <({String fileName, String mimeType, int bytesLength})>[];

        await tester.pumpWidget(
          buildHarness(
            child: ExportSheet(
              documentId: 'doc1',
              fontLoader: () async => fonts,
              useIsolate: false,
              publicSaveHandler: (file, fileName, mimeType) async {
                savedCalls.add((
                  fileName: fileName,
                  mimeType: mimeType,
                  bytesLength: await file.length(),
                ));
                return 'Downloads/ScanIt/$fileName';
              },
            ),
          ),
        );

        await _pumpIoUntil(
          tester,
          () => find.text('Export "Receipt 2026"').evaluate().isNotEmpty,
        );
        expect(tester.takeException(), isNull);

        // Save PDF -> displays Downloads/ScanIt path.
        await tester.tap(find.text('Save'));
        await _pumpIoUntil(
          tester,
          () => find
              .textContaining('Saved to Downloads/ScanIt/')
              .evaluate()
              .isNotEmpty,
        );
        expect(savedCalls, hasLength(1));
        expect(savedCalls.first.fileName, endsWith('.pdf'));
        expect(savedCalls.first.mimeType, 'application/pdf');
        expect(savedCalls.first.bytesLength, greaterThan(0));
        expect(
          find.textContaining('Saved to Downloads/ScanIt/'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Switch to DOCX and Save -> displays Downloads/ScanIt/.docx path.
        await tester.tap(find.text('Export Word (.docx)'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.text('Save'));
        await _pumpIoUntil(
          tester,
          () => find
              .byWidgetPredicate(
                (w) =>
                    w is Text &&
                    (w.data ?? '').contains('Saved to Downloads/ScanIt/') &&
                    (w.data ?? '').endsWith('.docx'),
              )
              .evaluate()
              .isNotEmpty,
        );
        expect(savedCalls, hasLength(2));
        expect(savedCalls.last.fileName, endsWith('.docx'));
        expect(
          savedCalls.last.mimeType,
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        );
        expect(savedCalls.last.bytesLength, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
