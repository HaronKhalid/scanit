import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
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
      await tempDir.delete(recursive: true);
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
              shareHandler: (file, title) async {
                shared.add(file);
              },
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.text('Export "Receipt 2026"'), findsOneWidget);
        expect(find.text('Searchable OCR PDF'), findsOneWidget);

        // Enable watermark toggle.
        await tester.tap(find.text('Add Watermark'));
        await tester.pumpAndSettle();
        expect(find.text('Watermark text'), findsOneWidget);

        // Tap Share (exports PDF and invokes shareHandler).
        await tester.tap(find.text('Share'));
        await tester.pumpAndSettle();

        expect(shared, hasLength(1));
        final outFile = shared.single;
        expect(outFile.existsSync(), isTrue);
        expect(outFile.path, endsWith('.pdf'));
        final bytes = await outFile.readAsBytes();
        expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
        expect(find.textContaining('Saved to vault:'), findsOneWidget);
      },
    );

    testWidgets('switches to DOCX format and saves valid OOXML ZIP to vault', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildHarness(
          child: ExportSheet(documentId: 'doc1', fontLoader: () async => fonts),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.text('Export Word (.docx)'));
      await tester.pumpAndSettle();
      expect(find.text('Include Scan Images'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Saved to vault:'), findsOneWidget);
      final exportsDir = Directory(
        p.join((await vault.getVaultRoot()).path, 'exports'),
      );
      final files = exportsDir.listSync().whereType<File>().toList();
      expect(files, hasLength(1));
      expect(files.single.path, endsWith('.docx'));

      final archive = ZipDecoder().decodeBytes(
        await files.single.readAsBytes(),
      );
      expect(archive.findFile('word/document.xml'), isNotNull);
      expect(archive.findFile('word/media/page_1.jpg'), isNotNull);
    });
  });
}
