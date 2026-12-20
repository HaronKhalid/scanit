import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../editor/pdf_manipulation_service.dart';
import '../tools/pdf_tools_service.dart' show pdfPageRasterizerProvider;
import 'docx_export_service.dart';
import 'pdf_export_service.dart';

/// Output formats offered by the export sheet.
enum ExportFormat {
  pdf,
  docx,

  /// JPG per page (a .zip when there is more than one page).
  images,

  /// Plain text (.txt) from the recognised/embedded text.
  text,
}

typedef ExportShareHandler = Future<void> Function(File file, String title);
typedef ExportFontLoader = Future<PdfExportFontBundle> Function();
typedef PublicExportSaveHandler = Future<String?> Function(
  File file,
  String fileName,
  String mimeType,
);

/// Modal bottom sheet allowing users to export a [ScanDocument] as a
/// Standard/Searchable PDF (with optional watermark) or Word (`.docx`) file,
/// save it to `VaultStorage.exportRelPath(...)` plus a user-visible location
/// (`Downloads/ScanIt` on Android 10+ or SAF save dialog), and share via `share_plus`.
class ExportSheet extends ConsumerStatefulWidget {
  const ExportSheet({
    super.key,
    required this.documentId,
    this.initialFormat = ExportFormat.pdf,
    this.initialWatermark,
    this.shareHandler,
    this.publicSaveHandler,
    this.fontLoader,
    this.useIsolate = true,
  });

  final String documentId;
  final ExportFormat initialFormat;
  final WatermarkConfig? initialWatermark;
  final ExportShareHandler? shareHandler;
  final PublicExportSaveHandler? publicSaveHandler;
  final ExportFontLoader? fontLoader;
  final bool useIsolate;

