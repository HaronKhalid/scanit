import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_document/pdf_document.dart' as pdf_doc;
import 'package:share_plus/share_plus.dart';

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/utils/lru_memory_cache.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/scanit_ui.dart';
import '../library/document_actions_sheet.dart';
import '../library/library_ui.dart';
import '../library/starred_documents.dart';
import '../tools/tools_routes.dart';
import '../../l10n/app_localizations.dart';
import 'pdf_page_renderer.dart';
import 'pdf_search_service.dart';

/// Fast, offline Document Reader supporting both scanned image pages
/// (backed by [LruMemoryCache]) and imported PDFs (backed by [PdfPageRenderer]).
class DocumentReaderScreen extends ConsumerStatefulWidget {
  const DocumentReaderScreen({
    super.key,
    required this.documentId,
    this.onExportDocument,
  });

  final String documentId;
  final Future<void> Function(ScanDocument document)? onExportDocument;

  @override
  ConsumerState<DocumentReaderScreen> createState() =>
      _DocumentReaderScreenState();
}

class _LoadedPageData {
  const _LoadedPageData({required this.bytes, required this.size});

  final Uint8List? bytes;
  final RenderedPageSize? size;
}

class _DocumentReaderScreenState extends ConsumerState<DocumentReaderScreen> {
  static const double _minScale = 1.0;
  static const double _maxScale = 5.0;
  static const double _zoomStep = 0.25;
  static const double _doubleTapScale = 2.5;

  final LruMemoryCache<String, Uint8List> _pageCache = LruMemoryCache(
    maxBytes: 32 * 1024 * 1024,
    maxEntries: 16,
  );
  final Map<int, Future<_LoadedPageData>> _inFlightLoads = {};
  final Map<int, RenderedPageSize> _pageSizes = {};

  final PageController _pageController = PageController();
  final TransformationController _transformController =
      TransformationController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  ScanDocument? _document;
  List<ScanPage> _scanPages = const [];
  List<OcrPageResult?> _ocrResults = const [];
  pdf_doc.PdfDocument? _searchablePdfDoc;
  int _totalPages = 0;
  int _currentPage = 0;
  double _currentScale = 1.0;

  bool _isLoading = true;
  String? _loadError;

