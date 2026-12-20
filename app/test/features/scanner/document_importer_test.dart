import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/features/scanner/batch_review_strip.dart';
import 'package:scanit/features/scanner/document_importer.dart';
import 'package:scanit/features/viewer/open_document.dart';

import '../viewer/office_fixtures.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeGalleryPicker implements GalleryPickerAdapter {
  _FakeGalleryPicker(this.paths);
  final List<String> paths;
  @override
  Future<List<String>> pickImagePaths() async => paths;
}

class _FakeFilePicker implements LocalFilePickerAdapter {
  _FakeFilePicker(this.paths);
  final List<String> paths;
  @override
  Future<List<String>> pickDocumentPaths() async => paths;
}

class _FakePdfInspector extends DefaultPdfImportInspector {
  _FakePdfInspector({this.thumbBytes});
  final Uint8List? thumbBytes;
  int thumbRenderCalls = 0;

  @override
  Future<Uint8List?> renderFirstPageThumbnail(String pdfPath) async {
    thumbRenderCalls++;
    return thumbBytes;
  }
}

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scanit_importer_test_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'importer_test.db'),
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

  Future<String> writeSampleImage(String name) async {
    final im = img.Image(width: 200, height: 280, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(230, 232, 236));
    img.fillRect(
      im,
      x1: 30,
      y1: 50,
      x2: 170,
      y2: 66,
      color: img.ColorRgb8(20, 25, 30),
    );
    final filePath = p.join(tempDir.path, name);
    await File(filePath).writeAsBytes(img.encodeJpg(im, quality: 90));
    return filePath;
  }

  Future<String> writeSamplePdf(String name, int pageCount) async {
    final pdf = pw.Document();
    for (var i = 0; i < pageCount; i++) {
      pdf.addPage(
        pw.Page(build: (_) => pw.Center(child: pw.Text('Page ${i + 1}'))),
      );
    }
    final bytes = await pdf.save();
    final filePath = p.join(tempDir.path, name);
    await File(filePath).writeAsBytes(bytes);
    return filePath;
  }

  test('importCapturedBatch writes immutable originals, processed JPEGs, thumbs, and SQLite rows', () async {
    final img1 = await writeSampleImage('cap1.jpg');
    final img2 = await writeSampleImage('cap2.jpg');

    final importer = DocumentImporter(
      vaultStorage: vault,
      libraryRepository: repo,
    );

    final doc = await importer.importCapturedBatch([
      BatchCapturedPage(
        id: 'b1',
        sourcePath: img1,
        capturedAt: DateTime(2026, 12, 7),
      ),
      BatchCapturedPage(
        id: 'b2',
        sourcePath: img2,
        capturedAt: DateTime(2026, 12, 7),
      ),
    ], title: 'Receipt Batch');

    expect(doc, isNotNull);
    expect(doc!.sourceType, DocumentSourceType.scan);
    expect(doc.pageCount, 2);

    final pages = await repo.getPagesForDocument(doc.id);
    expect(pages.length, 2);
    for (final page in pages) {
      expect(
        (await vault.resolveFile(page.originalRelPath)).existsSync(),
        isTrue,
      );
      expect(
        (await vault.resolveFile(page.processedRelPath)).existsSync(),
        isTrue,
      );
      expect(
        (await vault.resolveFile(page.thumbnailRelPath)).existsSync(),
        isTrue,
      );
    }
    expect(
      (await vault.resolveFile(doc.thumbnailRelPath!)).existsSync(),
      isTrue,
    );
  });

  test(
    'importFromGallery imports selected images into LibraryRepository',
    () async {
      final imgPath = await writeSampleImage('gallery_doc.jpg');
      final importer = DocumentImporter(
        vaultStorage: vault,
        libraryRepository: repo,
        galleryPicker: _FakeGalleryPicker([imgPath]),
      );

      final docs = await importer.importFromGallery();
      expect(docs.length, 1);
      expect(docs.single.sourceType, DocumentSourceType.importedImage);
      expect(docs.single.title, 'gallery_doc');
      expect((await repo.getPagesForDocument(docs.single.id)).length, 1);
    },
  );

  test('importFromFiles enforces importedPdf lazy-page invariant', () async {
    final pdfPath = await writeSamplePdf('contract.pdf', 3);
    final fakeThumb = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
    final inspector = _FakePdfInspector(thumbBytes: fakeThumb);
    final importer = DocumentImporter(
      vaultStorage: vault,
      libraryRepository: repo,
      filePicker: _FakeFilePicker([pdfPath]),
      pdfInspector: inspector,
    );

    final docs = await importer.importFromFiles();
    expect(docs.length, 1);
    final doc = docs.single;
    expect(doc.sourceType, DocumentSourceType.importedPdf);
    expect(doc.pageCount, 3);
    expect(doc.importedPdfRelPath, isNotNull);
    expect(
      (await vault.resolveFile(doc.importedPdfRelPath!)).existsSync(),
      isTrue,
    );
    expect(inspector.thumbRenderCalls, 1);

    final pages = await repo.getPagesForDocument(doc.id);
    expect(pages.length, 3);
    // Lazy invariant: no eager rasterization of pages into JPEG files.
    for (var i = 0; i < pages.length; i++) {
      expect(pages[i].originalRelPath, isEmpty);
      expect(pages[i].processedRelPath, isEmpty);
      if (i == 0) {
        expect(pages[i].thumbnailRelPath, isNotEmpty);
      } else {
        expect(pages[i].thumbnailRelPath, isEmpty);
      }
    }
  });

  test('importFromFiles keeps office files in their original format', () async {
    final docxPath = p.join(tempDir.path, 'Quarterly report.docx');
    await File(docxPath).writeAsBytes(buildDocx());
    final pptxPath = p.join(tempDir.path, 'Deck.pptx');
    await File(pptxPath).writeAsBytes(buildPptx());
    final importer = DocumentImporter(
      vaultStorage: vault,
      libraryRepository: repo,
      filePicker: _FakeFilePicker([docxPath, pptxPath]),
    );

    final docs = await importer.importFromFiles();
    expect(docs, hasLength(2));
    final word = docs.firstWhere((d) => d.title == 'Quarterly report');
    expect(word.sourceType, DocumentSourceType.importedOffice);
    expect(word.importedPdfRelPath, endsWith('source.docx'));
    expect(word.pageCount, 2);
    expect(word.ocrTextCache, contains('Quarterly report'));
    expect(word.thumbnailRelPath, isNotNull);
    expect(
      (await vault.resolveFile(word.thumbnailRelPath!)).existsSync(),
      isTrue,
    );
    expect(isOfficeDocument(word), isTrue);

    final deck = docs.firstWhere((d) => d.title == 'Deck');
    expect(deck.pageCount, 2);
    expect(deck.importedPdfRelPath, endsWith('source.pptx'));

    final stored = await repo.getDocument(word.id);
    expect(stored?.sourceType, DocumentSourceType.importedOffice);
    expect(await repo.getPagesForDocument(word.id), isEmpty);
  });

  test('importOfficeFile rejects unknown and missing files', () async {
    final importer = DocumentImporter(
      vaultStorage: vault,
      libraryRepository: repo,
    );
    final zip = p.join(tempDir.path, 'a.zip');
    await File(zip).writeAsString('x');
    expect(await importer.importOfficeFile(zip), isNull);
    expect(
      await importer.importOfficeFile(p.join(tempDir.path, 'no.docx')),
      isNull,
    );
  });

  test(
    'appendPagesToDocument appends pages onto existing ScanDocument',
    () async {
      final img1 = await writeSampleImage('p1.jpg');
      final img2 = await writeSampleImage('p2.jpg');
      final img3 = await writeSampleImage('p3.jpg');

      final importer = DocumentImporter(
        vaultStorage: vault,
        libraryRepository: repo,
      );

      final initialDoc = await importer.importCapturedBatch([
        BatchCapturedPage(
          id: 'b1',
          sourcePath: img1,
          capturedAt: DateTime(2026, 12, 7),
        ),
      ], title: 'Append Test');
      expect(initialDoc, isNotNull);
      expect(initialDoc!.pageCount, 1);

      final updatedDoc = await importer.appendPagesToDocument(initialDoc.id, [
        BatchCapturedPage(
          id: 'b2',
          sourcePath: img2,
          capturedAt: DateTime(2026, 12, 7),
        ),
        BatchCapturedPage(
          id: 'b3',
          sourcePath: img3,
          capturedAt: DateTime(2026, 12, 7),
        ),
      ]);

      expect(updatedDoc, isNotNull);
      expect(updatedDoc!.pageCount, 3);
      expect(updatedDoc.byteSize, greaterThan(initialDoc.byteSize));

      final pages = await repo.getPagesForDocument(initialDoc.id);
      expect(pages.length, 3);
      expect(pages.map((p) => p.pageIndex).toList(), [0, 1, 2]);
      for (final page in pages) {
        expect(
          (await vault.resolveFile(page.originalRelPath)).existsSync(),
          isTrue,
        );
        expect(
          (await vault.resolveFile(page.processedRelPath)).existsSync(),
          isTrue,
        );
      }
    },
  );
}
