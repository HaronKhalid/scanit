import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_document/pdf_document.dart' as pdf_doc;
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../viewer/office_import.dart';
import '../viewer/office_model.dart';
import '../enhancement/image_pipeline.dart';
import 'batch_review_strip.dart';

/// Abstraction over gallery selection for testability.
abstract interface class GalleryPickerAdapter {
  Future<List<String>> pickImagePaths();
}

class ImagePickerGalleryAdapter implements GalleryPickerAdapter {
  ImagePickerGalleryAdapter({ImagePicker? picker})
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<List<String>> pickImagePaths() async {
    final files = await _picker.pickMultiImage();
    return files
        .map((f) => f.path)
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
  }
}

/// Abstraction over local SAF/file picking for testability.
abstract interface class LocalFilePickerAdapter {
  Future<List<String>> pickDocumentPaths();
}

class PlatformFilePickerAdapter implements LocalFilePickerAdapter {
  const PlatformFilePickerAdapter();

  @override
  Future<List<String>> pickDocumentPaths() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', ...kViewerExtensions],
    );
    return files
        .map((f) => f.path)
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
  }
}

/// Abstraction for inspecting PDF page counts and generating ONLY page 0's
/// thumbnail lazily on import.
abstract interface class PdfImportInspector {
  Future<int> readPageCount(String pdfPath);
  Future<Uint8List?> renderFirstPageThumbnail(String pdfPath);
}

class DefaultPdfImportInspector implements PdfImportInspector {
  const DefaultPdfImportInspector();

  @override
  Future<int> readPageCount(String pdfPath) async {
    return Isolate.run(() {
      final bytes = File(pdfPath).readAsBytesSync();
      final doc = pdf_doc.PdfDocument.open(bytes);
      return doc.pageCount;
    });
  }

  @override
  Future<Uint8List?> renderFirstPageThumbnail(String pdfPath) async {
    // pdfx only renders on Android/iOS/macOS/Windows; elsewhere (e.g. Linux
    // CI) it throws asynchronously, so skip the thumbnail.
    if (!pdfRenderingSupported) return null;
    try {
      final doc = await pdfx.PdfDocument.openFile(pdfPath);
      try {
        if (doc.pagesCount <= 0) return null;
        final page = await doc.getPage(1);
        try {
          const targetW = 300.0;
          final targetH = page.width > 0
              ? (300.0 * page.height / page.width)
              : 420.0;
          final rendered = await page.render(
            width: targetW,
            height: targetH,
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: 80,
          );
          return rendered?.bytes;
        } finally {
          await page.close();
        }
      } finally {
        await doc.close();
      }
    } catch (_) {
      return null;
    }
  }
}

/// Whether the native PDF renderer (`pdfx`) is available on this platform.
bool get pdfRenderingSupported =>
    Platform.isAndroid ||
    Platform.isIOS ||
    Platform.isMacOS ||
    Platform.isWindows;

/// Imports camera batches, gallery images, and local image/PDF files into
/// [VaultStorage] and [LibraryRepository] with atomic file persistence.
class DocumentImporter {
  DocumentImporter({
    required VaultStorage vaultStorage,
    required LibraryRepository libraryRepository,
    GalleryPickerAdapter? galleryPicker,
    LocalFilePickerAdapter? filePicker,
    PdfImportInspector? pdfInspector,
    Uuid? uuid,
  }) : _vault = vaultStorage,
       _library = libraryRepository,
       _galleryPicker = galleryPicker ?? ImagePickerGalleryAdapter(),
       _filePicker = filePicker ?? const PlatformFilePickerAdapter(),
       _pdfInspector = pdfInspector ?? const DefaultPdfImportInspector(),
       _uuid = uuid ?? const Uuid();

  final VaultStorage _vault;
  final LibraryRepository _library;
  final GalleryPickerAdapter _galleryPicker;
  final LocalFilePickerAdapter _filePicker;
  final PdfImportInspector _pdfInspector;
  final Uuid _uuid;