  bool _searchOpen = false;
  String _searchQuery = '';
  List<ReaderSearchMatch> _matches = const [];
  int _activeMatchIndex = -1;
  Offset? _doubleTapLocalPosition;
  int _reloadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _transformController.addListener(_onTransformChanged);
    unawaited(_loadDocument());
  }

  @override
  void dispose() {
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    _pageController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _pageCache.clear();
    super.dispose();
  }

  void _onTransformChanged() {
    final scale = _transformController.value.getMaxScaleOnAxis().clamp(
      _minScale,
      _maxScale,
    );
    if ((scale - _currentScale).abs() > 0.005) {
      setState(() {
        _currentScale = scale;
      });
    }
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
      if (!mounted) return;

      if (doc == null) {
        setState(() {
          _isLoading = false;
          _loadError = 'Document not found';
        });
        return;
      }

      if (doc.sourceType == DocumentSourceType.importedPdf &&
          doc.importedPdfRelPath != null &&
          doc.importedPdfRelPath!.isNotEmpty) {
        final pdfFile = await vault.resolveFile(doc.importedPdfRelPath!);
        final renderer = ref.read(pdfPageRendererProvider);
        await renderer.open(pdfFile.path);
        if (!mounted) return;

        final count = renderer.pageCount > 0
            ? renderer.pageCount
            : doc.pageCount;
        final pages = await repo.getPagesForDocument(doc.id);

        setState(() {
          _document = doc;
          _scanPages = pages;
          _totalPages = count;
          _currentPage = 0;
          _isLoading = false;
        });
      } else {
        final pages = await repo.getPagesForDocument(doc.id);
        final ocrList = await Future.wait(
          pages.map((p) => _loadPageOcr(vault, p)),
        );
        if (!mounted) return;

        for (var i = 0; i < pages.length; i++) {
          final p = pages[i];
          _pageSizes[i] = RenderedPageSize(
            width: p.width > 0 ? p.width.toDouble() : 1000.0,
            height: p.height > 0 ? p.height.toDouble() : 1414.0,
          );
        }

        setState(() {
          _document = doc;
          _scanPages = pages;
          _ocrResults = ocrList;
          _totalPages = pages.length;
          _currentPage = 0;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = e.toString();
      });
    }
  }

  Future<OcrPageResult?> _loadPageOcr(VaultStorage vault, ScanPage page) async {
    if (page.ocrJsonRelPath != null && page.ocrJsonRelPath!.isNotEmpty) {
      try {
        final file = await vault.resolveFile(page.ocrJsonRelPath!);
        if (file.existsSync()) {
          final raw = await file.readAsString();
          final json = jsonDecode(raw) as Map<String, dynamic>;
          return OcrPageResult.fromJson(json);
        }
      } catch (_) {
        // Fallback to plain text below if JSON is unreadable.
      }
    }
    if (page.ocrPlainText.trim().isNotEmpty) {
      return OcrPageResult(
        language: OcrLanguage.eng,
        fullText: page.ocrPlainText,
        words: const [],
        durationMs: 0,
      );
    }
    return null;
  }

  Future<_LoadedPageData> _loadPageData(int pageIndex) {
    final doc = _document;
    if (doc == null) {
      return Future.value(const _LoadedPageData(bytes: null, size: null));
    }

    final cacheKey = '${doc.id}_p$pageIndex';
    final cached = _pageCache.get(cacheKey);
    if (cached != null) {
      return Future.value(
        _LoadedPageData(bytes: cached, size: _pageSizes[pageIndex]),
      );
    }

    return _inFlightLoads.putIfAbsent(pageIndex, () async {
      try {
        if (doc.sourceType == DocumentSourceType.importedPdf &&
            doc.importedPdfRelPath != null &&
            doc.importedPdfRelPath!.isNotEmpty) {
          final renderer = ref.read(pdfPageRendererProvider);
          final size = await renderer.getPageSize(pageIndex);
          _pageSizes[pageIndex] = size;

          const targetWidth = 1240;
          final targetHeight = (targetWidth / size.aspectRatio).round().clamp(
            200,
            2400,
          );
          final bytes = await renderer.renderPage(
            pageIndex,
            width: targetWidth,
            height: targetHeight,
          );
          _pageCache.put(cacheKey, bytes);
          return _LoadedPageData(bytes: bytes, size: size);
        }

        if (pageIndex < 0 || pageIndex >= _scanPages.length) {
          return const _LoadedPageData(bytes: null, size: null);
        }
        final page = _scanPages[pageIndex];
        final relPath = page.processedRelPath.isNotEmpty
            ? page.processedRelPath
            : page.originalRelPath;
        if (relPath.isEmpty) {
          return _LoadedPageData(bytes: null, size: _pageSizes[pageIndex]);
        }

        final vault = ref.read(vaultStorageProvider);
        final file = await vault.resolveFile(relPath);
        if (!file.existsSync()) {
          return _LoadedPageData(bytes: null, size: _pageSizes[pageIndex]);
        }
        final bytes = await file.readAsBytes();
        _pageCache.put(cacheKey, bytes);
        return _LoadedPageData(bytes: bytes, size: _pageSizes[pageIndex]);
      } finally {
        final _ = _inFlightLoads.remove(pageIndex);
      }
    });
  }

  Future<void> _toggleSearch() async {
    if (_searchOpen) {
      setState(() {
        _searchOpen = false;
        _searchQuery = '';
        _searchController.clear();
        _matches = const [];
        _activeMatchIndex = -1;
      });
      return;
    }

    setState(() {
      _searchOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  Future<void> _runSearch(String query) async {
    _searchQuery = query;
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _matches = const [];
        _activeMatchIndex = -1;
      });
      return;
    }

    final doc = _document;
    if (doc == null) return;

    final searchService = ref.read(pdfSearchServiceProvider);
    List<ReaderSearchMatch> results;

    if (doc.sourceType == DocumentSourceType.importedPdf &&
        doc.importedPdfRelPath != null &&
        doc.importedPdfRelPath!.isNotEmpty) {
      try {
        var pdfDoc = _searchablePdfDoc;
        if (pdfDoc == null) {
          final vault = ref.read(vaultStorageProvider);
          final file = await vault.resolveFile(doc.importedPdfRelPath!);
          if (file.existsSync()) {
            final bytes = await file.readAsBytes();
            pdfDoc = pdf_doc.PdfDocument.open(bytes);
            _searchablePdfDoc = pdfDoc;
          }
        }
        results = pdfDoc != null
            ? searchService.searchPdfDocument(pdfDoc, trimmed)
            : searchService.searchScannedPages(_ocrResults, trimmed);
      } catch (_) {
        results = searchService.searchScannedPages(_ocrResults, trimmed);
      }
    } else {
      results = searchService.searchScannedPages(_ocrResults, trimmed);
    }

    if (!mounted || _searchQuery != query) return;

    setState(() {
      _matches = results;
      _activeMatchIndex = results.isEmpty ? -1 : 0;
    });

    if (results.isNotEmpty) {
      _jumpToPage(results.first.pageIndex);
    }
  }

  void _stepMatch(int delta) {
    if (_matches.isEmpty) return;
    final nextIndex = (_activeMatchIndex + delta) % _matches.length;
    final wrappedIndex = nextIndex < 0
        ? nextIndex + _matches.length
        : nextIndex;
    setState(() {
      _activeMatchIndex = wrappedIndex;
    });
    _jumpToPage(_matches[wrappedIndex].pageIndex);
  }

  void _jumpToPage(int pageIndex) {
    if (_totalPages <= 0) return;
    final clamped = pageIndex.clamp(0, _totalPages - 1);
    _resetZoom();
    if (_pageController.hasClients) {
      _pageController.jumpToPage(clamped);
    }
    if (clamped != _currentPage) {
      setState(() {
        _currentPage = clamped;
      });
    }
  }

  void _setZoomScale(double targetScale, {Offset? focalPoint}) {
    final clamped = targetScale.clamp(_minScale, _maxScale);
    if ((clamped - 1.0).abs() < 0.01) {
      _resetZoom();
      return;
    }

    if (focalPoint != null) {
      final dx = focalPoint.dx * (1 - clamped);
      final dy = focalPoint.dy * (1 - clamped);
      _transformController.value = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(clamped, clamped, 1.0, 1.0);
    } else {
      _transformController.value = Matrix4.identity()
        ..scaleByDouble(clamped, clamped, 1.0, 1.0);
    }
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
  }

  void _handleDoubleTap() {
    if (_currentScale > 1.25) {
      _resetZoom();
    } else {
      _setZoomScale(_doubleTapScale, focalPoint: _doubleTapLocalPosition);
    }
  }

  Future<void> _openSubRouteAndReload(String route) async {
    final prevPage = _currentPage;
    await context.push(route);
    if (!mounted) return;
    _pageCache.clear();
    _inFlightLoads.clear();
    _pageSizes.clear();
    _searchablePdfDoc = null;
    if (_document?.sourceType == DocumentSourceType.importedPdf) {
      ref.invalidate(pdfPageRendererProvider);
    }
    setState(() {
      _reloadGeneration++;
    });
    await _loadDocument();
    if (!mounted) return;
    if (prevPage > 0 && _totalPages > 0) {
      _jumpToPage(prevPage.clamp(0, _totalPages - 1));
    }
    if (_searchOpen && _searchQuery.trim().isNotEmpty) {
      await _runSearch(_searchQuery);
    }
  }

  Future<void> _handleShareOrExport(ScanDocument doc) async {
    if (widget.onExportDocument != null) {
      await widget.onExportDocument!(doc);
      return;
    }

    final vault = ref.read(vaultStorageProvider);
    final files = <XFile>[];
    if (doc.sourceType == DocumentSourceType.importedPdf &&
        doc.importedPdfRelPath != null &&
        doc.importedPdfRelPath!.isNotEmpty) {
      final file = await vault.resolveFile(doc.importedPdfRelPath!);
      if (file.existsSync()) {
        files.add(XFile(file.path));
      }
    } else {
      for (final page in _scanPages) {
        final rel = page.processedRelPath.isNotEmpty
            ? page.processedRelPath
            : page.originalRelPath;
        if (rel.isEmpty) continue;
        final file = await vault.resolveFile(rel);
        if (file.existsSync()) {
          files.add(XFile(file.path));
        }
      }
    }

    if (files.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(doc.title)));
      return;
    }

    await SharePlus.instance.share(ShareParams(files: files, text: doc.title));
  }

  Future<void> _openMore(ScanDocument doc) async {
    final result = await showDocumentActionsSheet(
      context,
      ref,
      doc,
      showOpen: false,
      onExport: (d, {format}) => _handleShareOrExport(d),
    );
    if (!mounted) return;
    if (result == DocumentActionResult.deleted) {
      Navigator.of(context).maybePop();
    } else if (result == DocumentActionResult.changed) {
      await _loadDocument();
    }
  }

  Widget _buildDocActions(BuildContext context, ScanItTokens tokens) {
    final doc = _document!;
    Widget item(String label, Widget icon, VoidCallback onTap) => Expanded(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 54,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                icon,
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Row(
      key: const Key('reader-doc-actions'),
      children: [
        item(
          'Share',
          StrokeIcon(AppIcons.share, color: tokens.textPrimary),
          () => unawaited(_handleShareOrExport(doc)),
        ),
        item(
          'Edit',
          Icon(Icons.edit_outlined, color: tokens.textPrimary),
          () => unawaited(
            _openSubRouteAndReload(ScanItRoutes.editorPath(doc.id)),
          ),
        ),
        item(
          'Sign',
          StrokeIcon(AppIcons.sign, color: tokens.textPrimary),
          () => unawaited(
            _openSubRouteAndReload(toolRouteFor(ToolsRoutes.sign, doc.id)),
          ),
        ),
        item(
          'Text',
          StrokeIcon(AppIcons.extractText, color: tokens.textPrimary),
          () => unawaited(_openSubRouteAndReload(ScanItRoutes.ocrPath(doc.id))),
        ),
        item(
          'More',
          StrokeIcon(
            AppIcons.dotsHorizontal,
            strokeWidth: 3.6,
            color: tokens.textPrimary,
          ),
          () => unawaited(_openMore(doc)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final doc = _document;

    return Scaffold(
      backgroundColor: tokens.bgSurfaceSunken,
      appBar: AppBar(
        backgroundColor: tokens.bgSurfaceSunken,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              doc?.title ?? l10n.screenReaderTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: Directionality.of(context) == TextDirection.rtl
                    ? null
                    : ScanItTheme.fontFamilyDisplay,
                fontSize: 18,
                height: 22 / 18,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            if (doc != null)
              Text(
                '${pagesLabel(doc.pageCount)} · ${formatBytes(doc.byteSize)} · '
                'Edited ${friendlyDate(doc.updatedAt).toLowerCase()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 16 / 12,
                  color: tokens.textSecondary,
                ),
              ),
          ],
        ),
        actions: [
          Semantics(
            label: l10n.searchHint,
            button: true,
            child: IconButton(
              onPressed: doc == null ? null : _toggleSearch,
              tooltip: l10n.searchHint,
              icon: Icon(_searchOpen ? Icons.search_off : Icons.search),
            ),
          ),
          if (doc != null)
            Builder(
              builder: (context) {
                final starred = ref
                    .watch(starredDocumentsProvider)
                    .contains(doc.id);
                return IconButton(
                  tooltip: starred ? 'Unstar document' : 'Star document',
                  isSelected: starred,
                  onPressed: () => unawaited(
                    ref.read(starredDocumentsProvider.notifier).toggle(doc.id),
                  ),
                  icon: ShapeIcon(
                    AppIcons.star,
                    color: starred
                        ? ScanItTokens.scanOrange
                        : tokens.textPrimary,
                    fill: starred ? ScanItTokens.scanOrange : null,
                  ),
                );
              },
            ),
          IconButton(
            tooltip: 'More actions',
            onPressed: doc == null ? null : () => unawaited(_openMore(doc)),
            icon: StrokeIcon(
              AppIcons.dotsHorizontal,
              strokeWidth: 3.6,
              color: tokens.textPrimary,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_searchOpen) _buildSearchBar(context, l10n, tokens),
          Expanded(child: _buildViewerBody(context, l10n, tokens)),
        ],
      ),
      bottomNavigationBar: _totalPages > 0
          ? _buildBottomBar(context, l10n, tokens)
          : (doc != null
                ? Material(
                    color: tokens.bgSurface,
                    child: SafeArea(
                      top: false,
                      child: _buildDocActions(context, tokens),
                    ),
                  )
                : null),
    );
  }

  Widget _buildSearchBar(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
  ) {
    final activeDisplay = _matches.isEmpty ? 0 : (_activeMatchIndex + 1);
    final counterText = '$activeDisplay / ${_matches.length}';

    return Material(
      color: tokens.bgSurface,
      elevation: 1,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: ScanItTokens.spaceMd,
          vertical: ScanItTokens.spaceSm,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                focusNode: _searchFocusNode,
                textInputAction: TextInputAction.search,
                onChanged: _runSearch,
                onSubmitted: _runSearch,
                decoration: InputDecoration(
                  hintText: l10n.searchHint,
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchController.clear();
                            unawaited(_runSearch(''));
                          },
                          tooltip: l10n.actionCancel,
                          icon: const Icon(Icons.clear, size: 18),
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceMd,
                    vertical: ScanItTokens.spaceSm,
                  ),
                ),
              ),
            ),
            const SizedBox(width: ScanItTokens.spaceSm),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ScanItTokens.spaceXs,
              ),
              child: Text(
                counterText,
                maxLines: 1,
                softWrap: false,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _matches.isEmpty ? null : () => _stepMatch(-1),
              tooltip: 'Previous match',
              icon: const Icon(Icons.keyboard_arrow_up),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _matches.isEmpty ? null : () => _stepMatch(1),
              tooltip: 'Next match',
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _toggleSearch,
              tooltip: l10n.actionCancel,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewerBody(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
  ) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null || _document == null) {
      return EmptyStateView(
        title: l10n.screenReaderTitle,
        subtitle: _loadError ?? l10n.emptyLibraryTitle,
      );
    }
    if (_totalPages == 0) {
      return EmptyStateView(
        title: _document!.title,
        subtitle: l10n.emptyLibrarySubtitle,
      );
    }

    final disablePageSwipe = _currentScale > 1.05;

    return PageView.builder(
      controller: _pageController,
      physics: disablePageSwipe
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      itemCount: _totalPages,
      onPageChanged: (index) {
        _resetZoom();
        setState(() {
          _currentPage = index;
        });
      },
      itemBuilder: (context, pageIndex) {
        return _ReaderPageCanvas(
          pageIndex: pageIndex,
          reloadGeneration: _reloadGeneration,
          loadData: () => _loadPageData(pageIndex),
          initialPageSize: _pageSizes[pageIndex],
          matches: _matches
              .where((m) => m.pageIndex == pageIndex)
              .toList(growable: false),
          activeMatchIndex: _activeMatchIndex,
          transformationController: _transformController,
          minScale: _minScale,
          maxScale: _maxScale,
          onDoubleTapDown: (details) {
            _doubleTapLocalPosition = details.localPosition;
          },
          onDoubleTap: _handleDoubleTap,
        );
      },
    );
  }

  Widget _buildBottomBar(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
  ) {
    final zoomPercent = (_currentScale * 100).round();

    return Material(
      color: tokens.bgSurface,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: ScanItTokens.spaceMd,
          vertical: ScanItTokens.spaceSm,
        ),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.borderSubtle)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_totalPages > 1)
                Slider(
                  value: _currentPage.toDouble().clamp(
                    0.0,
                    (_totalPages - 1).toDouble(),
                  ),
                  min: 0,
                  max: (_totalPages - 1).toDouble(),
                  divisions: _totalPages - 1,
                  label: l10n.pageIndicator(_currentPage + 1, _totalPages),
                  onChanged: (value) {
                    _jumpToPage(value.round());
                  },
                ),
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: ScanItTokens.spaceXs,
                      ),
                      child: Text(
                        l10n.pageIndicator(_currentPage + 1, _totalPages),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: ScanItTokens.spaceSm),
                  Semantics(
                    label: 'Zoom out',
                    button: true,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: _currentScale <= _minScale
                          ? null
                          : () => _setZoomScale(_currentScale - _zoomStep),
                      tooltip: 'Zoom out',
                      icon: const Icon(Icons.remove),
                    ),
                  ),
                  Semantics(
                    label: 'Reset zoom $zoomPercent%',
                    button: true,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ScanItTokens.spaceSm,
                        ),
                      ),
                      onPressed: _resetZoom,
                      child: Text(
                        '$zoomPercent%',
                        maxLines: 1,
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    label: 'Zoom in',
                    button: true,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: _currentScale >= _maxScale
                          ? null
                          : () => _setZoomScale(_currentScale + _zoomStep),
                      tooltip: 'Zoom in',
                      icon: const Icon(Icons.add),
                    ),
                  ),
                ],
              ),
              if (_document != null) ...[
                Divider(height: 1, color: tokens.borderSubtle),
                _buildDocActions(context, tokens),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderPageCanvas extends StatefulWidget {
  const _ReaderPageCanvas({
    required this.pageIndex,
    required this.reloadGeneration,
    required this.loadData,
    required this.initialPageSize,
    required this.matches,
    required this.activeMatchIndex,
    required this.transformationController,
    required this.minScale,
    required this.maxScale,
    required this.onDoubleTapDown,
    required this.onDoubleTap,
  });

  final int pageIndex;
  final int reloadGeneration;
  final Future<_LoadedPageData> Function() loadData;
  final RenderedPageSize? initialPageSize;
  final List<ReaderSearchMatch> matches;
  final int activeMatchIndex;
  final TransformationController transformationController;
  final double minScale;
  final double maxScale;
  final GestureTapDownCallback onDoubleTapDown;
  final VoidCallback onDoubleTap;

  @override
  State<_ReaderPageCanvas> createState() => _ReaderPageCanvasState();
}

class _ReaderPageCanvasState extends State<_ReaderPageCanvas> {
  late Future<_LoadedPageData> _dataFuture;

  @override
  void initState() {
    super.initState();
    _dataFuture = widget.loadData();
  }

  @override
  void didUpdateWidget(covariant _ReaderPageCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageIndex != widget.pageIndex ||
        oldWidget.reloadGeneration != widget.reloadGeneration) {
      _dataFuture = widget.loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;

    return GestureDetector(
      onDoubleTapDown: widget.onDoubleTapDown,
      onDoubleTap: widget.onDoubleTap,
      child: InteractiveViewer(
        transformationController: widget.transformationController,
        minScale: widget.minScale,
        maxScale: widget.maxScale,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(ScanItTokens.spaceLg),
            child: FutureBuilder<_LoadedPageData>(
              future: _dataFuture,
              builder: (context, snapshot) {
                final aspectRatio =
                    snapshot.data?.size?.aspectRatio ??
                    widget.initialPageSize?.aspectRatio ??
                    (1 / 1.414);

                return AspectRatio(
                  aspectRatio: aspectRatio,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.bgSurface,
                      borderRadius: BorderRadius.circular(
                        ScanItTokens.radiusXs,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: tokens.bgScrim.withValues(alpha: 0.25),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        ScanItTokens.radiusXs,
                      ),
                      child: Builder(
                        builder: (context) {
                          if (snapshot.connectionState ==
                                  ConnectionState.waiting &&
                              !snapshot.hasData) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          final bytes = snapshot.data?.bytes;
                          if (bytes == null || bytes.isEmpty) {
                            return Center(
                              child: Icon(
                                Icons.description_outlined,
                                size: 48,
                                color: tokens.textMuted,
                              ),
                            );
                          }
                          return LayoutBuilder(
                            builder: (context, constraints) {
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.memory(
                                    bytes,
                                    fit: BoxFit.fill,
                                    gaplessPlayback: true,
                                    errorBuilder: (_, _, _) => Center(
                                      child: Icon(
                                        Icons.description_outlined,
                                        size: 48,
                                        color: tokens.textMuted,
                                      ),
                                    ),
                                  ),
                                  for (final match in widget.matches)
                                    for (final box in match.boxes)
                                      Positioned(
                                        left: box.left * constraints.maxWidth,
                                        top: box.top * constraints.maxHeight,
                                        width:
                                            (box.width * constraints.maxWidth)
                                                .clamp(
                                                  2.0,
                                                  constraints.maxWidth,
                                                ),
                                        height:
                                            (box.height * constraints.maxHeight)
                                                .clamp(
                                                  2.0,
                                                  constraints.maxHeight,
                                                ),
                                        child: IgnorePointer(
                                          child: Container(
                                            key: ValueKey(
                                              'highlight_${match.matchIndex}_${box.left}_${box.top}',
                                            ),
                                            decoration: BoxDecoration(
                                              color:
                                                  match.matchIndex ==
                                                      widget.activeMatchIndex
                                                  ? tokens
                                                        .ocrHighlightActiveFill
                                                  : tokens.ocrHighlightFill,
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                              border:
                                                  match.matchIndex ==
                                                      widget.activeMatchIndex
                                                  ? Border.all(
                                                      color:
                                                          tokens.statusWarning,
                                                      width: 1.5,
                                                    )
                                                  : null,
                                            ),
                                          ),
                                        ),
                                      ),
                                ],
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
