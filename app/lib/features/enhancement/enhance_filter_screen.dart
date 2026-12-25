import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/settings_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/resettable_slider.dart';
import '../../l10n/app_localizations.dart';
import 'image_pipeline.dart';

/// Non-destructive enhancement & filter editor running pixel work inside
/// background isolates without mutating [ScanPage.originalRelPath].
class EnhanceFilterScreen extends ConsumerStatefulWidget {
  const EnhanceFilterScreen({
    super.key,
    required this.docId,
    required this.pageId,
    this.libraryRepositoryOverride,
    this.vaultStorageOverride,
    this.onSaved,
    this.useIsolate = true,
  });

  final String docId;
  final String pageId;
  final LibraryRepository? libraryRepositoryOverride;
  final VaultStorage? vaultStorageOverride;
  final void Function(ScanPage updatedPage)? onSaved;
  final bool useIsolate;

  @override
  ConsumerState<EnhanceFilterScreen> createState() =>
      _EnhanceFilterScreenState();
}

class _EnhanceFilterScreenState extends ConsumerState<EnhanceFilterScreen> {
  static const int _previewMaxDim = 1080;
  static const int _presetThumbMaxDim = 160;

  ScanDocument? _document;
  List<ScanPage> _pages = const [];
  ScanPage? _page;
  EnhancementParams _params = const EnhancementParams();
  Uint8List? _originalBytes;
  Uint8List? _previewBytes;
  final Map<FilterPreset, Uint8List> _presetThumbs = {};

  bool _isLoading = true;
  bool _isProcessingPreview = false;
  bool _isSaving = false;
  bool _applyToAll = false;
  bool _comparingOriginal = false;
  String? _errorMessage;
  Timer? _debounceTimer;
  int _previewFileSeq = 0;
  final List<File> _trackedPreviewFiles = [];
  final List<File> _trackedSourceFiles = [];

