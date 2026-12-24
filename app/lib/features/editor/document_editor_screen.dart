import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as im;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../../core/utils/lru_memory_cache.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../l10n/app_localizations.dart';
import '../enhancement/image_pipeline.dart';
import '../library/library_controller.dart';
import '../reader/pdf_page_renderer.dart';
import 'annotation_overlay.dart';
import 'pdf_manipulation_service.dart';
import 'signature_pad_screen.dart';

enum _EditorTab { pages, annotate }

@immutable
class _EditorSnapshot {
  const _EditorSnapshot({
    required this.scanPages,
    required this.pdfTransforms,
    required this.annotationsByPage,
    required this.watermark,
  });

  final List<ScanPage> scanPages;
  final List<PageTransform> pdfTransforms;
  final Map<int, List<PageAnnotation>> annotationsByPage;
  final WatermarkConfig watermark;
}

/// Screen 6: Multi-page Document Editor supporting both scanned/imported image
/// documents and `importedPdf` documents with reorder, rotate, delete,
/// PDF merge/split, annotations, signatures, and watermarks.
class DocumentEditorScreen extends ConsumerStatefulWidget {
  const DocumentEditorScreen({
    super.key,
    required this.documentId,
    this.onExportRequested,
    this.onAddPageRequested,
    this.useIsolate = true,
  });

  final String documentId;
  final Future<void> Function(
    ScanDocument document,
    WatermarkConfig? watermark,
  )?
  onExportRequested;
  final Future<void> Function()? onAddPageRequested;
  final bool useIsolate;

  @override
  ConsumerState<DocumentEditorScreen> createState() =>
      _DocumentEditorScreenState();
}

class _DocumentEditorScreenState extends ConsumerState<DocumentEditorScreen> {
  static const int _maxHistory = 25;

  static const List<int> _annotationColors = [
    0xFFFFD500, // Yellow
    0xFFF26B1D, // Orange
    0xFF3DBE7A, // Green
    0xFF2350E6, // Cobalt
    0xFF0E1526, // Ink black
    0xFFD33A2C, // Red
  ];

  final LruMemoryCache<String, Uint8List> _imageCache = LruMemoryCache(
    maxBytes: 24 * 1024 * 1024,
    maxEntries: 24,
  );
  final Map<String, Uint8List> _signaturePngs = {};
  final Map<String, int> _bakedScanRotations = {};
  final TextEditingController _titleController = TextEditingController();
  final List<_EditorSnapshot> _undoStack = [];
  final List<_EditorSnapshot> _redoStack = [];

  ScanDocument? _document;
  List<ScanPage> _scanPages = const [];
  List<PageTransform> _pdfTransforms = const [];
  Map<int, List<PageAnnotation>> _annotationsByPage = {};
  WatermarkConfig _watermark = const WatermarkConfig();

  bool _isLoading = true;
  bool _isSaving = false;
  bool _hasUnsavedChanges = false;
  bool _isEditingTitle = false;
  String? _loadError;

  _EditorTab _activeTab = _EditorTab.pages;
  int _activePageIndex = 0;
  final Set<int> _selectedGridIndices = {};

