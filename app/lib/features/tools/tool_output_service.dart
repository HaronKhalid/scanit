import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../export/pdf_export_service.dart';
import '../library/library_controller.dart';
import '../scanner/document_importer.dart';
import '../viewer/office_to_pdf.dart';
import '../viewer/open_document.dart';

/// What a tool works on: a library document or a file picked from the device.
class ToolInput {
  const ToolInput.document(ScanDocument this.document) : filePath = null;
  const ToolInput.file(String this.filePath) : document = null;

  final ScanDocument? document;
  final String? filePath;

  String get title =>
      document?.title ?? p.basenameWithoutExtension(filePath ?? 'Document');

  String? get folderId => document?.folderId;

  @override
  bool operator ==(Object other) =>
      other is ToolInput &&
      other.document?.id == document?.id &&
      other.filePath == filePath;

  @override
  int get hashCode => Object.hash(document?.id, filePath);
}

/// A PDF on disk produced for a tool; delete it with [dispose] when it is a
/// temporary export.
class ResolvedPdf {
  const ResolvedPdf(this.path, {this.temporary = false});
  final String path;
  final bool temporary;

  Future<void> dispose() async {
    if (!temporary) return;
    try {
      await File(path).delete();
    } catch (_) {}
  }
}

/// Shared plumbing for tools: getting a PDF for any input, temp files, and
/// saving results back into the library.
class ToolOutputService {
  ToolOutputService(this._ref);

  final Ref _ref;
  PdfExportFontBundle? _fonts;

  VaultStorage get _vault => _ref.read(vaultStorageProvider);

  /// A fresh temp path inside the vault (`temp/<name>`).
  Future<String> tempPath(String fileName) async {
    final safe = safeFileName(fileName);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final file = await _vault.resolveFile(_vault.tempRelPath('${stamp}_$safe'));
    await file.parent.create(recursive: true);
    return file.path;
  }

  /// Returns a PDF for [input], exporting scans/images and converting office
  /// files on the fly.
  Future<ResolvedPdf> resolvePdf(ToolInput input) async {
    final path = input.filePath;
    if (path != null) {
      final ext = p.extension(path).toLowerCase().replaceAll('.', '');
      if (ext == 'pdf') return ResolvedPdf(path);
      final converter = _ref.read(officeToPdfConverterProvider);
      if (converter.supports(ext)) {
        final out = await tempPath('${input.title}.pdf');
        await converter.convert(inputPath: path, outputPath: out);
        return ResolvedPdf(out, temporary: true);
      }
      throw UnsupportedError('Pick a PDF or an Office document.');
    }
    final doc = input.document!;
    final rel = doc.importedPdfRelPath;
    if (rel != null && rel.isNotEmpty) {
      final file = await _vault.resolveFile(rel);
      if (!file.existsSync()) {
        throw StateError('The file for "${doc.title}" is missing.');
      }
      if (isOfficeDocument(doc)) {
        final out = await tempPath('${doc.title}.pdf');
        await _ref
            .read(officeToPdfConverterProvider)
            .convert(inputPath: file.path, outputPath: out);
        return ResolvedPdf(out, temporary: true);
      }
      return ResolvedPdf(file.path);
    }
    final pages = await _ref
        .read(libraryRepositoryProvider)
        .getPagesForDocument(doc.id);
    if (pages.isEmpty) {
      throw StateError('"${doc.title}" has no pages.');
    }
    _fonts ??= await PdfExportFontBundle.loadFromAssets();
    final out = await tempPath('${doc.title}.pdf');
    final root = await _vault.getVaultRoot();
    await _ref
        .read(pdfExportServiceProvider)
        .exportToFile(
          document: doc,
          pages: pages,
          fonts: _fonts!,
          outputPath: out,
          vaultRootPath: root.path,
        );
    return ResolvedPdf(out, temporary: true);
  }

  /// Imports [pdfPath] into the library as a new PDF document.
  Future<ScanDocument?> savePdfToLibrary(
    String pdfPath, {
    required String title,
    String? folderId,
  }) async {
    final doc = await _ref
        .read(documentImporterProvider)
        .importPdfFile(pdfPath, title: title, folderId: folderId);
    await _ref.read(libraryControllerProvider.notifier).refresh();
    return doc;
  }

  /// Imports images into the library as one image document.
  Future<ScanDocument?> saveImagesToLibrary(
    List<String> paths, {
    required String title,
  }) async {
    final doc = await _ref
        .read(documentImporterProvider)
        .importImageFiles(paths, title: title, autoDetectQuad: false);
    await _ref.read(libraryControllerProvider.notifier).refresh();
    return doc;
  }

  Future<void> share(List<String> paths, {String? subject}) async {
    await SharePlus.instance.share(
      ShareParams(files: [for (final p in paths) XFile(p)], subject: subject),
    );
  }

  static const MethodChannel _exportChannel = MethodChannel(
    'com.scanit.app/exports',
  );

  /// Copies [path] into the public Downloads folder. Returns the display
  /// path, or null when saving is not available on this platform.
  Future<String?> saveToDownloads(String path, {String? fileName}) async {
    final name = fileName ?? p.basename(path);
    final ext = p.extension(name).toLowerCase();
    final mime = switch (ext) {
      '.pdf' => 'application/pdf',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.zip' => 'application/zip',
      '.docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      _ => 'application/octet-stream',
    };
    try {
      final res = await _exportChannel.invokeMapMethod<String, dynamic>(
        'saveToDownloads',
        {'sourcePath': path, 'fileName': name, 'mimeType': mime},
      );
      final display = res?['displayPath'] as String?;
      return (display == null || display.trim().isEmpty)
          ? 'Downloads/$name'
          : display.trim();
    } on MissingPluginException {
      return null;
    }
  }
}

/// Removes characters that are invalid in file names.
String safeFileName(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_');
  return cleaned.isEmpty ? 'document' : cleaned;
}

final toolOutputServiceProvider = Provider<ToolOutputService>(
  ToolOutputService.new,
);