  LibraryRepository get _library =>
      widget.libraryRepositoryOverride ?? ref.read(libraryRepositoryProvider);
  VaultStorage get _vault =>
      widget.vaultStorageOverride ?? ref.read(vaultStorageProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_loadPage());
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _cleanupPreviewFiles();
    for (final f in _trackedSourceFiles) {
      _safeDeleteFile(f);
    }
    super.dispose();
  }

  void _cleanupPreviewFiles() {
    for (final file in _trackedPreviewFiles) {
      try {
        if (file.existsSync()) {
          file.deleteSync();
        }
      } catch (_) {}
    }
    _trackedPreviewFiles.clear();
  }

  Future<void> _loadPage() async {
    try {
      final doc = await _library.getDocument(widget.docId);
      final pages = await _library.getPagesForDocument(widget.docId);
      if (pages.isEmpty) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorMessage = 'No pages found for document.';
          });
        }
        return;
      }

      final page = pages.firstWhere(
        (p) => p.id == widget.pageId,
        orElse: () => pages.first,
      );

      final origFile = await _vault.resolveFile(page.originalRelPath);
      final origBytes = await origFile.readAsBytes();

      Uint8List? initialPreview;
      if (page.processedRelPath.isNotEmpty) {
        final procFile = await _vault.resolveFile(page.processedRelPath);
        if (procFile.existsSync()) {
          initialPreview = await procFile.readAsBytes();
        }
      }

      if (!mounted) return;
      setState(() {
        _document = doc;
        _pages = pages;
        _page = page;
        _params = page.enhancement;
        _originalBytes = origBytes;
        _previewBytes = initialPreview ?? origBytes;
        _renderedParams = initialPreview != null ? page.enhancement : null;
        _isLoading = false;
      });

      unawaited(_generatePresetThumbnails(page));
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString();
        });
      }
    }
  }

  Future<void> _generatePresetThumbnails(ScanPage page) async {
    String sourcePath;
    try {
      sourcePath = await _ensurePreviewBase(page);
    } catch (_) {
      return;
    }
    for (final preset in FilterPreset.values) {
      if (!mounted) return;
      try {
        final outFile = await _vault.resolveFile(
          _vault.tempRelPath('preset_${page.id}_${preset.name}.jpg'),
        );
        final thumbFile = await _vault.resolveFile(
          _vault.tempRelPath('preset_${page.id}_${preset.name}_t.jpg'),
        );
        if (!mounted) return;
        await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: sourcePath,
            outputPath: outFile.path,
            thumbPath: thumbFile.path,
            params: _toneOf(page.enhancement.copyWith(filter: preset)),
            maxOutputDim: _presetThumbMaxDim,
            jpegQuality: 78,
          ),
          useIsolate: widget.useIsolate,
        );
        if (!mounted) return;
        final bytes = await outFile.readAsBytes();
        if (mounted) {
          setState(() {
            _presetThumbs[preset] = bytes;
          });
        }
      } catch (_) {}
    }
  }

  void _updateParams(EnhancementParams next, {bool immediate = false}) {
    setState(() {
      _params = next;
    });
    _debounceTimer?.cancel();
    // Brightness/contrast/tilt are previewed instantly on screen (see
    // [_livePreviewTransform]); the exact render follows shortly after.
    _debounceTimer = Timer(
      Duration(milliseconds: immediate ? 0 : 250),
      _requestRender,
    );
  }

  /// Geometry-only parameters (crop, rotation, deskew, tilt).
  static EnhancementParams _geometryOf(EnhancementParams p) =>
      EnhancementParams(
        filter: FilterPreset.original,
        brightness: 0,
        contrast: 1,
        rotationQuarterTurns: p.rotationQuarterTurns,
        fineSkewDegrees: p.fineSkewDegrees,
        autoDeskew: p.autoDeskew,
        shadowRemoval: false,
        cropQuad: p.cropQuad,
      );

  /// Tone-only parameters applied on top of the geometry preview base.
  static EnhancementParams _toneOf(EnhancementParams p) => EnhancementParams(
    filter: p.filter,
    brightness: p.brightness,
    contrast: p.contrast,
    rotationQuarterTurns: 0,
    fineSkewDegrees: 0,
    autoDeskew: false,
    shadowRemoval: p.shadowRemoval,
    cropQuad: QuadPoints.fullFrame,
  );

  String? _smallOriginalPath;
  String? _previewBasePath;
  EnhancementParams? _previewBaseGeometry;
  EnhancementParams? _renderedParams;
  Uint8List? _baseBytes;
  double _tonePivot = 128;
  double _previewAspect = 1;
  bool _rendering = false;
  bool _renderDirty = false;

  /// A ~1600px copy of the original, made once, so previews never decode the
  /// full-resolution photo again.
  Future<String> _ensureSmallOriginal(ScanPage page) async {
    final existing = _smallOriginalPath;
    if (existing != null && File(existing).existsSync()) return existing;
    final origFile = await _vault.resolveFile(page.originalRelPath);
    final out = await _vault.resolveFile(
      _vault.tempRelPath('enhance_src_${page.id}.jpg'),
    );
    final thumb = await _vault.resolveFile(
      _vault.tempRelPath('enhance_src_${page.id}_t.jpg'),
    );
    await processPageInIsolate(
      ProcessPageRequest(
        sourcePath: origFile.path,
        outputPath: out.path,
        thumbPath: thumb.path,
        params: const EnhancementParams(
          filter: FilterPreset.original,
          autoDeskew: false,
          shadowRemoval: false,
        ),
        maxOutputDim: 1600,
        jpegQuality: 94,
      ),
      useIsolate: widget.useIsolate,
    );
    _trackedSourceFiles.addAll([out, thumb]);
    return _smallOriginalPath = out.path;
  }

  /// Cropped/deskewed preview base for the current geometry.
  Future<String> _ensurePreviewBase(ScanPage page) async {
    final geometry = _geometryOf(_params);
    final existing = _previewBasePath;
    if (existing != null &&
        _previewBaseGeometry == geometry &&
        File(existing).existsSync()) {
      return existing;
    }
    final src = await _ensureSmallOriginal(page);
    final seq = ++_previewFileSeq;
    final out = await _vault.resolveFile(
      _vault.tempRelPath('enhance_base_${page.id}_$seq.jpg'),
    );
    final thumb = await _vault.resolveFile(
      _vault.tempRelPath('enhance_base_${page.id}_${seq}_t.jpg'),
    );
    await processPageInIsolate(
      ProcessPageRequest(
        sourcePath: src,
        outputPath: out.path,
        thumbPath: thumb.path,
        params: geometry,
        maxOutputDim: _previewMaxDim,
        jpegQuality: 94,
      ),
      useIsolate: widget.useIsolate,
    );
    final old = _previewBasePath;
    if (old != null) _safeDeleteFile(File(old));
    _safeDeleteFile(thumb);
    _trackedSourceFiles.add(out);
    _previewBaseGeometry = geometry;
    final baseBytes = await out.readAsBytes();
    if (mounted) setState(() => _baseBytes = baseBytes);
    return _previewBasePath = out.path;
  }

  void _requestRender() {
    _renderDirty = true;
    if (!_rendering) unawaited(_renderLivePreview());
  }

  /// Renders the newest parameters; if they change mid-render, renders again
  /// as soon as the current one finishes (never discards a finished frame).
  Future<void> _renderLivePreview() async {
    final page = _page;
    if (page == null || !mounted || _rendering) return;
    _rendering = true;
    setState(() => _isProcessingPreview = true);
    try {
      while (_renderDirty && mounted) {
        _renderDirty = false;
        final params = _params;
        final seq = ++_previewFileSeq;
        final previewOut = await _vault.resolveFile(
          _vault.tempRelPath('enhance_preview_${page.id}_$seq.jpg'),
        );
        final previewThumb = await _vault.resolveFile(
          _vault.tempRelPath('enhance_preview_${page.id}_${seq}_t.jpg'),
        );
        try {
          final base = await _ensurePreviewBase(page);
          final result = await processPageInIsolate(
            ProcessPageRequest(
              sourcePath: base,
              outputPath: previewOut.path,
              thumbPath: previewThumb.path,
              params: _toneOf(params),
              maxOutputDim: _previewMaxDim,
              jpegQuality: 86,
            ),
            useIsolate: widget.useIsolate,
          );
          if (!mounted) return;
          final bytes = await previewOut.readAsBytes();
          _cleanupPreviewFiles();
          _trackedPreviewFiles.addAll([previewOut, previewThumb]);
          if (!mounted) return;
          setState(() {
            _previewBytes = bytes;
            _renderedParams = params;
            _tonePivot = result.tonePivot;
            _previewAspect = result.width / result.height;
          });
        } catch (_) {
          _safeDeleteFile(previewOut);
          _safeDeleteFile(previewThumb);
        }
      }
    } finally {
      _rendering = false;
      if (mounted) setState(() => _isProcessingPreview = false);
    }
  }

  /// Instant on-screen approximation of brightness/contrast/tilt changes made
  /// since the last finished render.
  Widget _livePreviewTransform(Widget child) {
    final shown = _renderedParams;
    if (shown == null || _comparingOriginal) return child;
    var out = child;
    final sameOtherwise =
        shown.filter == _params.filter &&
        shown.shadowRemoval == _params.shadowRemoval &&
        shown.rotationQuarterTurns == _params.rotationQuarterTurns &&
        shown.cropQuad == _params.cropQuad &&
        shown.autoDeskew == _params.autoDeskew;
    if (!sameOtherwise) return child;
    final f0 = shown.contrast.clamp(0.5, 2.0);
    final f1 = _params.contrast.clamp(0.5, 2.0);
    final o0 = shown.brightness.clamp(-1.0, 1.0) * 128;
    final o1 = _params.brightness.clamp(-1.0, 1.0) * 128;
    if ((f0 - f1).abs() > 1e-4 || (o0 - o1).abs() > 1e-3) {
      final sc = f1 / f0;
      final off = _tonePivot * (1 - sc) - o0 * sc + o1;
      out = ColorFiltered(
        colorFilter: ColorFilter.matrix([
          sc, 0, 0, 0, off, //
          0, sc, 0, 0, off, //
          0, 0, sc, 0, off, //
          0, 0, 0, 1, 0,
        ]),
        child: out,
      );
    }
    final tilt = _params.fineSkewDegrees - shown.fineSkewDegrees;
    if (tilt.abs() > 0.01) {
      // Same zoom-to-fill as the real render, clipped to the page.
      final rad = tilt * math.pi / 180;
      final aspect = math.max(_previewAspect, 1 / _previewAspect);
      out = ClipRect(
        child: Transform.scale(
          scale: math.cos(rad).abs() + aspect * math.sin(rad).abs(),
          child: Transform.rotate(angle: rad, child: out),
        ),
      );
    }
    return out;
  }

  static void _safeDeleteFile(File? file) {
    if (file == null) return;
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> _saveEnhancements() async {
    final page = _page;
    final doc = _document;
    if (page == null || doc == null || _isSaving) return;

    _debounceTimer?.cancel();
    setState(() => _isSaving = true);

    try {
      final quality = ref.read(appSettingsProvider).defaultQuality;
      final targets = _applyToAll ? _pages : [page];
      ScanPage updatedCurrent = page;

      for (final target in targets) {
        if (target.originalRelPath.isEmpty) continue;
        final isCurrent = target.id == page.id;
        final targetParams = isCurrent
            ? _params
            : target.enhancement.copyWith(
                filter: _params.filter,
                brightness: _params.brightness,
                contrast: _params.contrast,
                autoDeskew: _params.autoDeskew,
                shadowRemoval: _params.shadowRemoval,
              );

        final origFile = await _vault.resolveFile(target.originalRelPath);
        final procFile = await _vault.resolveFile(target.processedRelPath);
        final thumbFile = await _vault.resolveFile(target.thumbnailRelPath);

        final result = await processPageInIsolate(
          ProcessPageRequest(
            sourcePath: origFile.path,
            outputPath: procFile.path,
            thumbPath: thumbFile.path,
            params: targetParams,
            maxOutputDim: quality.maxDim,
            jpegQuality: quality.jpegQuality,
          ),
          useIsolate: widget.useIsolate,
        );

        final updated = target.copyWith(
          width: result.width,
          height: result.height,
          enhancement: targetParams,
        );
        await _library.updatePage(updated);

        if (target.pageIndex == 0 && thumbFile.existsSync()) {
          await _vault.copyFileAtomic(
            thumbFile.path,
            _vault.documentThumbnailRelPath(doc.id),
          );
        }
        if (isCurrent) {
          updatedCurrent = updated;
        }
      }

      if (!mounted) return;
      if (widget.onSaved != null) {
        widget.onSaved!(updatedCurrent);
      } else if (context.canPop()) {
        context.pop(updatedCurrent);
      } else {
        context.go(ScanItRoutes.readerPath(doc.id));
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  String _presetLabel(FilterPreset preset, AppLocalizations l10n) =>
      switch (preset) {
        FilterPreset.original => l10n.filterOriginal,
        FilterPreset.bw => l10n.filterBw,
        FilterPreset.grayscale => l10n.filterGrayscale,
        FilterPreset.color => l10n.filterColor,
        FilterPreset.magic => l10n.filterMagic,
        FilterPreset.whiteboard => 'Whiteboard',
        FilterPreset.noShadow => 'No shadow',
        FilterPreset.vivid => 'Vivid',
        FilterPreset.sharpText => 'Sharp text',
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final pageIdx = (_page?.pageIndex ?? 0) + 1;
    final totalPages = _pages.isEmpty ? 1 : _pages.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _pages.length > 1
              ? 'Enhance ($pageIdx/$totalPages)'
              : l10n.screenEnhanceTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_pages.length > 1)
            Padding(
              padding: const EdgeInsets.only(right: ScanItTokens.spaceXs),
              child: Semantics(
                label: 'Apply to all pages',
                toggled: _applyToAll,
                excludeSemantics: true,
                child: FilterChip(
                  selected: _applyToAll,
                  onSelected: _isSaving
                      ? null
                      : (v) => setState(() => _applyToAll = v),
                  label: const Text('Apply to All'),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
            child: FilledButton(
              onPressed: _isLoading || _isSaving || _page == null
                  ? null
                  : _saveEnhancements,
              child: _isSaving
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: tokens.onBrandPrimary,
                      ),
                    )
                  : Text(l10n.actionSave),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
          ? Center(child: Text(_errorMessage!))
          : Column(
              children: [
                Expanded(child: _buildPreviewCanvas(context, tokens)),
                _buildControlsPanel(context, tokens, l10n),
              ],
            ),
    );
  }

  Widget _buildPreviewCanvas(BuildContext context, ScanItTokens tokens) {
    // Compare against the same cropped page without filters, not the raw
    // photo with its background.
    final activeBytes = _comparingOriginal
        ? (_baseBytes ?? _originalBytes)
        : _previewBytes;

    return Container(
      color: tokens.bgSurfaceSunken,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (activeBytes != null)
            InteractiveViewer(
              minScale: 1.0,
              maxScale: 4.0,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(ScanItTokens.spaceLg),
                  child: _livePreviewTransform(
                    Image.memory(
                      activeBytes,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            ),
          if (_isProcessingPreview)
            Positioned(
              top: ScanItTokens.spaceMd,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceMd,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.bgScrim,
                    borderRadius: BorderRadius.circular(
                      ScanItTokens.radiusFull,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tokens.brandPrimary,
                        ),
                      ),
                      const SizedBox(width: ScanItTokens.spaceSm),
                      const Text(
                        'Enhancing...',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_originalBytes != null)
            Positioned(
              bottom: ScanItTokens.spaceMd,
              right: ScanItTokens.spaceMd,
              child: Semantics(
                label: 'Hold to compare original',
                button: true,
                excludeSemantics: true,
                child: GestureDetector(
                  onTapDown: (_) => setState(() => _comparingOriginal = true),
                  onTapUp: (_) => setState(() => _comparingOriginal = false),
                  onTapCancel: () => setState(() => _comparingOriginal = false),
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: ScanItTokens.minTouchTarget,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: ScanItTokens.spaceMd,
                      vertical: ScanItTokens.spaceSm,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.bgSurface.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(
                        ScanItTokens.radiusFull,
                      ),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.compare,
                          size: 18,
                          color: _comparingOriginal
                              ? tokens.brandPrimary
                              : tokens.textPrimary,
                        ),
                        const SizedBox(width: ScanItTokens.spaceXs),
                        Text(
                          _comparingOriginal ? 'Original' : 'Compare',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildControlsPanel(
    BuildContext context,
    ScanItTokens tokens,
    AppLocalizations l10n,
  ) {
    final presets = [
      FilterPreset.original,
      FilterPreset.bw,
      FilterPreset.grayscale,
      FilterPreset.color,
      FilterPreset.magic,
      FilterPreset.noShadow,
      FilterPreset.sharpText,
      FilterPreset.vivid,
      FilterPreset.whiteboard,
    ];

    return Container(
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        border: Border(top: BorderSide(color: tokens.borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: ScanItTokens.spaceMd),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 88,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceLg,
                  ),
                  itemCount: presets.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: ScanItTokens.spaceMd),
                  itemBuilder: (context, index) {
                    final preset = presets[index];
                    final selected = _params.filter == preset;
                    final label = _presetLabel(preset, l10n);
                    final thumbBytes = _presetThumbs[preset];

                    return Semantics(
                      label: '$label filter',
                      selected: selected,
                      button: true,
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: () => _updateParams(
                          _params.copyWith(filter: preset),
                          immediate: true,
                        ),
                        borderRadius: BorderRadius.circular(
                          ScanItTokens.radiusSm,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              decoration: BoxDecoration(
                                color: tokens.bgSurfaceElevated,
                                borderRadius: BorderRadius.circular(
                                  ScanItTokens.radiusSm,
                                ),
                                border: Border.all(
                                  color: selected
                                      ? tokens.brandPrimary
                                      : tokens.borderSubtle,
                                  width: selected ? 2.5 : 1,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: thumbBytes != null
                                  ? Image.memory(
                                      thumbBytes,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                    )
                                  : Center(
                                      child: Icon(
                                        Icons.auto_awesome_outlined,
                                        size: 20,
                                        color: selected
                                            ? tokens.brandPrimary
                                            : tokens.textMuted,
                                      ),
                                    ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              label,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: selected
                                        ? tokens.brandPrimary
                                        : tokens.textSecondary,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: ScanItTokens.spaceSm),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: ScanItTokens.spaceLg,
                ),
                child: Row(
                  children: [
                    FilterChip(
                      selected: _params.autoDeskew,
                      onSelected: (v) => _updateParams(
                        _params.copyWith(autoDeskew: v),
                        immediate: true,
                      ),
                      avatar: const Icon(Icons.straighten, size: 16),
                      label: const Text('Auto Deskew'),
                    ),
                    const SizedBox(width: ScanItTokens.spaceSm),
                    FilterChip(
                      selected: _params.shadowRemoval,
                      onSelected: (v) => _updateParams(
                        _params.copyWith(shadowRemoval: v),
                        immediate: true,
                      ),
                      avatar: const Icon(Icons.wb_sunny_outlined, size: 16),
                      label: const Text('Shadow Removal'),
                    ),
                    const SizedBox(width: ScanItTokens.spaceSm),
                    Semantics(
                      label: 'Rotate 90 degrees',
                      button: true,
                      excludeSemantics: true,
                      child: ActionChip(
                        onPressed: () => _updateParams(
                          _params.copyWith(
                            rotationQuarterTurns:
                                (_params.rotationQuarterTurns + 1) % 4,
                          ),
                          immediate: true,
                        ),
                        avatar: const Icon(
                          Icons.rotate_90_degrees_cw,
                          size: 16,
                        ),
                        label: const Text('Rotate 90°'),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ScanItTokens.spaceLg,
                ),
                child: Column(
                  children: [
                    _SliderRow(
                      label: 'Brightness',
                      valueText: '${(_params.brightness * 100).round()}%',
                      value: _params.brightness,
                      min: -1.0,
                      max: 1.0,
                      defaultValue: 0,
                      onChanged: (v) =>
                          _updateParams(_params.copyWith(brightness: v)),
                    ),
                    _SliderRow(
                      label: 'Contrast',
                      valueText: '${(_params.contrast * 100).round()}%',
                      value: _params.contrast,
                      min: 0.5,
                      max: 2.0,
                      defaultValue: 1,
                      onChanged: (v) =>
                          _updateParams(_params.copyWith(contrast: v)),
                    ),
                    _SliderRow(
                      label: 'Fine Tilt',
                      valueText:
                          '${_params.fineSkewDegrees.toStringAsFixed(1)}°',
                      value: _params.fineSkewDegrees,
                      min: -15.0,
                      max: 15.0,
                      defaultValue: 0,
                      onChanged: (v) =>
                          _updateParams(_params.copyWith(fineSkewDegrees: v)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.defaultValue,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final double defaultValue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final changed = (value - defaultValue).abs() > 1e-3;
    return ResetOnDoubleTap(
      onReset: () => onChanged(defaultValue),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Semantics(
              label: '$label $valueText',
              slider: true,
              child: ResettableSlider(
                value: value,
                min: min,
                max: max,
                defaultValue: defaultValue,
                onChanged: onChanged,
              ),
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              valueText,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(fontWeight: changed ? FontWeight.w700 : null),
            ),
          ),
        ],
      ),
    );
  }
}