  /// Persists a multi-page camera capture session as a new [ScanDocument].
  ///
  /// When [deferInitialCropProcessing] is `true`, page `0` skips heavy
  /// filter/warp pixel processing before navigating to `CropPerspectiveScreen`
  /// (while still persisting the immutable original, fallback processed/thumb
  /// files, and SQLite rows atomically).
  Future<ScanDocument?> importCapturedBatch(
    List<BatchCapturedPage> capturedPages, {
    String? title,
    String? folderId,
    ScanQuality quality = ScanQuality.high,
    FilterPreset defaultFilter = FilterPreset.magic,
    bool deferInitialCropProcessing = false,
    bool detectMissingQuads = true,
  }) async {
    if (capturedPages.isEmpty) return null;

    final docId = _uuid.v4();
    final now = DateTime.now();
    final docTitle = title ?? _defaultTitle('Scan', now);
    final scanPages = <ScanPage>[];
    var totalBytes = 0;

    for (var i = 0; i < capturedPages.length; i++) {
      final item = capturedPages[i];
      final pageId = _uuid.v4();
      final origRel = _vault.originalPageRelPath(docId, pageId);
      final procRel = _vault.processedPageRelPath(docId, pageId);
      final thumbRel = _vault.pageThumbnailRelPath(docId, pageId);

      final origFile = await _copyAsOriginalJpeg(item.sourcePath, origRel);
      final origBytesLen = await origFile.length();
      totalBytes += origBytesLen;

      // The live preview may not have locked onto the page; detect the
      // borders on the full-resolution photo instead of keeping the frame.
      var cropQuad = item.detectedQuad;
      if (cropQuad == null && detectMissingQuads) {
        try {
          cropQuad = await detectDocumentQuad(await origFile.readAsBytes());
        } catch (_) {
          cropQuad = null;
        }
      }
      final params = EnhancementParams(
        filter: defaultFilter,
        rotationQuarterTurns: item.rotationQuarterTurns,
        cropQuad: cropQuad ?? QuadPoints.fullFrame,
      );

      final int pageWidth;
      final int pageHeight;

      if (deferInitialCropProcessing && i == 0) {
        final dims = await _readImageDimensionsFast(origFile.path);
        await _vault.copyFileAtomic(origFile.path, procRel);
        await _vault.copyFileAtomic(origFile.path, thumbRel);
        totalBytes += origBytesLen * 2;
        pageWidth = dims.$1;
        pageHeight = dims.$2;
      } else {
        final procFile = await _vault.resolveFile(procRel);
        final thumbFile = await _vault.resolveFile(thumbRel);

        final processed = await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: origFile.path,
            outputPath: procFile.path,
            thumbPath: thumbFile.path,
            params: params,
            maxOutputDim: quality.maxDim,
            jpegQuality: quality.jpegQuality,
          ),
        );
        totalBytes += processed.byteSize;
        if (thumbFile.existsSync()) {
          totalBytes += await thumbFile.length();
        }
        pageWidth = processed.width;
        pageHeight = processed.height;
      }

