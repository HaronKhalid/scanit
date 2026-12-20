import 'dart:async';
import 'dart:io';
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
  int _previewGeneration = 0;
  int _previewFileSeq = 0;
  final List<File> _trackedPreviewFiles = [];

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
    _previewGeneration++;
    _cleanupPreviewFiles();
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
        _isLoading = false;
      });

      unawaited(_generatePresetThumbnails(page, origFile.path));
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString();
        });
      }
    }
  }

  Future<void> _generatePresetThumbnails(
    ScanPage page,
    String sourcePath,
  ) async {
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
            params: page.enhancement.copyWith(
              filter: preset,
              autoDeskew: false,
            ),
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
    if (immediate) {
      unawaited(_renderLivePreview());
    } else {
      _debounceTimer = Timer(
        const Duration(milliseconds: 180),
        () => unawaited(_renderLivePreview()),
      );
    }
  }

  Future<void> _renderLivePreview() async {
    final page = _page;
    if (page == null || !mounted) return;
    final gen = ++_previewGeneration;
    final seq = ++_previewFileSeq;

    setState(() => _isProcessingPreview = true);
    File? previewOut;
    File? previewThumb;
    try {
      final origFile = await _vault.resolveFile(page.originalRelPath);
      previewOut = await _vault.resolveFile(
        _vault.tempRelPath('enhance_preview_${page.id}_$seq.jpg'),
      );
      previewThumb = await _vault.resolveFile(
        _vault.tempRelPath('enhance_preview_${page.id}_${seq}_t.jpg'),
      );
      if (!mounted) return;

      await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: origFile.path,
          outputPath: previewOut.path,
          thumbPath: previewThumb.path,
          params: _params,
          maxOutputDim: _previewMaxDim,
          jpegQuality: 84,
        ),
        useIsolate: widget.useIsolate,
      );

      if (!mounted || gen != _previewGeneration) {
        _safeDeleteFile(previewOut);
        _safeDeleteFile(previewThumb);
        return;
      }
      final bytes = await previewOut.readAsBytes();
      if (!mounted || gen != _previewGeneration) {
        _safeDeleteFile(previewOut);
        _safeDeleteFile(previewThumb);
        return;
      }
      _cleanupPreviewFiles();
      _trackedPreviewFiles.addAll([previewOut, previewThumb]);
      setState(() {
        _previewBytes = bytes;
      });
    } finally {
      if (mounted && gen == _previewGeneration) {
        setState(() => _isProcessingPreview = false);
      }
    }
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
                fineSkewDegrees: _params.fineSkewDegrees,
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
    final activeBytes = _comparingOriginal ? _originalBytes : _previewBytes;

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
                  child: Image.memory(
                    activeBytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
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
                      onChanged: (v) =>
                          _updateParams(_params.copyWith(brightness: v)),
                    ),
                    _SliderRow(
                      label: 'Contrast',
                      valueText: '${(_params.contrast * 100).round()}%',
                      value: _params.contrast,
                      min: 0.5,
                      max: 2.0,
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
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(
          child: Semantics(
            label: '$label $valueText',
            slider: true,
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ],
    );
  }
}