  static Future<File?> show(
    BuildContext context, {
    required String documentId,
    ExportFormat initialFormat = ExportFormat.pdf,
    WatermarkConfig? initialWatermark,
    ExportShareHandler? shareHandler,
    PublicExportSaveHandler? publicSaveHandler,
    ExportFontLoader? fontLoader,
    bool useIsolate = true,
  }) {
    return showModalBottomSheet<File>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ExportSheet(
        documentId: documentId,
        initialFormat: initialFormat,
        initialWatermark: initialWatermark,
        shareHandler: shareHandler,
        publicSaveHandler: publicSaveHandler,
        fontLoader: fontLoader,
        useIsolate: useIsolate,
      ),
    );
  }

  @override
  ConsumerState<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends ConsumerState<ExportSheet> {
  late ExportFormat _format;
  bool _searchableOcr = true;
  bool _includeWatermark = false;
  bool _includeDocxImages = true;
  final TextEditingController _watermarkController = TextEditingController(
    text: 'CONFIDENTIAL',
  );
  final TextEditingController _fileNameController = TextEditingController();

  bool _loadingDoc = true;
  bool _exporting = false;
  String? _errorMessage;
  File? _savedFile;
  String? _publicSavedPath;

  ScanDocument? _document;
  List<ScanPage> _pages = const [];

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat;
    final initialWm = widget.initialWatermark;
    if (initialWm != null) {
      _includeWatermark = initialWm.enabled;
      if (initialWm.text.trim().isNotEmpty) {
        _watermarkController.text = initialWm.text;
      }
    }
    _loadDocument();
  }

  @override
  void dispose() {
    _watermarkController.dispose();
    _fileNameController.dispose();
    super.dispose();
  }

  Future<void> _loadDocument() async {
    try {
      final repo = ref.read(libraryRepositoryProvider);
      final doc = await repo.getDocument(widget.documentId);
      final pages = doc == null
          ? const <ScanPage>[]
          : await repo.getPagesForDocument(doc.id);
      if (!mounted) return;
      if (doc != null && _fileNameController.text.isEmpty) {
        _fileNameController.text = doc.title;
      }
      setState(() {
        _document = doc;
        _pages = pages;
        _loadingDoc = false;
        if (doc == null) {
          _errorMessage = 'Document not found.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDoc = false;
        _errorMessage = 'Failed to load document: $e';
      });
    }
  }

  Future<Map<String, OcrPageResult>> _loadOcrResults(
    VaultStorage vault,
    List<ScanPage> pages,
  ) async {
    final results = <String, OcrPageResult>{};
    for (final page in pages) {
      final rel = page.ocrJsonRelPath;
      if (rel != null && rel.isNotEmpty) {
        final file = await vault.resolveFile(rel);
        if (file.existsSync()) {
          try {
            final decoded =
                jsonDecode(await file.readAsString()) as Map<String, dynamic>;
            results[page.id] = OcrPageResult.fromJson(decoded);
            continue;
          } catch (_) {
            // Fall through to ocrPlainText fallback.
          }
        }
      }
      if (page.ocrPlainText.trim().isNotEmpty) {
        final text = page.ocrPlainText.trim();
        results[page.id] = OcrPageResult(
          language: PdfExportService.containsArabicOrUrdu(text)
              ? OcrLanguage.urd
              : OcrLanguage.eng,
          fullText: text,
          words: const [],
          durationMs: 0,
        );
      }
    }
    return results;
  }

  Future<Map<String, Uint8List>> _loadSignaturePngs(
    VaultStorage vault,
    LibraryRepository repo,
    List<ScanPage> pages,
  ) async {
    final neededIds = <String>{};
    for (final page in pages) {
      final anns = PageAnnotation.listFromJsonString(page.annotationsJson);
      for (final ann in anns) {
        if (ann is SignatureAnnotation) {
          neededIds.add(ann.signatureAssetId);
        }
      }
    }
    if (neededIds.isEmpty) return const {};

    final assets = await repo.listSignatures();
    final map = <String, Uint8List>{};
    for (final asset in assets) {
      if (!neededIds.contains(asset.id)) continue;
      final file = await vault.resolveFile(asset.imageRelPath);
      if (file.existsSync()) {
        map[asset.id] = await file.readAsBytes();
      }
    }
    return map;
  }

  /// Page texts in order (OCR results first, then the document cache).
  String _plainText(ScanDocument doc, Map<String, OcrPageResult> ocr) {
    final ordered = [..._pages]
      ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
    final parts = <String>[
      for (final p in ordered)
        if ((ocr[p.id]?.fullText ?? '').trim().isNotEmpty)
          ocr[p.id]!.fullText.trim(),
    ];
    if (parts.isNotEmpty) return '${parts.join('\n\n')}\n';
    return doc.ocrTextCache;
  }

  /// One JPG per page; zipped when there are several.
  Future<void> _exportImages(
    ScanDocument doc,
    VaultStorage vault,
    File outFile,
    String baseName,
  ) async {
    final images = <Uint8List>[];
    final rel = doc.importedPdfRelPath;
    if (doc.sourceType == DocumentSourceType.importedPdf &&
        rel != null &&
        rel.isNotEmpty) {
      final pdf = await vault.resolveFile(rel);
      final rendered = await ref
          .read(pdfPageRasterizerProvider)
          .render(pdf.path, dpi: 150, jpegQuality: 88);
      images.addAll(rendered.map((r) => r.jpeg));
    } else {
      final ordered = [..._pages]
        ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
      for (final page in ordered) {
        final pageRel = page.processedRelPath.isNotEmpty
            ? page.processedRelPath
            : page.originalRelPath;
        if (pageRel.isEmpty) continue;
        final f = await vault.resolveFile(pageRel);
        if (f.existsSync()) images.add(await f.readAsBytes());
      }
    }
    if (images.isEmpty) {
      throw StateError('This document has no page images to export.');
    }
    await outFile.parent.create(recursive: true);
    if (outFile.path.endsWith('.jpg')) {
      await outFile.writeAsBytes(images.first, flush: true);
      return;
    }
    final archive = Archive();
    for (var i = 0; i < images.length; i++) {
      archive.addFile(
        ArchiveFile.bytes('${baseName}_page_${i + 1}.jpg', images[i]),
      );
    }
    await outFile.writeAsBytes(ZipEncoder().encode(archive), flush: true);
  }

  Future<void> _runExport({required bool shareAfter}) async {
    final doc = _document;
    if (doc == null || _exporting) return;

    setState(() {
      _exporting = true;
      _errorMessage = null;
      _savedFile = null;
      _publicSavedPath = null;
    });

    try {
      final vault = ref.read(vaultStorageProvider);
      final repo = ref.read(libraryRepositoryProvider);
      final vaultRoot = await vault.getVaultRoot();
      final ocrResults = await _loadOcrResults(vault, _pages);

      final chosenName = _fileNameController.text.trim();
      final safeTitle = _sanitizeFileName(
        chosenName.isEmpty ? doc.title : chosenName,
      );
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final multiImage = _format == ExportFormat.images && doc.pageCount != 1;
      final ext = switch (_format) {
        ExportFormat.pdf => 'pdf',
        ExportFormat.docx => 'docx',
        ExportFormat.images => multiImage ? 'zip' : 'jpg',
        ExportFormat.text => 'txt',
      };
      final fileName = '${safeTitle}_$stamp.$ext';
      final mimeType = switch (ext) {
        'pdf' => 'application/pdf',
        'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'zip' => 'application/zip',
        'jpg' => 'image/jpeg',
        _ => 'text/plain',
      };
      final exportRel = vault.exportRelPath(fileName);
      final outFile = await vault.resolveFile(exportRel);

      if (_format == ExportFormat.images) {
        await _exportImages(doc, vault, outFile, safeTitle);
      } else if (_format == ExportFormat.text) {
        final text = _plainText(doc, ocrResults);
        if (text.trim().isEmpty) {
          throw StateError(
            'No text found yet. Run "Extract text" on this document first.',
          );
        }
        await outFile.parent.create(recursive: true);
        await outFile.writeAsString(text, flush: true);
      } else if (_format == ExportFormat.pdf) {
        final pdfService = ref.read(pdfExportServiceProvider);
        final fonts =
            await (widget.fontLoader ?? PdfExportFontBundle.loadFromAssets)();
        final wmText = _watermarkController.text.trim().isEmpty
            ? 'CONFIDENTIAL'
            : _watermarkController.text.trim();
        final watermark = _includeWatermark
            ? (widget.initialWatermark?.copyWith(enabled: true, text: wmText) ??
                  WatermarkConfig(
                    enabled: true,
                    text: wmText,
                    opacity: 0.22,
                    angleDegrees: -35,
                    fontSize: 32,
                    tiled: false,
                  ))
            : null;

        if (doc.sourceType == DocumentSourceType.importedPdf &&
            doc.importedPdfRelPath != null &&
            doc.importedPdfRelPath!.isNotEmpty) {
          final srcFile = await vault.resolveFile(doc.importedPdfRelPath!);
          if (srcFile.existsSync()) {
            var workingBytes = await srcFile.readAsBytes();
            if (_searchableOcr && ocrResults.isNotEmpty) {
              final ocrByIndex = <int, OcrPageResult>{};
              for (final page in _pages) {
                final ocr = ocrResults[page.id];
                if (ocr != null) {
                  ocrByIndex[page.pageIndex] = ocr;
                }
              }
              workingBytes = await pdfService.injectOcrLayerToPdfBytes(
                sourcePdfBytes: workingBytes,
                ocrByPageIndex: ocrByIndex,
                fonts: fonts,
                useIsolate: widget.useIsolate,
              );
            }

            final annotationsByPage = <int, List<PageAnnotation>>{};
            for (final page in _pages) {
              final anns = PageAnnotation.listFromJsonString(
                page.annotationsJson,
              );
              if (anns.isNotEmpty) {
                annotationsByPage[page.pageIndex] = anns;
              }
            }
            final hasAnnotations = annotationsByPage.isNotEmpty;

            if (watermark != null || hasAnnotations) {
              final sigPngs = await _loadSignaturePngs(vault, repo, _pages);
              if (!widget.useIsolate) {
                final updatedBytes = await pdfService
                    .applyAnnotationsAndWatermarkToPdfBytes(
                      sourcePdfBytes: workingBytes,
                      annotations: annotationsByPage,
                      fonts: fonts,
                      watermark: watermark,
                      signaturePngs: sigPngs,
                      useIsolate: false,
                    );
                await vault.writeBytesAtomic(exportRel, updatedBytes);
              } else {
                final stageRel = vault.tempRelPath('export_stage_$stamp.pdf');
                final stageFile = await vault.writeBytesAtomic(
                  stageRel,
                  workingBytes,
                );
                try {
                  final manip = ref.read(pdfManipulationServiceProvider);
                  await manip.applyAnnotationsAndWatermark(
                    stageFile.path,
                    annotationsByPage,
                    watermark,
                    sigPngs,
                    outFile.path,
                    latinFontBytes: fonts.interRegularBytes,
                    urduFontBytes: fonts.notoNaskhArabicBytes,
                    useIsolate: widget.useIsolate,
                  );
                } finally {
                  if (stageFile.existsSync()) {
                    await stageFile.delete();
                  }
                }
              }
            } else {
              await vault.writeBytesAtomic(exportRel, workingBytes);
            }
          } else {
            final sigPngs = await _loadSignaturePngs(vault, repo, _pages);
            await pdfService.exportToFile(
              document: doc,
              pages: _pages,
              fonts: fonts,
              outputPath: outFile.path,
              ocrResults: ocrResults,
              signaturePngs: sigPngs,
              vaultRootPath: vaultRoot.path,
              options: PdfExportOptions(
                searchableOcr: _searchableOcr,
                watermark: watermark,
              ),
              useIsolate: widget.useIsolate,
            );
          }
        } else {
          final sigPngs = await _loadSignaturePngs(vault, repo, _pages);
          await pdfService.exportToFile(
            document: doc,
            pages: _pages,
            fonts: fonts,
            outputPath: outFile.path,
            ocrResults: ocrResults,
            signaturePngs: sigPngs,
            vaultRootPath: vaultRoot.path,
            options: PdfExportOptions(
              searchableOcr: _searchableOcr,
              watermark: watermark,
            ),
            useIsolate: widget.useIsolate,
          );
        }
      } else {
        final docxService = ref.read(docxExportServiceProvider);
        await docxService.exportToFile(
          document: doc,
          pages: _pages,
          outputPath: outFile.path,
          ocrResults: ocrResults,
          vaultRootPath: vaultRoot.path,
          includeImages: _includeDocxImages,
          includeOcrText: true,
          useIsolate: widget.useIsolate,
        );
      }

      String? publicSavedPath;
      if (shareAfter) {
        final handler = widget.shareHandler ?? _defaultShareHandler;
        await handler(outFile, doc.title);
      } else {
        final saveHandler =
            widget.publicSaveHandler ?? _defaultPublicSaveHandler;
        publicSavedPath = await saveHandler(outFile, fileName, mimeType);
      }

      if (!mounted) return;
      setState(() {
        _exporting = false;
        _savedFile = outFile;
        _publicSavedPath = publicSavedPath;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _errorMessage = 'Export failed: $e';
      });
    }
  }

  static const MethodChannel _exportChannel = MethodChannel(
    'com.scanit.app/exports',
  );

  static Future<String?> _defaultPublicSaveHandler(
    File file,
    String fileName,
    String mimeType,
  ) async {
    try {
      final res = await _exportChannel.invokeMapMethod<String, dynamic>(
        'saveToDownloads',
        <String, dynamic>{
          'sourcePath': file.path,
          'fileName': fileName,
          'mimeType': mimeType,
        },
      );
      final displayPath = res?['displayPath'] as String?;
      if (displayPath != null && displayPath.trim().isNotEmpty) {
        return displayPath.trim();
      }
    } on MissingPluginException {
      // Fallback to SAF / desktop save dialog below.
    } on PlatformException catch (e) {
      if (e.code != 'UNSUPPORTED_API') {
        rethrow;
      }
    }

    try {
      final bytes = await file.readAsBytes();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save $fileName',
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
      );
      if (savedUri == null) return null;
      if (savedUri.scheme == 'file') {
        return savedUri.toFilePath();
      }
      final seg = savedUri.pathSegments.isNotEmpty
          ? savedUri.pathSegments.last
          : fileName;
      return seg.isNotEmpty ? seg : fileName;
    } on MissingPluginException {
      return null;
    } on UnimplementedError {
      return null;
    } on UnsupportedError {
      return null;
    }
  }

  static Future<void> _defaultShareHandler(File file, String title) async {
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], subject: title),
    );
  }

  static String _sanitizeFileName(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return cleaned.isEmpty ? 'scanit_document' : cleaned;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final doc = _document;

    return Padding(
      padding: EdgeInsets.only(
        left: ScanItTokens.spaceLg,
        right: ScanItTokens.spaceLg,
        bottom: MediaQuery.viewInsetsOf(context).bottom + ScanItTokens.spaceLg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.ios_share_outlined, color: tokens.brandPrimary),
                const SizedBox(width: ScanItTokens.spaceSm),
                Expanded(
                  child: Text(
                    doc == null ? 'Export Document' : 'Export "${doc.title}"',
                    style: theme.textTheme.titleLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: ScanItTokens.spaceMd),
            if (_loadingDoc)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: ScanItTokens.spaceXxl),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              SegmentedButton<ExportFormat>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment<ExportFormat>(
                    value: ExportFormat.pdf,
                    label: Text(
                      l10n.actionExportPdf,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment<ExportFormat>(
                    value: ExportFormat.docx,
                    label: Text(
                      l10n.actionExportDocx,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const ButtonSegment<ExportFormat>(
                    value: ExportFormat.images,
                    label: Text('JPG', maxLines: 1),
                  ),
                  const ButtonSegment<ExportFormat>(
                    value: ExportFormat.text,
                    label: Text('Text', maxLines: 1),
                  ),
                ],
                selected: {_format},
                onSelectionChanged: _exporting
                    ? null
                    : (selection) {
                        setState(() {
                          _format = selection.first;
                          _savedFile = null;
                          _publicSavedPath = null;
                        });
                      },
              ),
              const SizedBox(height: ScanItTokens.spaceMd),
              TextField(
                key: const ValueKey('export-file-name'),
                controller: _fileNameController,
                enabled: !_exporting,
                decoration: const InputDecoration(labelText: 'File name'),
              ),
              const SizedBox(height: ScanItTokens.spaceSm),
              if (_format == ExportFormat.images)
                Text(
                  'Each page is saved as a JPG; several pages are bundled in '
                  'a .zip file.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                )
              else if (_format == ExportFormat.text)
                Text(
                  'Plain text from the recognised (OCR) or embedded text.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                )
              else if (_format == ExportFormat.pdf) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Searchable OCR PDF'),
                  subtitle: const Text(
                    'Embeds invisible English & Urdu Unicode text layer',
                  ),
                  value: _searchableOcr,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _searchableOcr = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Add Watermark'),
                  subtitle: const Text('Stamps angled watermark across pages'),
                  value: _includeWatermark,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _includeWatermark = v),
                ),
                if (_includeWatermark) ...[
                  const SizedBox(height: ScanItTokens.spaceXs),
                  TextField(
                    controller: _watermarkController,
                    enabled: !_exporting,
                    decoration: const InputDecoration(
                      labelText: 'Watermark text',
                      hintText: 'CONFIDENTIAL',
                    ),
                  ),
                ],
              ] else ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include Scan Images'),
                  subtitle: const Text(
                    'Embeds page scans above editable OCR paragraphs',
                  ),
                  value: _includeDocxImages,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _includeDocxImages = v),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: ScanItTokens.spaceSm),
                Container(
                  padding: const EdgeInsets.all(ScanItTokens.spaceMd),
                  decoration: BoxDecoration(
                    color: tokens.statusDangerContainer,
                    borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.statusDanger,
                    ),
                  ),
                ),
              ],
              if (_savedFile != null) ...[
                const SizedBox(height: ScanItTokens.spaceSm),
                Container(
                  padding: const EdgeInsets.all(ScanItTokens.spaceMd),
                  decoration: BoxDecoration(
                    color: tokens.statusSuccessContainer,
                    borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        color: tokens.statusSuccess,
                      ),
                      const SizedBox(width: ScanItTokens.spaceSm),
                      Expanded(
                        child: Text(
                          _publicSavedPath != null &&
                                  _publicSavedPath!.isNotEmpty
                              ? 'Saved to $_publicSavedPath'
                              : 'Saved to vault: ${_savedFile!.uri.pathSegments.last}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.statusSuccess,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: ScanItTokens.spaceLg),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _exporting || doc == null
                          ? null
                          : () => _runExport(shareAfter: false),
                      icon: _exporting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_alt_outlined),
                      label: Text(l10n.actionSave),
                    ),
                  ),
                  const SizedBox(width: ScanItTokens.spaceMd),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _exporting || doc == null
                          ? null
                          : () => _runExport(shareAfter: true),
                      icon: const Icon(Icons.share_outlined),
                      label: Text(l10n.actionShare),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