      scanPages.add(
        ScanPage(
          id: pageId,
          documentId: docId,
          pageIndex: i,
          originalRelPath: origRel,
          processedRelPath: procRel,
          thumbnailRelPath: thumbRel,
          width: pageWidth,
          height: pageHeight,
          enhancement: params,
        ),
      );
    }

    final docThumbRel = _vault.documentThumbnailRelPath(docId);
    final firstThumbFile = await _vault.resolveFile(
      scanPages.first.thumbnailRelPath,
    );
    if (firstThumbFile.existsSync()) {
      await _vault.copyFileAtomic(firstThumbFile.path, docThumbRel);
    }

    final doc = ScanDocument(
      id: docId,
      title: docTitle,
      folderId: folderId,
      sourceType: DocumentSourceType.scan,
      pageCount: scanPages.length,
      byteSize: totalBytes,
      thumbnailRelPath: docThumbRel,
      createdAt: now,
      updatedAt: now,
    );
    await _library.insertDocumentWithPages(doc, scanPages);
    return doc;
  }

  /// Appends newly captured pages onto an existing [ScanDocument].
  Future<ScanDocument?> appendPagesToDocument(
    String documentId,
    List<BatchCapturedPage> capturedPages, {
    ScanQuality quality = ScanQuality.high,
    FilterPreset defaultFilter = FilterPreset.magic,
  }) async {
    final doc = await _library.getDocument(documentId);
    if (doc == null || capturedPages.isEmpty) return doc;

    final existingPages = await _library.getPagesForDocument(documentId);
    final newPages = <ScanPage>[];
    var addedBytes = 0;

    for (var i = 0; i < capturedPages.length; i++) {
      final item = capturedPages[i];
      final pageId = _uuid.v4();
      final origRel = _vault.originalPageRelPath(documentId, pageId);
      final procRel = _vault.processedPageRelPath(documentId, pageId);
      final thumbRel = _vault.pageThumbnailRelPath(documentId, pageId);

      final origFile = await _copyAsOriginalJpeg(item.sourcePath, origRel);
      addedBytes += await origFile.length();

      final procFile = await _vault.resolveFile(procRel);
      final thumbFile = await _vault.resolveFile(thumbRel);

      final params = EnhancementParams(
        filter: defaultFilter,
        rotationQuarterTurns: item.rotationQuarterTurns,
        cropQuad: item.detectedQuad ?? QuadPoints.fullFrame,
      );

      final processed = await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: origFile.path,
          outputPath: procFile.path,
          thumbPath: thumbFile.path,
          params: params,
          maxOutputDim: quality.maxDim,
          jpegQuality: quality.jpegQuality,
        ),
      );
      addedBytes += processed.byteSize;
      if (thumbFile.existsSync()) {
        addedBytes += await thumbFile.length();
      }

      newPages.add(
        ScanPage(
          id: pageId,
          documentId: documentId,
          pageIndex: existingPages.length + i,
          originalRelPath: origRel,
          processedRelPath: procRel,
          thumbnailRelPath: thumbRel,
          width: processed.width,
          height: processed.height,
          enhancement: params,
        ),
      );
    }

    var docThumbRel = doc.thumbnailRelPath;
    if ((docThumbRel == null || docThumbRel.isEmpty) && newPages.isNotEmpty) {
      final firstThumbFile = await _vault.resolveFile(
        newPages.first.thumbnailRelPath,
      );
      if (firstThumbFile.existsSync()) {
        docThumbRel = _vault.documentThumbnailRelPath(documentId);
        await _vault.copyFileAtomic(firstThumbFile.path, docThumbRel);
      }
    }

    final updatedDoc = doc.copyWith(
      pageCount: existingPages.length + newPages.length,
      byteSize: doc.byteSize + addedBytes,
      thumbnailRelPath: docThumbRel,
      updatedAt: DateTime.now(),
    );
    await _library.insertDocumentWithPages(updatedDoc, [
      ...existingPages,
      ...newPages,
    ]);
    return updatedDoc;
  }

  /// Opens the gallery picker and imports selected images as a document.
  Future<List<ScanDocument>> importFromGallery({
    String? folderId,
    ScanQuality quality = ScanQuality.high,
    bool autoDetectQuad = true,
  }) async {
    final paths = await _galleryPicker.pickImagePaths();
    if (paths.isEmpty) return const [];
    final doc = await importImageFiles(
      paths,
      folderId: folderId,
      quality: quality,
      autoDetectQuad: autoDetectQuad,
    );
    return doc == null ? const [] : [doc];
  }

  /// Opens the local file picker for images and PDFs.
  Future<List<ScanDocument>> importFromFiles({
    String? folderId,
    ScanQuality quality = ScanQuality.high,
    bool autoDetectQuad = true,
  }) async {
    final paths = await _filePicker.pickDocumentPaths();
    if (paths.isEmpty) return const [];

    final pdfPaths = <String>[];
    final imagePaths = <String>[];
    final officePaths = <String>[];
    for (final path in paths) {
      final ext = p.extension(path).toLowerCase();
      if (ext == '.pdf') {
        pdfPaths.add(path);
      } else if (kOfficeExtensions.contains(ext.replaceAll('.', ''))) {
        officePaths.add(path);
      } else {
        imagePaths.add(path);
      }
    }

    final imported = <ScanDocument>[];
    for (final pdfPath in pdfPaths) {
      final doc = await importPdfFile(pdfPath, folderId: folderId);
      if (doc != null) imported.add(doc);
    }
    for (final officePath in officePaths) {
      final doc = await importOfficeFile(officePath, folderId: folderId);
      if (doc != null) imported.add(doc);
    }
    if (imagePaths.isNotEmpty) {
      final doc = await importImageFiles(
        imagePaths,
        folderId: folderId,
        quality: quality,
        autoDetectQuad: autoDetectQuad,
      );
      if (doc != null) imported.add(doc);
    }
    return imported;
  }

  /// Imports one or more local image files into a single [ScanDocument].
  Future<ScanDocument?> importImageFiles(
    List<String> imagePaths, {
    String? title,
    String? folderId,
    ScanQuality quality = ScanQuality.high,
    bool autoDetectQuad = true,
  }) async {
    final existing = imagePaths.where((e) => File(e).existsSync()).toList();
    if (existing.isEmpty) return null;

    final docId = _uuid.v4();
    final now = DateTime.now();
    final docTitle =
        title ??
        (existing.length == 1
            ? _cleanTitleFromPath(existing.first)
            : _defaultTitle('Imported', now));

    final scanPages = <ScanPage>[];
    var totalBytes = 0;

    for (var i = 0; i < existing.length; i++) {
      final sourcePath = existing[i];
      final pageId = _uuid.v4();
      final origRel = _vault.originalPageRelPath(docId, pageId);
      final procRel = _vault.processedPageRelPath(docId, pageId);
      final thumbRel = _vault.pageThumbnailRelPath(docId, pageId);

      final origFile = await _copyAsOriginalJpeg(sourcePath, origRel);
      totalBytes += await origFile.length();

      QuadPoints detected = QuadPoints.fullFrame;
      if (autoDetectQuad) {
        final origBytes = await origFile.readAsBytes();
        detected = await detectDocumentQuad(origBytes) ?? QuadPoints.fullFrame;
      }

      final procFile = await _vault.resolveFile(procRel);
      final thumbFile = await _vault.resolveFile(thumbRel);
      final params = EnhancementParams(
        filter: FilterPreset.original,
        autoDeskew: false,
        shadowRemoval: false,
        cropQuad: detected,
      );

      final processed = await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: origFile.path,
          outputPath: procFile.path,
          thumbPath: thumbFile.path,
          params: params,
          maxOutputDim: quality.maxDim,
          jpegQuality: quality.jpegQuality,
        ),
      );
      totalBytes += processed.byteSize;
      if (thumbFile.existsSync()) {
        totalBytes += await thumbFile.length();
      }

      scanPages.add(
        ScanPage(
          id: pageId,
          documentId: docId,
          pageIndex: i,
          originalRelPath: origRel,
          processedRelPath: procRel,
          thumbnailRelPath: thumbRel,
          width: processed.width,
          height: processed.height,
          enhancement: params,
        ),
      );
    }

    final docThumbRel = _vault.documentThumbnailRelPath(docId);
    final firstThumbFile = await _vault.resolveFile(
      scanPages.first.thumbnailRelPath,
    );
    if (firstThumbFile.existsSync()) {
      await _vault.copyFileAtomic(firstThumbFile.path, docThumbRel);
    }

    final doc = ScanDocument(
      id: docId,
      title: docTitle,
      folderId: folderId,
      sourceType: DocumentSourceType.importedImage,
      pageCount: scanPages.length,
      byteSize: totalBytes,
      thumbnailRelPath: docThumbRel,
      createdAt: now,
      updatedAt: now,
    );
    await _library.insertDocumentWithPages(doc, scanPages);
    return doc;
  }

  /// Imports an existing PDF honoring the lazy-page invariant:
  /// copies `source.pdf` atomically, reads `pageCount`, generates ONLY page 0's
  /// thumbnail lazily, and leaves page `originalRelPath`/`processedRelPath` empty.
  Future<ScanDocument?> importPdfFile(
    String pdfPath, {
    String? title,
    String? folderId,
  }) async {
    final srcFile = File(pdfPath);
    if (!srcFile.existsSync()) return null;

    final docId = _uuid.v4();
    final now = DateTime.now();
    final pdfRel = _vault.importedPdfRelPath(docId);
    final storedPdf = await _vault.copyFileAtomic(pdfPath, pdfRel);
    final pdfSize = await storedPdf.length();

    final pageCount = await _pdfInspector.readPageCount(storedPdf.path);
    if (pageCount <= 0) {
      await _vault.deleteDocumentDir(docId);
      return null;
    }

    String? docThumbRel;
    final firstThumbBytes = await _pdfInspector.renderFirstPageThumbnail(
      storedPdf.path,
    );
    if (firstThumbBytes != null && firstThumbBytes.isNotEmpty) {
      docThumbRel = _vault.documentThumbnailRelPath(docId);
      await _vault.writeBytesAtomic(docThumbRel, firstThumbBytes);
    }

    final pages = List<ScanPage>.generate(
      pageCount,
      (index) => ScanPage(
        id: _uuid.v4(),
        documentId: docId,
        pageIndex: index,
        originalRelPath: '',
        processedRelPath: '',
        thumbnailRelPath: index == 0 ? (docThumbRel ?? '') : '',
        width: 0,
        height: 0,
      ),
      growable: false,
    );

    final doc = ScanDocument(
      id: docId,
      title: title ?? _cleanTitleFromPath(pdfPath),
      folderId: folderId,
      sourceType: DocumentSourceType.importedPdf,
      importedPdfRelPath: pdfRel,
      pageCount: pageCount,
      byteSize: pdfSize,
      thumbnailRelPath: docThumbRel,
      createdAt: now,
      updatedAt: now,
    );
    await _library.insertDocumentWithPages(doc, pages);
    return doc;
  }

  /// Imports a Word/PowerPoint/Excel/OpenDocument/text file in its original
  /// format. The file is shown by the in-app viewer; its text is cached for
  /// library search and a preview thumbnail is generated.
  Future<ScanDocument?> importOfficeFile(
    String filePath, {
    String? title,
    String? folderId,
  }) async {
    final srcFile = File(filePath);
    if (!srcFile.existsSync()) return null;
    final ext = p.extension(filePath).toLowerCase().replaceAll('.', '');
    final format = OfficeFormat.fromExtension(ext);
    if (format == OfficeFormat.unknown || format == OfficeFormat.pdf) {
      return null;
    }

    final docId = _uuid.v4();
    final now = DateTime.now();
    final rel = _vault.importedFileRelPath(docId, ext);
    final stored = await _vault.copyFileAtomic(filePath, rel);
    final size = await stored.length();

    final summary = await summarizeOfficeFile(stored.path, format);
    String? thumbRel;
    if (summary.thumbnailJpeg != null) {
      thumbRel = _vault.documentThumbnailRelPath(docId);
      await _vault.writeBytesAtomic(thumbRel, summary.thumbnailJpeg!);
    }

    final doc = ScanDocument(
      id: docId,
      title: title ?? _cleanTitleFromPath(filePath),
      folderId: folderId,
      sourceType: DocumentSourceType.importedOffice,
      importedPdfRelPath: rel,
      pageCount: summary.unitCount,
      byteSize: size,
      thumbnailRelPath: thumbRel,
      ocrTextCache: summary.searchText,
      createdAt: now,
      updatedAt: now,
    );
    await _library.insertDocumentWithPages(doc, const []);
    return doc;
  }

  Future<File> _copyAsOriginalJpeg(String sourcePath, String origRel) async {
    final ext = p.extension(sourcePath).toLowerCase();
    if (ext == '.jpg' || ext == '.jpeg') {
      return _vault.copyFileAtomic(sourcePath, origRel);
    }
    final jpgBytes = await Isolate.run(() {
      final raw = File(sourcePath).readAsBytesSync();
      final decoded = img.decodeImage(raw);
      if (decoded == null) {
        return raw;
      }
      final baked = img.bakeOrientation(decoded);
      return Uint8List.fromList(img.encodeJpg(baked, quality: 95));
    });
    return _vault.writeBytesAtomic(origRel, jpgBytes);
  }

  static Future<(int, int)> _readImageDimensionsFast(String path) async {
    return Isolate.run(() {
      final bytes = File(path).readAsBytesSync();
      final jpgInfo = img.JpegDecoder().startDecode(bytes);
      if (jpgInfo != null && jpgInfo.width > 0 && jpgInfo.height > 0) {
        return (jpgInfo.width, jpgInfo.height);
      }
      final decoded = img.decodeImage(bytes);
      if (decoded != null) {
        return (decoded.width, decoded.height);
      }
      return (1000, 1400);
    });
  }

  static String _cleanTitleFromPath(String path) {
    final base = p.basenameWithoutExtension(path).trim();
    return base.isEmpty ? 'Document' : base;
  }

  static String _defaultTitle(String prefix, DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '$prefix ${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }
}

final documentImporterProvider = Provider<DocumentImporter>((ref) {
  return DocumentImporter(
    vaultStorage: ref.watch(vaultStorageProvider),
    libraryRepository: ref.watch(libraryRepositoryProvider),
  );
});