  EditorAnnotationTool _activeTool = EditorAnnotationTool.select;
  int _activeColorHex = 0xFF2350E6;
  double _strokeWidth = 3.0;
  final double _fontSize = 16.0;
  String? _selectedAnnotationId;
  SignatureAsset? _pendingSignatureAsset;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDocument());
  }

  @override
  void dispose() {
    _titleController.dispose();
    _imageCache.clear();
    super.dispose();
  }

  bool get _isImportedPdf =>
      _document?.sourceType == DocumentSourceType.importedPdf;

  int get _pageCount =>
      _isImportedPdf ? _pdfTransforms.length : _scanPages.length;

  int _pendingPreviewTurns(int displayIndex) {
    if (displayIndex < 0 || displayIndex >= _pageCount) return 0;
    if (_isImportedPdf) {
      return ((_pdfTransforms[displayIndex].quarterTurns % 4) + 4) % 4;
    }
    final page = _scanPages[displayIndex];
    final baked = _bakedScanRotations[page.id] ?? 0;
    return ((page.enhancement.rotationQuarterTurns - baked) % 4 + 4) % 4;
  }

  Future<void> _loadDocument() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final repo = ref.read(libraryRepositoryProvider);
      final vault = ref.read(vaultStorageProvider);
      final doc = await repo.getDocument(widget.documentId);
      if (doc == null) {
        if (!mounted) return;
        setState(() {
          _isLoading = false;
          _loadError = 'Document not found';
        });
        return;
      }

      final pages = await repo.getPagesForDocument(doc.id);
      final signatures = await repo.listSignatures();
      final sigBytes = <String, Uint8List>{};
      for (final sig in signatures) {
        final file = await vault.resolveFile(sig.imageRelPath);
        if (file.existsSync()) {
          sigBytes[sig.id] = await file.readAsBytes();
        }
      }

      List<PageTransform> pdfTransforms = const [];
      final annotations = <int, List<PageAnnotation>>{};

      if (doc.sourceType == DocumentSourceType.importedPdf &&
          doc.importedPdfRelPath != null) {
        final pdfFile = await vault.resolveFile(doc.importedPdfRelPath!);
        final renderer = ref.read(pdfPageRendererProvider);
        await renderer.open(pdfFile.path);
        final count = renderer.pageCount > 0
            ? renderer.pageCount
            : doc.pageCount;
        pdfTransforms = [
          for (var i = 0; i < count; i++) PageTransform(pageIndex: i),
        ];
        for (final p in pages) {
          if (p.annotationsJson.isNotEmpty && p.annotationsJson != '[]') {
            annotations[p.pageIndex] = PageAnnotation.listFromJsonString(
              p.annotationsJson,
            );
          }
        }
      } else {
        for (var i = 0; i < pages.length; i++) {
          final parsed = PageAnnotation.listFromJsonString(
            pages[i].annotationsJson,
          );
          if (parsed.isNotEmpty) {
            annotations[i] = parsed;
          }
        }
      }

      if (!mounted) return;
      _titleController.text = doc.title;
      setState(() {
        _document = doc;
        _scanPages = pages;
        _pdfTransforms = pdfTransforms;
        _annotationsByPage = annotations;
        _signaturePngs
          ..clear()
          ..addAll(sigBytes);
        _bakedScanRotations
          ..clear()
          ..addEntries(
            pages.map(
              (p) => MapEntry(p.id, p.enhancement.rotationQuarterTurns % 4),
            ),
          );
        _undoStack.clear();
        _redoStack.clear();
        _activePageIndex = 0;
        _hasUnsavedChanges = false;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = '$e';
      });
    }
  }

  void _pushUndoSnapshot() {
    _undoStack.add(
      _EditorSnapshot(
        scanPages: List<ScanPage>.from(_scanPages),
        pdfTransforms: List<PageTransform>.from(_pdfTransforms),
        annotationsByPage: {
          for (final e in _annotationsByPage.entries)
            e.key: List<PageAnnotation>.from(e.value),
        },
        watermark: _watermark,
      ),
    );
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _hasUnsavedChanges = true;
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    final current = _EditorSnapshot(
      scanPages: List<ScanPage>.from(_scanPages),
      pdfTransforms: List<PageTransform>.from(_pdfTransforms),
      annotationsByPage: {
        for (final e in _annotationsByPage.entries)
          e.key: List<PageAnnotation>.from(e.value),
      },
      watermark: _watermark,
    );
    final prev = _undoStack.removeLast();
    _redoStack.add(current);
    setState(() {
      _scanPages = prev.scanPages;
      _pdfTransforms = prev.pdfTransforms;
      _annotationsByPage = prev.annotationsByPage;
      _watermark = prev.watermark;
      _selectedAnnotationId = null;
      _activePageIndex = _activePageIndex
          .clamp(0, math.max(0, _pageCount - 1))
          .toInt();
      _hasUnsavedChanges = true;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    final current = _EditorSnapshot(
      scanPages: List<ScanPage>.from(_scanPages),
      pdfTransforms: List<PageTransform>.from(_pdfTransforms),
      annotationsByPage: {
        for (final e in _annotationsByPage.entries)
          e.key: List<PageAnnotation>.from(e.value),
      },
      watermark: _watermark,
    );
    final next = _redoStack.removeLast();
    _undoStack.add(current);
    setState(() {
      _scanPages = next.scanPages;
      _pdfTransforms = next.pdfTransforms;
      _annotationsByPage = next.annotationsByPage;
      _watermark = next.watermark;
      _selectedAnnotationId = null;
      _activePageIndex = _activePageIndex
          .clamp(0, math.max(0, _pageCount - 1))
          .toInt();
      _hasUnsavedChanges = true;
    });
  }

  void _reorderPage(int oldIndex, int newIndex) {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= _pageCount ||
        newIndex < 0 ||
        newIndex >= _pageCount) {
      return;
    }

    _pushUndoSnapshot();
    setState(() {
      if (_isImportedPdf) {
        final list = List<PageTransform>.from(_pdfTransforms);
        final item = list.removeAt(oldIndex);
        list.insert(newIndex, item);
        _pdfTransforms = list;
      } else {
        final list = List<ScanPage>.from(_scanPages);
        final item = list.removeAt(oldIndex);
        list.insert(newIndex, item);
        _scanPages = [
          for (var i = 0; i < list.length; i++) list[i].copyWith(pageIndex: i),
        ];
      }
      _remapAnnotationsOnReorder(oldIndex, newIndex);
      _selectedGridIndices.clear();
    });
  }

  void _remapAnnotationsOnReorder(int oldIndex, int newIndex) {
    final reordered = <int, List<PageAnnotation>>{};
    final count = _pageCount;
    final mapping = [for (var i = 0; i < count; i++) i];
    final moved = mapping.removeAt(oldIndex);
    mapping.insert(newIndex, moved);
    for (var newPos = 0; newPos < mapping.length; newPos++) {
      final oldPos = mapping[newPos];
      final anns = _annotationsByPage[oldPos];
      if (anns != null && anns.isNotEmpty) {
        reordered[newPos] = anns;
      }
    }
    _annotationsByPage = reordered;
  }

  void _rotatePage(int index) {
    if (index < 0 || index >= _pageCount) return;
    _pushUndoSnapshot();
    setState(() {
      if (_isImportedPdf) {
        final list = List<PageTransform>.from(_pdfTransforms);
        final curr = list[index];
        list[index] = curr.copyWith(quarterTurns: (curr.quarterTurns + 1) % 4);
        _pdfTransforms = list;
      } else {
        final list = List<ScanPage>.from(_scanPages);
        final curr = list[index];
        list[index] = curr.copyWith(
          enhancement: curr.enhancement.copyWith(
            rotationQuarterTurns:
                (curr.enhancement.rotationQuarterTurns + 1) % 4,
          ),
        );
        _scanPages = list;
      }
    });
  }

  void _rotateSelectedPages() {
    if (_selectedGridIndices.isEmpty) return;
    _pushUndoSnapshot();
    setState(() {
      if (_isImportedPdf) {
        final list = List<PageTransform>.from(_pdfTransforms);
        for (final idx in _selectedGridIndices) {
          if (idx >= 0 && idx < list.length) {
            list[idx] = list[idx].copyWith(
              quarterTurns: (list[idx].quarterTurns + 1) % 4,
            );
          }
        }
        _pdfTransforms = list;
      } else {
        final list = List<ScanPage>.from(_scanPages);
        for (final idx in _selectedGridIndices) {
          if (idx >= 0 && idx < list.length) {
            final p = list[idx];
            list[idx] = p.copyWith(
              enhancement: p.enhancement.copyWith(
                rotationQuarterTurns:
                    (p.enhancement.rotationQuarterTurns + 1) % 4,
              ),
            );
          }
        }
        _scanPages = list;
      }
    });
  }

  void _deletePage(int index) {
    if (_pageCount <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Document must contain at least 1 page')),
      );
      return;
    }
    _deletePages({index});
  }

  void _deletePages(Set<int> indices) {
    final valid = indices.where((i) => i >= 0 && i < _pageCount).toSet();
    if (valid.isEmpty) return;
    if (_pageCount - valid.length < 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('At least 1 page must remain')),
      );
      return;
    }
    _pushUndoSnapshot();
    setState(() {
      final keptOldIndices = [
        for (var i = 0; i < _pageCount; i++)
          if (!valid.contains(i)) i,
      ];
      if (_isImportedPdf) {
        _pdfTransforms = [for (final i in keptOldIndices) _pdfTransforms[i]];
      } else {
        _scanPages = [
          for (var newIdx = 0; newIdx < keptOldIndices.length; newIdx++)
            _scanPages[keptOldIndices[newIdx]].copyWith(pageIndex: newIdx),
        ];
      }
      final remappedAnns = <int, List<PageAnnotation>>{};
      for (var newIdx = 0; newIdx < keptOldIndices.length; newIdx++) {
        final oldIdx = keptOldIndices[newIdx];
        final anns = _annotationsByPage[oldIdx];
        if (anns != null && anns.isNotEmpty) {
          remappedAnns[newIdx] = anns;
        }
      }
      _annotationsByPage = remappedAnns;
      _selectedGridIndices.clear();
      _activePageIndex = _activePageIndex
          .clamp(0, math.max(0, _pageCount - 1))
          .toInt();
    });
  }

  Future<void> _saveTitle(String rawTitle) async {
    FocusScope.of(context).unfocus();
    final doc = _document;
    if (doc == null) return;
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty || trimmed == doc.title) {
      setState(() {
        _isEditingTitle = false;
        _titleController.text = doc.title;
      });
      return;
    }
    final repo = ref.read(libraryRepositoryProvider);
    final updatedDoc = doc.copyWith(title: trimmed, updatedAt: DateTime.now());
    await repo.updateDocument(updatedDoc);
    if (!mounted) return;
    setState(() {
      _document = updatedDoc;
      _titleController.text = trimmed;
      _isEditingTitle = false;
    });
    await ref.read(libraryControllerProvider.notifier).refresh();
  }

  String _effectiveTitle(ScanDocument doc) {
    final edited = _titleController.text.trim();
    return edited.isNotEmpty ? edited : doc.title;
  }

  Future<void> _saveChanges({bool showFeedback = true}) async {
    FocusScope.of(context).unfocus();
    final doc = _document;
    if (doc == null || _isSaving) return;
    setState(() {
      _isSaving = true;
      _isEditingTitle = false;
    });

    try {
      final repo = ref.read(libraryRepositoryProvider);
      final vault = ref.read(vaultStorageProvider);
      final pendingTitle = _titleController.text.trim();
      final resolvedTitle = pendingTitle.isNotEmpty ? pendingTitle : doc.title;
      final titleChanged = resolvedTitle != doc.title;

      if (_isImportedPdf && doc.importedPdfRelPath != null) {
        final pdfFile = await vault.resolveFile(doc.importedPdfRelPath!);
        final manip = ref.read(pdfManipulationServiceProvider);
        final tempOut = await vault.resolveFile(
          vault.tempRelPath('edit_${doc.id}.pdf'),
        );
        final needsStructural =
            _pdfTransforms.length != doc.pageCount ||
            _pdfTransforms.asMap().entries.any(
              (e) => e.key != e.value.pageIndex || e.value.quarterTurns != 0,
            );

        String workingPdfPath = pdfFile.path;
        if (needsStructural) {
          await manip.reorderAndRotatePages(
            pdfFile.path,
            _pdfTransforms,
            tempOut.path,
            useIsolate: widget.useIsolate,
          );
          workingPdfPath = tempOut.path;
        }

        final hasAnns = _annotationsByPage.values.any((l) => l.isNotEmpty);
        final hasWm = _watermark.enabled && _watermark.text.trim().isNotEmpty;

        if (hasAnns || hasWm) {
          EditorFontBundle? fonts;
          try {
            fonts = await EditorFontBundle.loadFromAssets();
          } catch (_) {
            fonts = null;
          }
          final stampedOut = await vault.resolveFile(
            vault.tempRelPath('stamped_${doc.id}.pdf'),
          );
          await manip.applyAnnotationsAndWatermark(
            workingPdfPath,
            _annotationsByPage,
            hasWm ? _watermark : null,
            _signaturePngs,
            stampedOut.path,
            latinFontBytes: fonts?.latinFontBytes,
            urduFontBytes: fonts?.urduFontBytes,
            useIsolate: widget.useIsolate,
          );
          workingPdfPath = stampedOut.path;
        }

        if (workingPdfPath != pdfFile.path) {
          final bytes = await File(workingPdfPath).readAsBytes();
          await vault.writeBytesAtomic(doc.importedPdfRelPath!, bytes);
          final renderer = ref.read(pdfPageRendererProvider);
          await renderer.open(pdfFile.path);
          _imageCache.clear();
          _pdfTransforms = [
            for (var i = 0; i < _pdfTransforms.length; i++)
              PageTransform(pageIndex: i),
          ];
          if (hasAnns || hasWm) {
            _annotationsByPage = {};
          }
          final updatedDoc = doc.copyWith(
            title: resolvedTitle,
            pageCount: _pdfTransforms.length,
            byteSize: bytes.length,
            updatedAt: DateTime.now(),
          );
          await repo.updateDocument(updatedDoc);
          _document = updatedDoc;
        } else if (titleChanged) {
          final updatedDoc = doc.copyWith(
            title: resolvedTitle,
            updatedAt: DateTime.now(),
          );
          await repo.updateDocument(updatedDoc);
          _document = updatedDoc;
        }
      } else {
        // Persist scanned/importedImage page deletions, order, baked rotations, & annotations
        final existing = await repo.getPagesForDocument(doc.id);
        final keptIds = _scanPages.map((p) => p.id).toSet();
        for (final oldPage in existing) {
          if (!keptIds.contains(oldPage.id)) {
            await repo.deletePage(doc.id, oldPage.id);
          }
        }
        await repo.reorderPages(doc.id, [for (final p in _scanPages) p.id]);
        for (var i = 0; i < _scanPages.length; i++) {
          var page = _scanPages[i];
          final bakedTurns = _bakedScanRotations[page.id] ?? 0;
          final targetTurns = page.enhancement.rotationQuarterTurns % 4;
          if (targetTurns != bakedTurns && page.originalRelPath.isNotEmpty) {
            final origFile = await vault.resolveFile(page.originalRelPath);
            if (origFile.existsSync()) {
              final procFile = await vault.resolveFile(
                page.processedRelPath.isNotEmpty
                    ? page.processedRelPath
                    : vault.processedPageRelPath(doc.id, page.id),
              );
              final thumbFile = await vault.resolveFile(
                page.thumbnailRelPath.isNotEmpty
                    ? page.thumbnailRelPath
                    : vault.pageThumbnailRelPath(doc.id, page.id),
              );
              final processed = widget.useIsolate
                  ? await processPageInIsolate(
                      ProcessPageRequest(
                        sourcePath: origFile.path,
                        outputPath: procFile.path,
                        thumbPath: thumbFile.path,
                        params: page.enhancement,
                      ),
                    )
                  : await _bakeRotationInline(
                      sourcePath: origFile.path,
                      outputPath: procFile.path,
                      thumbPath: thumbFile.path,
                      quarterTurns: targetTurns,
                    );
              _imageCache.remove(page.processedRelPath);
              _imageCache.remove(page.thumbnailRelPath);
              _bakedScanRotations[page.id] = targetTurns;
              page = page.copyWith(
                width: processed.width,
                height: processed.height,
              );
            }
          }
          final anns = _annotationsByPage[i] ?? const <PageAnnotation>[];
          final updated = page.copyWith(
            pageIndex: i,
            annotationsJson: PageAnnotation.listToJsonString(anns),
          );
          await repo.updatePage(updated);
          _scanPages[i] = updated;
        }
        var refreshed = await repo.getDocument(doc.id) ?? _document;
        if (titleChanged && refreshed != null) {
          refreshed = refreshed.copyWith(
            title: resolvedTitle,
            updatedAt: DateTime.now(),
          );
          await repo.updateDocument(refreshed);
        }
        _document = refreshed;
      }

      if (!mounted) return;
      _titleController.text = _document?.title ?? resolvedTitle;
      setState(() {
        _hasUnsavedChanges = false;
        _isSaving = false;
      });
      await ref.read(libraryControllerProvider.notifier).refresh();
      if (!mounted) return;
      if (showFeedback) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Changes saved offline')));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
  }

  Future<void> _addPageFromGallery() async {
    final doc = _document;
    if (doc == null || _isImportedPdf) return;
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;

      final vault = ref.read(vaultStorageProvider);
      final repo = ref.read(libraryRepositoryProvider);
      final pageId = const Uuid().v4();
      final origRel = vault.originalPageRelPath(doc.id, pageId);
      final procRel = vault.processedPageRelPath(doc.id, pageId);
      final thumbRel = vault.pageThumbnailRelPath(doc.id, pageId);
      final bytes = await File(picked.path).readAsBytes();
      await vault.writeBytesAtomic(origRel, bytes);
      await vault.writeBytesAtomic(procRel, bytes);
      await vault.writeBytesAtomic(thumbRel, bytes);

      final decoded = await decodeImageFromList(bytes);
      final newPage = ScanPage(
        id: pageId,
        documentId: doc.id,
        pageIndex: _scanPages.length,
        originalRelPath: origRel,
        processedRelPath: procRel,
        thumbnailRelPath: thumbRel,
        width: decoded.width,
        height: decoded.height,
      );
      decoded.dispose();

      _pushUndoSnapshot();
      final nextPages = [..._scanPages, newPage];
      await repo.insertDocumentWithPages(
        doc.copyWith(pageCount: nextPages.length, updatedAt: DateTime.now()),
        nextPages,
      );
      if (!mounted) return;
      _bakedScanRotations[newPage.id] =
          newPage.enhancement.rotationQuarterTurns % 4;
      setState(() {
        _scanPages = nextPages;
        _hasUnsavedChanges = false;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not add page: $e')));
    }
  }

  Future<void> _openSignaturePad({NormPoint? targetPos}) async {
    final result = await Navigator.of(context).push<SignatureAsset>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const SignaturePadScreen(),
      ),
    );
    if (result == null || !mounted) return;

    final vault = ref.read(vaultStorageProvider);
    final file = await vault.resolveFile(result.imageRelPath);
    if (file.existsSync()) {
      _signaturePngs[result.id] = await file.readAsBytes();
    }

    setState(() {
      _pendingSignatureAsset = result;
      _activeTool = EditorAnnotationTool.signature;
    });

    if (targetPos != null) {
      _placeSignature(result, targetPos);
    } else {
      _placeSignature(result, const NormPoint(0.55, 0.72));
    }
  }

  void _placeSignature(SignatureAsset asset, NormPoint center) {
    const w = 0.28;
    const h = 0.11;
    final left = (center.x - w / 2).clamp(0.02, 1.0 - w - 0.02);
    final top = (center.y - h / 2).clamp(0.02, 1.0 - h - 0.02);
    final sig = SignatureAnnotation(
      id: const Uuid().v4(),
      signatureAssetId: asset.id,
      rect: NormRect(left: left, top: top, right: left + w, bottom: top + h),
    );
    _updatePageAnnotations(_activePageIndex, [
      ...(_annotationsByPage[_activePageIndex] ?? const []),
      sig,
    ]);
    setState(() {
      _selectedAnnotationId = sig.id;
      _activeTool = EditorAnnotationTool.select;
    });
  }

  void _updatePageAnnotations(int pageIndex, List<PageAnnotation> next) {
    _pushUndoSnapshot();
    setState(() {
      _annotationsByPage = {..._annotationsByPage, pageIndex: next};
    });
  }

  Future<void> _openWatermarkSheet() async {
    final updated = await showModalBottomSheet<WatermarkConfig>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _WatermarkConfigSheet(initial: _watermark),
    );

    if (updated == null || !mounted) return;
    _pushUndoSnapshot();
    setState(() => _watermark = updated);
  }

  Future<void> _openMergeModal() async {
    final doc = _document;
    if (doc == null) return;
    final repo = ref.read(libraryRepositoryProvider);
    final vault = ref.read(vaultStorageProvider);
    final allDocs = await repo.listDocuments();
    final pdfCandidates = allDocs
        .where(
          (d) =>
              d.id != doc.id &&
              d.sourceType == DocumentSourceType.importedPdf &&
              d.importedPdfRelPath != null,
        )
        .toList();

    if (!mounted) return;
    final selectedDocs = <ScanDocument>[
      if (doc.sourceType == DocumentSourceType.importedPdf) doc,
    ];
    final externalPaths = <String>[];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: const EdgeInsets.all(ScanItTokens.spaceLg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Merge PDFs',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  const SizedBox(height: ScanItTokens.spaceSm),
                  if (pdfCandidates.isEmpty && externalPaths.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: ScanItTokens.spaceMd,
                      ),
                      child: Text(
                        'Select another PDF from Library or pick a local PDF file.',
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final candidate in pdfCandidates)
                            CheckboxListTile(
                              title: Text(candidate.title),
                              subtitle: Text('${candidate.pageCount} pages'),
                              value: selectedDocs.any(
                                (d) => d.id == candidate.id,
                              ),
                              onChanged: (checked) {
                                setSheetState(() {
                                  if (checked == true) {
                                    selectedDocs.add(candidate);
                                  } else {
                                    selectedDocs.removeWhere(
                                      (d) => d.id == candidate.id,
                                    );
                                  }
                                });
                              },
                            ),
                          for (final ext in externalPaths)
                            ListTile(
                              leading: const Icon(Icons.picture_as_pdf),
                              title: Text(p.basename(ext)),
                              trailing: IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () => setSheetState(
                                  () => externalPaths.remove(ext),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: ScanItTokens.spaceSm),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final files = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const ['pdf'],
                      );
                      if (files.isEmpty) return;
                      setSheetState(() {
                        for (final f in files) {
                          if (f.path != null &&
                              !externalPaths.contains(f.path)) {
                            externalPaths.add(f.path!);
                          }
                        }
                      });
                    },
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Pick Local PDF File'),
                  ),
                  const SizedBox(height: ScanItTokens.spaceMd),
                  SizedBox(
                    height: ScanItTokens.minTouchTarget,
                    child: FilledButton(
                      onPressed:
                          (selectedDocs.length + externalPaths.length) >= 2
                          ? () async {
                              Navigator.of(sheetCtx).pop();
                              final paths = <String>[];
                              for (final d in selectedDocs) {
                                final f = await vault.resolveFile(
                                  d.importedPdfRelPath!,
                                );
                                paths.add(f.path);
                              }
                              paths.addAll(externalPaths);
                              await _executeMerge(paths);
                            }
                          : null,
                      child: const Text('Merge into New PDF'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _executeMerge(List<String> pdfPaths) async {
    final doc = _document;
    if (doc == null || pdfPaths.length < 2) return;
    try {
      final repo = ref.read(libraryRepositoryProvider);
      final vault = ref.read(vaultStorageProvider);
      final manip = ref.read(pdfManipulationServiceProvider);
      final newId = const Uuid().v4();
      final outRel = vault.importedPdfRelPath(newId);
      final outFile = await vault.resolveFile(outRel);
      await manip.mergePdfs(
        pdfPaths,
        outFile.path,
        useIsolate: widget.useIsolate,
      );
      final bytes = await outFile.readAsBytes();
      final parsed = pdoc.PdfDocument.open(bytes);
      final now = DateTime.now();
      final mergedDoc = ScanDocument(
        id: newId,
        title: '${doc.title} (Merged)',
        folderId: doc.folderId,
        sourceType: DocumentSourceType.importedPdf,
        importedPdfRelPath: outRel,
        pageCount: parsed.pageCount,
        byteSize: bytes.length,
        createdAt: now,
        updatedAt: now,
      );
      await repo.insertDocumentWithPages(mergedDoc, const []);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Merged ${parsed.pageCount} pages into "${mergedDoc.title}"',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Merge failed: $e')));
    }
  }

  Future<void> _openSplitDialog() async {
    if (_pageCount < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Need at least 2 pages to split')),
      );
      return;
    }
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => _SplitDocumentDialog(pageCount: _pageCount),
    );
    if (raw == null || raw.isEmpty || !mounted) return;

    try {
      final parsedRanges = _parseSplitExpression(raw, _pageCount);
      await _executeSplit(parsedRanges);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Invalid range: $e')));
    }
  }

  List<List<int>> _parseSplitExpression(String expr, int maxPages) {
    final ranges = <List<int>>[];
    for (final part in expr.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final match = RegExp(r'^(\d+)(?:\s*-\s*(\d+))?$').firstMatch(trimmed);
      if (match == null) {
        throw FormatException('Invalid segment "$trimmed"');
      }
      final start = int.parse(match.group(1)!);
      final end = int.parse(match.group(2) ?? match.group(1)!);
      if (start < 1 || end < start || end > maxPages) {
        throw RangeError('Pages must be within 1–$maxPages');
      }
      ranges.add(start == end ? [start] : [start, end]);
    }
    if (ranges.isEmpty) {
      throw const FormatException('No page ranges provided');
    }
    return ranges;
  }

  Future<void> _executeSplit(List<List<int>> ranges) async {
    final doc = _document;
    if (doc == null) return;
    final repo = ref.read(libraryRepositoryProvider);
    final vault = ref.read(vaultStorageProvider);

    if (_isImportedPdf && doc.importedPdfRelPath != null) {
      final manip = ref.read(pdfManipulationServiceProvider);
      final sourceFile = await vault.resolveFile(doc.importedPdfRelPath!);
      final tempDir = await vault.resolveFile(
        vault.tempRelPath('split_${doc.id}'),
      );
      final partFiles = await manip.splitPdf(
        sourceFile.path,
        ranges,
        tempDir.path,
        useIsolate: widget.useIsolate,
      );
      for (var i = 0; i < partFiles.length; i++) {
        final newId = const Uuid().v4();
        final bytes = await partFiles[i].readAsBytes();
        final parsed = pdoc.PdfDocument.open(bytes);
        final rel = vault.importedPdfRelPath(newId);
        await vault.writeBytesAtomic(rel, bytes);
        final now = DateTime.now();
        await repo.insertDocumentWithPages(
          ScanDocument(
            id: newId,
            title: '${doc.title} (Part ${i + 1})',
            folderId: doc.folderId,
            sourceType: DocumentSourceType.importedPdf,
            importedPdfRelPath: rel,
            pageCount: parsed.pageCount,
            byteSize: bytes.length,
            createdAt: now,
            updatedAt: now,
          ),
          const [],
        );
      }
    } else {
      for (var i = 0; i < ranges.length; i++) {
        final r = ranges[i];
        final start = r.first - 1;
        final end = r.last - 1;
        final newId = const Uuid().v4();
        final newPages = <ScanPage>[];
        var totalBytes = 0;
        for (var idx = start; idx <= end; idx++) {
          final src = _scanPages[idx];
          final newPageId = const Uuid().v4();
          final origRel = vault.originalPageRelPath(newId, newPageId);
          final procRel = vault.processedPageRelPath(newId, newPageId);
          final thumbRel = vault.pageThumbnailRelPath(newId, newPageId);
          if (src.originalRelPath.isNotEmpty) {
            final f = await vault.resolveFile(src.originalRelPath);
            if (f.existsSync()) {
              await vault.copyFileAtomic(f.path, origRel);
            }
          }
          if (src.processedRelPath.isNotEmpty) {
            final f = await vault.resolveFile(src.processedRelPath);
            if (f.existsSync()) {
              final bytes = await f.readAsBytes();
              totalBytes += bytes.length;
              await vault.writeBytesAtomic(procRel, bytes);
            }
          }
          if (src.thumbnailRelPath.isNotEmpty) {
            final f = await vault.resolveFile(src.thumbnailRelPath);
            if (f.existsSync()) {
              await vault.copyFileAtomic(f.path, thumbRel);
            }
          }
          newPages.add(
            src.copyWith(
              id: newPageId,
              documentId: newId,
              pageIndex: newPages.length,
              originalRelPath: origRel,
              processedRelPath: procRel,
              thumbnailRelPath: thumbRel,
            ),
          );
        }
        final now = DateTime.now();
        await repo.insertDocumentWithPages(
          ScanDocument(
            id: newId,
            title: '${doc.title} (Part ${i + 1})',
            folderId: doc.folderId,
            sourceType: doc.sourceType,
            pageCount: newPages.length,
            byteSize: totalBytes,
            thumbnailRelPath: newPages.isNotEmpty
                ? newPages.first.thumbnailRelPath
                : null,
            createdAt: now,
            updatedAt: now,
          ),
          newPages,
        );
      }
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Split into ${ranges.length} documents')),
    );
  }

  Future<Uint8List?> _loadPageBytes(
    int displayIndex, {
    bool thumb = false,
  }) async {
    if (_isImportedPdf) {
      if (displayIndex < 0 || displayIndex >= _pdfTransforms.length) {
        return null;
      }
      final sourceIdx = _pdfTransforms[displayIndex].pageIndex;
      final cacheKey = 'pdf_${sourceIdx}_${thumb ? 'thumb' : 'full'}';
      final cached = _imageCache.get(cacheKey);
      if (cached != null) return cached;
      final renderer = ref.read(pdfPageRendererProvider);
      final bytes = await renderer.renderPage(
        sourceIdx,
        width: thumb ? 320 : 1200,
        height: thumb ? 450 : 1680,
      );
      _imageCache.put(cacheKey, bytes);
      return bytes;
    } else {
      if (displayIndex < 0 || displayIndex >= _scanPages.length) return null;
      final page = _scanPages[displayIndex];
      final rel = thumb && page.thumbnailRelPath.isNotEmpty
          ? page.thumbnailRelPath
          : (page.processedRelPath.isNotEmpty
                ? page.processedRelPath
                : page.originalRelPath);
      if (rel.isEmpty) return null;
      final cached = _imageCache.get(rel);
      if (cached != null) return cached;
      final vault = ref.read(vaultStorageProvider);
      final file = await vault.resolveFile(rel);
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      _imageCache.put(rel, bytes);
      return bytes;
    }
  }

  Future<void> _handleExport() async {
    if (_hasUnsavedChanges) {
      await _saveChanges(showFeedback: false);
    }
    final doc = _document;
    if (doc == null || !mounted) return;
    if (widget.onExportRequested != null) {
      await widget.onExportRequested!(
        doc,
        _watermark.enabled ? _watermark : null,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Document saved and ready to export')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.screenEditorTitle)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_loadError != null || _document == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.screenEditorTitle)),
        body: EmptyStateView(
          title: l10n.screenEditorTitle,
          subtitle: _loadError ?? 'Document unavailable',
        ),
      );
    }

    final doc = _document!;

    return Scaffold(
      appBar: AppBar(
        title: _isEditingTitle
            ? TextField(
                key: const ValueKey('editor_title_text_field'),
                controller: _titleController,
                autofocus: true,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                ),
                onChanged: (val) {
                  final dirty = val.trim() != doc.title;
                  if (dirty && !_hasUnsavedChanges) {
                    setState(() => _hasUnsavedChanges = true);
                  }
                },
                onSubmitted: _saveTitle,
                onTapOutside: (_) => FocusScope.of(context).unfocus(),
              )
            : Semantics(
                label: 'Edit document title',
                button: true,
                excludeSemantics: true,
                child: InkWell(
                  onTap: () => setState(() => _isEditingTitle = true),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _effectiveTitle(doc),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.edit_outlined, size: 16),
                    ],
                  ),
                ),
              ),
        actions: _isEditingTitle
            ? [
                Semantics(
                  label: 'Done editing title',
                  button: true,
                  child: IconButton(
                    onPressed: () => _saveTitle(_titleController.text),
                    icon: const Icon(Icons.check),
                    tooltip: l10n.actionSave,
                  ),
                ),
              ]
            : [
                Semantics(
                  label: 'Undo edit',
                  button: true,
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _undoStack.isNotEmpty ? _undo : null,
                    icon: const Icon(Icons.undo),
                    tooltip: 'Undo',
                  ),
                ),
                Semantics(
                  label: 'Redo edit',
                  button: true,
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _redoStack.isNotEmpty ? _redo : null,
                    icon: const Icon(Icons.redo),
                    tooltip: 'Redo',
                  ),
                ),
                Semantics(
                  label: 'Save edits',
                  button: true,
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _isSaving ? null : () => _saveChanges(),
                    icon: const Icon(Icons.save_outlined),
                    tooltip: l10n.actionSave,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
                  child: Semantics(
                    label: 'Export document',
                    button: true,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ScanItTokens.spaceMd,
                        ),
                      ),
                      onPressed: _isSaving ? null : _handleExport,
                      child: const Text('Export'),
                    ),
                  ),
                ),
              ],
      ),
      body: Column(
        children: [
          // Mode Tabs: Pages | Annotate
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: ScanItTokens.spaceLg,
              vertical: ScanItTokens.spaceSm,
            ),
            decoration: BoxDecoration(
              color: tokens.bgSurface,
              border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<_EditorTab>(
                    segments: const [
                      ButtonSegment(
                        value: _EditorTab.pages,
                        icon: Icon(Icons.grid_view_outlined),
                        label: Text('Pages'),
                      ),
                      ButtonSegment(
                        value: _EditorTab.annotate,
                        icon: Icon(Icons.edit_note_outlined),
                        label: Text('Annotate'),
                      ),
                    ],
                    selected: {_activeTab},
                    onSelectionChanged: (sel) {
                      FocusScope.of(context).unfocus();
                      setState(() {
                        _isEditingTitle = false;
                        _activeTab = sel.first;
                      });
                    },
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _activeTab == _EditorTab.pages
                ? _buildPagesTab(tokens)
                : _buildAnnotateTab(tokens),
          ),
        ],
      ),
    );
  }

  Widget _buildPagesTab(ScanItTokens tokens) {
    return Column(
      children: [
        // PDF & Page Management Action Strip
        Container(
          width: double.infinity,
          color: tokens.bgSurfaceElevated,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: ScanItTokens.spaceLg,
              vertical: ScanItTokens.spaceSm,
            ),
            child: Row(
              children: [
                if (!_isImportedPdf) ...[
                  if (widget.onAddPageRequested != null)
                    Padding(
                      padding: const EdgeInsets.only(
                        right: ScanItTokens.spaceSm,
                      ),
                      child: ActionChip(
                        avatar: const Icon(Icons.document_scanner_outlined),
                        label: const Text('Scan Page'),
                        onPressed: () async {
                          await widget.onAddPageRequested!();
                          if (mounted) await _loadDocument();
                        },
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
                    child: ActionChip(
                      avatar: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('Import Image'),
                      onPressed: _addPageFromGallery,
                    ),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
                  child: ActionChip(
                    avatar: const Icon(Icons.merge_type),
                    label: const Text('Merge PDFs'),
                    onPressed: _openMergeModal,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
                  child: ActionChip(
                    avatar: const Icon(Icons.call_split),
                    label: const Text('Split PDF'),
                    onPressed: _openSplitDialog,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
                  child: Semantics(
                    label: 'Configure watermark',
                    button: true,
                    excludeSemantics: true,
                    child: ActionChip(
                      avatar: Icon(
                        Icons.branding_watermark_outlined,
                        color: _watermark.enabled ? tokens.brandPrimary : null,
                      ),
                      label: Text(
                        _watermark.enabled ? 'Watermark On' : 'Watermark',
                      ),
                      onPressed: _openWatermarkSheet,
                    ),
                  ),
                ),
                if (_selectedGridIndices.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
                    child: ActionChip(
                      avatar: const Icon(Icons.rotate_right),
                      label: Text('Rotate (${_selectedGridIndices.length})'),
                      onPressed: _rotateSelectedPages,
                    ),
                  ),
                  ActionChip(
                    avatar: Icon(
                      Icons.delete_outline,
                      color: tokens.statusDanger,
                    ),
                    label: Text('Delete (${_selectedGridIndices.length})'),
                    onPressed: () => _deletePages(_selectedGridIndices),
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.all(ScanItTokens.spaceLg),
            itemCount: _pageCount,
            onReorderItem: _reorderPage,
            itemBuilder: (context, index) {
              final quarterTurns = _isImportedPdf
                  ? _pdfTransforms[index].quarterTurns
                  : _scanPages[index].enhancement.rotationQuarterTurns;
              final previewTurns = _pendingPreviewTurns(index);
              final annCount = _annotationsByPage[index]?.length ?? 0;
              final isSelected = _selectedGridIndices.contains(index);
              final subtitleText = [
                if (quarterTurns != 0) '${quarterTurns * 90}° rotated',
                if (annCount > 0) '$annCount annotations',
                if (quarterTurns == 0 && annCount == 0)
                  'Tap to annotate · Drag to reorder',
              ].join(' · ');

              return Card(
                key: ValueKey(
                  _isImportedPdf
                      ? 'pdf_page_${_pdfTransforms[index].pageIndex}_$index'
                      : _scanPages[index].id,
                ),
                margin: const EdgeInsets.only(bottom: ScanItTokens.spaceMd),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
                  side: BorderSide(
                    color: isSelected
                        ? tokens.brandPrimary
                        : tokens.borderSubtle,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    setState(() {
                      _isEditingTitle = false;
                      _activePageIndex = index;
                      _activeTab = _EditorTab.annotate;
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ScanItTokens.spaceSm,
                      vertical: ScanItTokens.spaceSm,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Checkbox(
                          value: isSelected,
                          onChanged: (v) {
                            FocusScope.of(context).unfocus();
                            setState(() {
                              if (v == true) {
                                _selectedGridIndices.add(index);
                              } else {
                                _selectedGridIndices.remove(index);
                              }
                            });
                          },
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            ScanItTokens.radiusXs,
                          ),
                          child: SizedBox(
                            width: 48,
                            height: 64,
                            child: FutureBuilder<Uint8List?>(
                              future: _loadPageBytes(index, thumb: true),
                              builder: (ctx, snap) {
                                if (snap.data == null) {
                                  return Container(
                                    color: tokens.bgSurfaceSunken,
                                    child: const Icon(
                                      Icons.description_outlined,
                                    ),
                                  );
                                }
                                return RotatedBox(
                                  quarterTurns: previewTurns,
                                  child: Image.memory(
                                    snap.data!,
                                    fit: BoxFit.cover,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: ScanItTokens.spaceMd),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Page ${index + 1}',
                                style: Theme.of(context).textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitleText,
                                style: Theme.of(context).textTheme.bodySmall,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Semantics(
                                    label: 'Rotate page ${index + 1}',
                                    button: true,
                                    child: IconButton(
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        FocusScope.of(context).unfocus();
                                        _rotatePage(index);
                                      },
                                      icon: const Icon(Icons.rotate_right),
                                      tooltip: 'Rotate 90°',
                                    ),
                                  ),
                                  Semantics(
                                    label: 'Delete page ${index + 1}',
                                    button: true,
                                    child: IconButton(
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        FocusScope.of(context).unfocus();
                                        _deletePage(index);
                                      },
                                      icon: Icon(
                                        Icons.delete_outline,
                                        color: tokens.statusDanger,
                                      ),
                                      tooltip: 'Delete page',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        ReorderableDragStartListener(
                          index: index,
                          child: const SizedBox(
                            width: ScanItTokens.minTouchTarget,
                            height: ScanItTokens.minTouchTarget,
                            child: Center(child: Icon(Icons.drag_handle)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAnnotateTab(ScanItTokens tokens) {
    final maxIdx = math.max(0, _pageCount - 1);
    final safeIndex = _activePageIndex.clamp(0, maxIdx).toInt();
    final previewTurns = _pageCount == 0 ? 0 : _pendingPreviewTurns(safeIndex);
    final double baseAspect = _pageCount == 0 || _isImportedPdf
        ? 0.707
        : (_scanPages[safeIndex].width > 0 && _scanPages[safeIndex].height > 0
              ? _scanPages[safeIndex].width / _scanPages[safeIndex].height
              : 0.707);
    final visualAspect = previewTurns.isOdd ? (1.0 / baseAspect) : baseAspect;
    final pageAnnotations = _annotationsByPage[safeIndex] ?? const [];

    return Column(
      children: [
        // Page switcher bar
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ScanItTokens.spaceLg,
            vertical: ScanItTokens.spaceXs,
          ),
          color: tokens.bgSurfaceElevated,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: safeIndex > 0
                    ? () => setState(() {
                        _activePageIndex = safeIndex - 1;
                        _selectedAnnotationId = null;
                      })
                    : null,
                icon: const Icon(Icons.chevron_left),
                tooltip: 'Previous page',
              ),
              Flexible(
                child: Text(
                  'Page ${safeIndex + 1} of $_pageCount',
                  style: Theme.of(context).textTheme.labelLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                onPressed: safeIndex + 1 < _pageCount
                    ? () => setState(() {
                        _activePageIndex = safeIndex + 1;
                        _selectedAnnotationId = null;
                      })
                    : null,
                icon: const Icon(Icons.chevron_right),
                tooltip: 'Next page',
              ),
            ],
          ),
        ),

        // Interactive Page + Annotation + Watermark Preview Canvas
        Expanded(
          child: Container(
            color: tokens.bgSurfaceSunken,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(ScanItTokens.spaceLg),
            child: AspectRatio(
              aspectRatio: visualAspect,
              child: Container(
                decoration: BoxDecoration(
                  color: tokens.bgSurface,
                  boxShadow: [
                    BoxShadow(
                      color: tokens.bgScrim.withValues(alpha: 0.2),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    FutureBuilder<Uint8List?>(
                      future: _loadPageBytes(safeIndex),
                      builder: (ctx, snap) {
                        if (snap.data == null) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        return RotatedBox(
                          quarterTurns: previewTurns,
                          child: Image.memory(snap.data!, fit: BoxFit.fill),
                        );
                      },
                    ),
                    AnnotationOverlay(
                      annotations: pageAnnotations,
                      activeTool: _activeTool,
                      activeColorHex: _activeColorHex,
                      strokeWidth: _strokeWidth,
                      fontSize: _fontSize,
                      signaturePngs: _signaturePngs,
                      selectedAnnotationId: _selectedAnnotationId,
                      onSelectedAnnotationChanged: (id) =>
                          setState(() => _selectedAnnotationId = id),
                      onAnnotationsChanged: (next) =>
                          _updatePageAnnotations(safeIndex, next),
                      onPlaceSignatureAt: (pos) {
                        if (_pendingSignatureAsset != null) {
                          _placeSignature(_pendingSignatureAsset!, pos);
                        } else {
                          unawaited(_openSignaturePad(targetPos: pos));
                        }
                      },
                    ),
                    if (_watermark.enabled && _watermark.text.trim().isNotEmpty)
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _WatermarkPreviewPainter(_watermark),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Contextual Color / Stroke Bar
        if (_activeTool == EditorAnnotationTool.highlight ||
            _activeTool == EditorAnnotationTool.ink ||
            _activeTool == EditorAnnotationTool.text ||
            _activeTool == EditorAnnotationTool.shapeRect ||
            _activeTool == EditorAnnotationTool.shapeArrow)
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: tokens.bgSurfaceElevated,
              border: Border(top: BorderSide(color: tokens.borderSubtle)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: ScanItTokens.spaceLg,
                vertical: ScanItTokens.spaceXs,
              ),
              child: Row(
                children: [
                  for (final hex in _annotationColors)
                    Semantics(
                      label: 'Annotation color 0x${hex.toRadixString(16)}',
                      selected: _activeColorHex == hex,
                      button: true,
                      child: InkResponse(
                        onTap: () => setState(() => _activeColorHex = hex),
                        radius: 24,
                        child: SizedBox(
                          width: ScanItTokens.minTouchTarget,
                          height: ScanItTokens.minTouchTarget,
                          child: Center(
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: Color(hex),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _activeColorHex == hex
                                      ? tokens.brandPrimary
                                      : tokens.borderSubtle,
                                  width: _activeColorHex == hex ? 2.5 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_activeTool == EditorAnnotationTool.ink ||
                      _activeTool == EditorAnnotationTool.shapeRect ||
                      _activeTool == EditorAnnotationTool.shapeArrow) ...[
                    const SizedBox(width: ScanItTokens.spaceMd),
                    DropdownButton<double>(
                      value: _strokeWidth,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 2.0, child: Text('Thin')),
                        DropdownMenuItem(value: 3.0, child: Text('Medium')),
                        DropdownMenuItem(value: 6.0, child: Text('Bold')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _strokeWidth = v);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),

        // Bottom Annotation Toolbar
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ScanItTokens.spaceSm,
            vertical: ScanItTokens.spaceSm,
          ),
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            border: Border(top: BorderSide(color: tokens.borderSubtle)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _ToolButton(
                  iconPath: 'M5 3l14 7-6 2-2 6z',
                  label: 'Select',
                  selected: _activeTool == EditorAnnotationTool.select,
                  onTap: () =>
                      setState(() => _activeTool = EditorAnnotationTool.select),
                ),
                _ToolButton(
                  iconPath: 'M15 4l5 5-9 9H6v-5zM4 21h8',
                  label: 'Highlight',
                  selected: _activeTool == EditorAnnotationTool.highlight,
                  onTap: () => setState(() {
                    _activeTool = EditorAnnotationTool.highlight;
                    if (_activeColorHex == 0xFF0E1526) {
                      _activeColorHex = 0xFFFFD500;
                    }
                  }),
                ),
                _ToolButton(
                  iconPath: 'M4 20l4-1 11-11-3-3L5 16zM14 6l3 3',
                  label: 'Draw',
                  semanticLabel: 'Ink',
                  selected: _activeTool == EditorAnnotationTool.ink,
                  onTap: () => setState(() {
                    _activeTool = EditorAnnotationTool.ink;
                    if (_activeColorHex == 0xFFFFD500) {
                      _activeColorHex = 0xFF2350E6;
                    }
                  }),
                ),
                _ToolButton(
                  iconPath: 'M5 6V4h14v2M12 4v16M9 20h6',
                  label: 'Text',
                  semanticLabel: 'Text Box',
                  selected: _activeTool == EditorAnnotationTool.text,
                  onTap: () => setState(() {
                    _activeTool = EditorAnnotationTool.text;
                    if (_activeColorHex == 0xFFFFD500) {
                      _activeColorHex = 0xFF0E1526;
                    }
                  }),
                ),
                _ToolButton(
                  iconPath: 'M4 5h16v14H4z',
                  label: 'Rectangle',
                  selected: _activeTool == EditorAnnotationTool.shapeRect,
                  onTap: () => setState(
                    () => _activeTool = EditorAnnotationTool.shapeRect,
                  ),
                ),
                _ToolButton(
                  iconPath: 'M5 12h14M13 6l6 6-6 6',
                  label: 'Arrow',
                  selected: _activeTool == EditorAnnotationTool.shapeArrow,
                  onTap: () => setState(
                    () => _activeTool = EditorAnnotationTool.shapeArrow,
                  ),
                ),
                _ToolButton(
                  iconPath: 'M3 16c2-6 4-9 6-9 3 0-3 9 0 9 2 0 3-4 5-4 1 0 1 2 3 2M3 20h18',
                  label: 'Signature',
                  selected: _activeTool == EditorAnnotationTool.signature,
                  onTap: () => unawaited(_openSignaturePad()),
                ),
                _ToolButton(
                  iconPath: 'M12 3s6 6.5 6 11a6 6 0 0 1-12 0c0-4.5 6-11 6-11z',
                  label: 'Watermark',
                  selected: _watermark.enabled,
                  onTap: () => unawaited(_openWatermarkSheet()),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<ProcessedImageResult> _bakeRotationInline({
    required String sourcePath,
    required String outputPath,
    required String thumbPath,
    required int quarterTurns,
  }) async {
    final bytes = await File(sourcePath).readAsBytes();
    final decoded = im.decodeImage(bytes);
    if (decoded == null) {
      return const ProcessedImageResult(width: 200, height: 280, byteSize: 0);
    }
    final turns = ((quarterTurns % 4) + 4) % 4;
    final rotated = turns == 0
        ? decoded
        : im.copyRotate(decoded, angle: turns * 90);
    final encoded = Uint8List.fromList(im.encodeJpg(rotated, quality: 90));
    await File(outputPath).writeAsBytes(encoded, flush: true);
    final thumb = rotated.width > 300
        ? im.copyResize(rotated, width: 300)
        : rotated;
    await File(thumbPath)
        .writeAsBytes(im.encodeJpg(thumb, quality: 80), flush: true);
    return ProcessedImageResult(
      width: rotated.width,
      height: rotated.height,
      byteSize: encoded.length,
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.iconPath,
    required this.label,
    required this.selected,
    required this.onTap,
    this.semanticLabel,
  });

  /// 24px stroke icon path from the v1.1 design.
  final String iconPath;
  final String label;
  final String? semanticLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        label: '${semanticLabel ?? label} tool',
        selected: selected,
        button: true,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
          child: Container(
            constraints: const BoxConstraints(
              minWidth: 64,
              minHeight: ScanItTokens.minTouchTarget,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? tokens.brandPrimaryContainer : null,
              borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StrokeIcon(
                  iconPath,
                  size: 22,
                  color: selected ? tokens.brandPrimary : tokens.textSecondary,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: selected
                        ? tokens.onBrandPrimaryContainer
                        : tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WatermarkPreviewPainter extends CustomPainter {
  const _WatermarkPreviewPainter(this.config);

  final WatermarkConfig config;

  @override
  void paint(Canvas canvas, Size size) {
    final isUrdu = PdfManipulationService.containsArabicOrUrdu(config.text);
    final scaledSize = (config.fontSize * (size.width / 595.0)).clamp(
      10.0,
      54.0,
    );
    final textPainter = TextPainter(
      text: TextSpan(
        text: config.text,
        style: TextStyle(
          fontFamily: isUrdu ? 'Noto Naskh Arabic' : 'Inter',
          fontSize: scaledSize,
          fontWeight: FontWeight.w700,
          color: Color(config.colorHex)
              .withValues(alpha: config.opacity.clamp(0.05, 0.85)),
        ),
      ),
      textDirection: isUrdu ? TextDirection.rtl : TextDirection.ltr,
    )..layout();

    final rad = config.angleDegrees * math.pi / 180.0;

    void paintAt(double cx, double cy) {
      canvas.save();
      canvas.translate(cx, cy);
      canvas.rotate(rad);
      textPainter.paint(
        canvas,
        Offset(-textPainter.width / 2, -textPainter.height / 2),
      );
      canvas.restore();
    }

    if (config.tiled) {
      final stepX = math.max(textPainter.width * 1.6, 110.0);
      final stepY = math.max(textPainter.height * 3.0, 90.0);
      for (var cy = stepY * 0.5; cy < size.height; cy += stepY) {
        for (var cx = stepX * 0.5; cx < size.width; cx += stepX) {
          paintAt(cx, cy);
        }
      }
    } else {
      paintAt(size.width / 2, size.height / 2);
    }
  }

  @override
  bool shouldRepaint(covariant _WatermarkPreviewPainter oldDelegate) =>
      oldDelegate.config != config;
}

class _SplitDocumentDialog extends StatefulWidget {
  const _SplitDocumentDialog({required this.pageCount});

  final int pageCount;

  @override
  State<_SplitDocumentDialog> createState() => _SplitDocumentDialogState();
}

class _SplitDocumentDialogState extends State<_SplitDocumentDialog> {
  late final TextEditingController _rangeController;

  @override
  void initState() {
    super.initState();
    final half = (widget.pageCount / 2).ceil();
    _rangeController = TextEditingController(
      text: '1-$half, ${half + 1}-${widget.pageCount}',
    );
  }

  @override
  void dispose() {
    _rangeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Split Document'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Enter 1-based page ranges (1–${widget.pageCount}):'),
              const SizedBox(height: ScanItTokens.spaceSm),
              TextField(
                controller: _rangeController,
                decoration: const InputDecoration(
                  hintText: 'e.g., 1-2, 3-4',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop(_rangeController.text.trim()),
          child: const Text('Split'),
        ),
      ],
    );
  }
}

class _WatermarkConfigSheet extends StatefulWidget {
  const _WatermarkConfigSheet({required this.initial});

  final WatermarkConfig initial;

  @override
  State<_WatermarkConfigSheet> createState() => _WatermarkConfigSheetState();
}

class _WatermarkConfigSheetState extends State<_WatermarkConfigSheet> {
  static const List<int> _wmColors = [
    0xFF334155,
    0xFF0B6B63,
    0xFF1D4ED8,
    0xFFB91C1C,
  ];

  late WatermarkConfig _draft;
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
    _textController = TextEditingController(text: _draft.text);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final isUrdu = PdfManipulationService.containsArabicOrUrdu(
      _textController.text,
    );
    return Padding(
      padding: EdgeInsets.only(
        left: ScanItTokens.spaceLg,
        right: ScanItTokens.spaceLg,
        top: ScanItTokens.spaceLg,
        bottom: MediaQuery.of(context).viewInsets.bottom + ScanItTokens.spaceLg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Watermark Configuration',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Semantics(
                  label: 'Enable watermark',
                  toggled: _draft.enabled,
                  child: Switch.adaptive(
                    value: _draft.enabled,
                    activeTrackColor: tokens.brandPrimary,
                    onChanged: (v) =>
                        setState(() => _draft = _draft.copyWith(enabled: v)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: ScanItTokens.spaceSm),
            TextField(
              controller: _textController,
              textDirection: isUrdu ? TextDirection.rtl : TextDirection.ltr,
              style: TextStyle(
                fontFamily: isUrdu ? 'Noto Naskh Arabic' : 'Inter',
              ),
              decoration: const InputDecoration(
                labelText: 'Watermark Text',
                border: OutlineInputBorder(),
              ),
              onChanged: (val) =>
                  setState(() => _draft = _draft.copyWith(text: val)),
            ),
            const SizedBox(height: ScanItTokens.spaceMd),
            Text('Opacity (${(_draft.opacity * 100).round()}%)'),
            Slider(
              min: 0.05,
              max: 0.80,
              divisions: 15,
              value: _draft.opacity.clamp(0.05, 0.80),
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(opacity: v)),
            ),
            Text('Angle (${_draft.angleDegrees.round()}°)'),
            Slider(
              min: -60,
              max: 60,
              divisions: 24,
              value: _draft.angleDegrees.clamp(-60.0, 60.0),
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(angleDegrees: v)),
            ),
            Text('Font Size (${_draft.fontSize.round()} pt)'),
            Slider(
              min: 12,
              max: 72,
              divisions: 15,
              value: _draft.fontSize.clamp(12.0, 72.0),
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(fontSize: v)),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tiled Grid'),
              value: _draft.tiled,
              activeTrackColor: tokens.brandPrimary,
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(tiled: v)),
            ),
            Row(
              children: [
                const Text('Color: '),
                const SizedBox(width: ScanItTokens.spaceSm),
                for (final hex in _wmColors)
                  Semantics(
                    label: 'Watermark color 0x${hex.toRadixString(16)}',
                    selected: _draft.colorHex == hex,
                    button: true,
                    child: InkResponse(
                      onTap: () => setState(
                        () => _draft = _draft.copyWith(colorHex: hex),
                      ),
                      radius: 24,
                      child: SizedBox(
                        width: ScanItTokens.minTouchTarget,
                        height: ScanItTokens.minTouchTarget,
                        child: Center(
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Color(hex),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _draft.colorHex == hex
                                    ? tokens.brandPrimary
                                    : tokens.borderSubtle,
                                width: _draft.colorHex == hex ? 3 : 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: ScanItTokens.spaceLg),
            SizedBox(
              height: ScanItTokens.minTouchTarget,
              child: FilledButton(
                onPressed: () {
                  final finalText = _textController.text.trim();
                  Navigator.of(context).pop(
                    _draft.copyWith(
                      text: finalText.isEmpty ? 'CONFIDENTIAL' : finalText,
                    ),
                  );
                },
                child: const Text('Apply Watermark'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
