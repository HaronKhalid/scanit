import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/settings_repository.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../l10n/app_localizations.dart';
import 'batch_review_strip.dart';
import 'camera_lifecycle_controller.dart';
import 'document_importer.dart';

/// Dark-chrome document scanner screen with live auto-edge detection overlay,
/// multi-page batch capture strip, gallery import, and 90s power watchdog.
class ScannerScreen extends ConsumerStatefulWidget {
  const ScannerScreen({
    super.key,
    this.targetDocumentId,
    this.controllerOverride,
    this.importerOverride,
    this.initialQuality,
    this.onClose,
    this.onScanComplete,
  });

  final String? targetDocumentId;
  final CameraLifecycleController? controllerOverride;
  final DocumentImporter? importerOverride;
  final ScanQuality? initialQuality;
  final VoidCallback? onClose;
  final void Function(ScanDocument document, List<ScanPage> pages)?
  onScanComplete;

  @override
  ConsumerState<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends ConsumerState<ScannerScreen> {
  late final CameraLifecycleController _cameraController;
  late final bool _ownsController;
  late ScanQuality _selectedQuality;
  final List<BatchCapturedPage> _batchPages = [];
  final Uuid _uuid = const Uuid();
  bool _isSaving = false;
  bool _showShutterFlash = false;
  int? _selectedBatchIndex;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(appSettingsProvider);
    _selectedQuality = widget.initialQuality ?? settings.defaultQuality;
    _ownsController = widget.controllerOverride == null;
    _cameraController =
        widget.controllerOverride ??
        CameraLifecycleController(
          initialAutoEdgeEnabled: settings.autoEdgeDetect,
        );
    _cameraController.addListener(_onCameraChanged);
    unawaited(_cameraController.initialize());
  }

  void _onCameraChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _cameraController.removeListener(_onCameraChanged);
    if (_ownsController) {
      _cameraController.dispose();
    } else {
      unawaited(
        _cameraController.disposeCamera(reason: CameraReleaseReason.routeExit),
      );
    }
    super.dispose();
  }

  Future<void> _handleClose() async {
    await _cameraController.disposeCamera(
      reason: CameraReleaseReason.routeExit,
    );
    if (!mounted) return;
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go(ScanItRoutes.library);
    }
  }

  Future<void> _handleCapture() async {
    if (_isSaving || _cameraController.isCapturing) return;
    final capturedQuad = _cameraController.autoEdgeEnabled
        ? _cameraController.detectedQuad
        : null;
    final path = await _cameraController.capturePhoto();
    if (path == null || !mounted) return;

    setState(() {
      _showShutterFlash = true;
      _batchPages.add(
        BatchCapturedPage(
          id: _uuid.v4(),
          sourcePath: path,
          detectedQuad: capturedQuad,
          capturedAt: DateTime.now(),
        ),
      );
      _selectedBatchIndex = _batchPages.length - 1;
    });
    Future.delayed(const Duration(milliseconds: 140), () {
      if (mounted) {
        setState(() => _showShutterFlash = false);
      }
    });
  }

  Future<void> _handleGalleryImport() async {
    if (_isSaving) return;
    _cameraController.recordUserActivity();
    setState(() => _isSaving = true);
    try {
      final DocumentImporter importer =
          widget.importerOverride ?? ref.read(documentImporterProvider);
      final docs = await importer.importFromGallery(
        quality: _selectedQuality,
        autoDetectQuad: _cameraController.autoEdgeEnabled,
      );
      if (!mounted || docs.isEmpty) return;
      final doc = docs.first;
      final pages = await ref
          .read(libraryRepositoryProvider)
          .getPagesForDocument(doc.id);
      if (!mounted) return;
      await _finishWithDocument(doc, pages);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _handleFileImport() async {
    if (_isSaving) return;
    _cameraController.recordUserActivity();
    setState(() => _isSaving = true);
    try {
      final DocumentImporter importer =
          widget.importerOverride ?? ref.read(documentImporterProvider);
      final docs = await importer.importFromFiles(
        quality: _selectedQuality,
        autoDetectQuad: _cameraController.autoEdgeEnabled,
      );
      if (!mounted || docs.isEmpty) return;
      final doc = docs.first;
      final pages = await ref
          .read(libraryRepositoryProvider)
          .getPagesForDocument(doc.id);
      if (!mounted) return;
      await _finishWithDocument(doc, pages);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _handleFinishBatch() async {
    if (_isSaving || _batchPages.isEmpty) return;
    setState(() => _isSaving = true);
    // Stop luma stream and release camera immediately to minimize transition lag.
    final disposeFuture = _cameraController.disposeCamera(
      reason: CameraReleaseReason.routeExit,
    );
    try {
      final DocumentImporter importer =
          widget.importerOverride ?? ref.read(documentImporterProvider);
      final targetId = widget.targetDocumentId;
      if (targetId != null) {
        final library = ref.read(libraryRepositoryProvider);
        final existingPages = await library.getPagesForDocument(targetId);
        final existingIds = existingPages.map((p) => p.id).toSet();
        final updatedDoc = await importer.appendPagesToDocument(
          targetId,
          _batchPages,
          quality: _selectedQuality,
        );
        await disposeFuture;
        if (!mounted || updatedDoc == null) return;
        final allPages = await library.getPagesForDocument(updatedDoc.id);
        final newPages = allPages
            .where((p) => !existingIds.contains(p.id))
            .toList(growable: false);
        if (!mounted) return;
        await _finishAppendedPages(updatedDoc, newPages);
        return;
      }

      final doc = await importer.importCapturedBatch(
        _batchPages,
        quality: _selectedQuality,
        deferInitialCropProcessing: true,
      );
      await disposeFuture;
      if (!mounted || doc == null) return;
      final pages = await ref
          .read(libraryRepositoryProvider)
          .getPagesForDocument(doc.id);
      if (!mounted) return;
      await _finishWithDocument(doc, pages);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _finishAppendedPages(
    ScanDocument updatedDoc,
    List<ScanPage> newPages,
  ) async {
    await _cameraController.disposeCamera(
      reason: CameraReleaseReason.routeExit,
    );
    if (!mounted) return;
    if (widget.onScanComplete != null) {
      widget.onScanComplete!(updatedDoc, newPages);
      return;
    }
    if (context.canPop()) {
      context.pop(updatedDoc);
    } else {
      context.go(ScanItRoutes.editorPath(updatedDoc.id));
    }
  }

  Future<void> _finishWithDocument(
    ScanDocument doc,
    List<ScanPage> pages,
  ) async {
    await _cameraController.disposeCamera(
      reason: CameraReleaseReason.routeExit,
    );
    if (!mounted) return;
    if (widget.onScanComplete != null) {
      widget.onScanComplete!(doc, pages);
      return;
    }
    if (doc.sourceType != DocumentSourceType.importedPdf && pages.isNotEmpty) {
      context.go(ScanItRoutes.cropPath(doc.id, pages.first.id));
    } else {
      context.go(ScanItRoutes.readerPath(doc.id));
    }
  }

  void _cycleQuality() {
    _cameraController.recordUserActivity();
    const values = ScanQuality.values;
    final nextIndex = (values.indexOf(_selectedQuality) + 1) % values.length;
    setState(() {
      _selectedQuality = values[nextIndex];
    });
  }

  String _qualityLabel(ScanQuality q) => switch (q) {
    ScanQuality.low => 'Low 1200px',
    ScanQuality.medium => 'Med 1800px',
    ScanQuality.high => 'High 2480px',
    ScanQuality.original => 'Original',
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    const chromeBg = Color(0xFF070B10);
    const activeTeal = Color(0xFF2DD4BF);

    final state = _cameraController.state;
    final quad = _cameraController.autoEdgeEnabled
        ? _cameraController.detectedQuad
        : null;

    return Theme(
      data: Theme.of(context).copyWith(brightness: Brightness.dark),
      child: Scaffold(
        backgroundColor: chromeBg,
        body: SafeArea(
          child: Column(
            children: [
              _ScannerTopBar(
                flashMode: _cameraController.flashMode,
                autoEdgeEnabled: _cameraController.autoEdgeEnabled,
                qualityLabel: _qualityLabel(_selectedQuality),
                activeColor: activeTeal,
                onClose: _handleClose,
                onToggleFlash: () => _cameraController.cycleFlashMode(),
                onToggleEdgeMode: () => _cameraController.setAutoEdgeEnabled(
                  !_cameraController.autoEdgeEnabled,
                ),
                onCycleQuality: _cycleQuality,
                l10n: l10n,
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildViewfinderContent(
                      context,
                      state: state,
                      quad: quad,
                      activeTeal: activeTeal,
                      tokens: tokens,
                      l10n: l10n,
                    ),
                    if (_showShutterFlash)
                      IgnorePointer(
                        child: ColoredBox(
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                      ),
                    if (_isSaving)
                      ColoredBox(
                        color: Colors.black.withValues(alpha: 0.55),
                        child: const Center(
                          child: CircularProgressIndicator(color: activeTeal),
                        ),
                      ),
                  ],
                ),
              ),
              if (_batchPages.isNotEmpty)
                Container(
                  color: chromeBg,
                  padding: const EdgeInsets.only(top: ScanItTokens.spaceSm),
                  child: BatchReviewStrip(
                    pages: _batchPages,
                    selectedIndex: _selectedBatchIndex,
                    onTapPage: (index) {
                      _cameraController.recordUserActivity();
                      setState(() => _selectedBatchIndex = index);
                    },
                    onRemovePage: (index) {
                      _cameraController.recordUserActivity();
                      setState(() {
                        _batchPages.removeAt(index);
                        if (_batchPages.isEmpty) {
                          _selectedBatchIndex = null;
                        } else if ((_selectedBatchIndex ?? 0) >=
                            _batchPages.length) {
                          _selectedBatchIndex = _batchPages.length - 1;
                        }
                      });
                    },
                  ),
                ),
              _ScannerBottomBar(
                activeTeal: activeTeal,
                batchPages: _batchPages,
                isCapturing: _cameraController.isCapturing || _isSaving,
                canCapture: state == CameraLifecycleState.active,
                onImportGallery: _handleGalleryImport,
                onCapture: _handleCapture,
                onFinishBatch: _handleFinishBatch,
                l10n: l10n,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildViewfinderContent(
    BuildContext context, {
    required CameraLifecycleState state,
    required QuadPoints? quad,
    required Color activeTeal,
    required ScanItTokens tokens,
    required AppLocalizations l10n,
  }) {
    if (_cameraController.permissionDenied) {
      return _PermissionDeniedCard(
        icon: Icons.no_photography_outlined,
        title: 'Camera permission is required to scan documents',
        actionLabel: 'Grant Permission',
        onAction: () => _cameraController.resumeFromPause(),
        secondaryLabel: l10n.actionImportFile,
        onSecondaryAction: _handleFileImport,
        accentColor: activeTeal,
      );
    }

    if (state == CameraLifecycleState.initializing ||
        state == CameraLifecycleState.uninitialized ||
        state == CameraLifecycleState.paused) {
      if (state == CameraLifecycleState.paused &&
          _cameraController.errorMessage != null &&
          !_cameraController.isInactivityPaused) {
        return _PermissionDeniedCard(
          icon: Icons.videocam_off_outlined,
          title: _cameraController.errorMessage!,
          actionLabel: 'Retry Camera',
          onAction: () => _cameraController.resumeFromPause(),
          secondaryLabel: l10n.actionImportFile,
          onSecondaryAction: _handleFileImport,
          accentColor: activeTeal,
        );
      }
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: state == CameraLifecycleState.paused
            ? () => _cameraController.resumeFromPause()
            : null,
        child: const Center(
          child: CircularProgressIndicator(color: Color(0xFF2DD4BF)),
        ),
      );
    }

    final isCapturingOrSaving = _cameraController.isCapturing || _isSaving;
    final preview = _cameraController.buildPreview();
    final previewAspectRatio = _cameraController.previewAspectRatio;

    final previewCanvas = LayoutBuilder(
      builder: (context, boxConstraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            final w = boxConstraints.maxWidth;
            final h = boxConstraints.maxHeight;
            if (w > 0 && h > 0) {
              _cameraController.setFocusPoint(
                Offset(
                  details.localPosition.dx / w,
                  details.localPosition.dy / h,
                ),
              );
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              preview ??
                  const ColoredBox(
                    color: Color(0xFF0E1621),
                    child: Center(
                      child: Icon(
                        Icons.camera_alt_outlined,
                        size: 56,
                        color: Colors.white24,
                      ),
                    ),
                  ),
              if (quad != null && !isCapturingOrSaving)
                IgnorePointer(
                  child: CustomPaint(
                    painter: _LiveQuadPainter(
                      quad: quad,
                      strokeColor: activeTeal,
                      fillColor: activeTeal.withValues(alpha: 0.20),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: previewAspectRatio != null && previewAspectRatio > 0
                ? AspectRatio(
                    aspectRatio: previewAspectRatio,
                    child: previewCanvas,
                  )
                : previewCanvas,
          ),
          Positioned(
            top: ScanItTokens.spaceMd,
            left: ScanItTokens.spaceLg,
            right: ScanItTokens.spaceLg,
            child: Center(
              child: _StatusConfidencePill(
                autoEdgeEnabled: _cameraController.autoEdgeEnabled,
                hasQuad: quad != null,
                isLocked: _cameraController.isEdgeLockStable,
                isCapturing: isCapturingOrSaving,
                activeTeal: activeTeal,
                l10n: l10n,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerTopBar extends StatelessWidget {
  const _ScannerTopBar({
    required this.flashMode,
    required this.autoEdgeEnabled,
    required this.qualityLabel,
    required this.activeColor,
    required this.onClose,
    required this.onToggleFlash,
    required this.onToggleEdgeMode,
    required this.onCycleQuality,
    required this.l10n,
  });

  final FlashMode flashMode;
  final bool autoEdgeEnabled;
  final String qualityLabel;
  final Color activeColor;
  final VoidCallback onClose;
  final VoidCallback onToggleFlash;
  final VoidCallback onToggleEdgeMode;
  final VoidCallback onCycleQuality;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final flashIcon = switch (flashMode) {
      FlashMode.auto => Icons.flash_auto,
      FlashMode.torch => Icons.flashlight_on,
      _ => Icons.flash_off,
    };
    final flashLabel = switch (flashMode) {
      FlashMode.auto => 'Flash Auto',
      FlashMode.torch => 'Flash Torch',
      _ => 'Flash Off',
    };

    return Container(
      height: ScanItTokens.appBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: ScanItTokens.spaceSm),
      color: const Color(0xFF070B10),
      child: Row(
        children: [
          Semantics(
            label: 'Close scanner',
            button: true,
            child: IconButton(
              onPressed: onClose,
              tooltip: l10n.actionCancel,
              color: Colors.white,
              constraints: const BoxConstraints(
                minWidth: ScanItTokens.minTouchTarget,
                minHeight: ScanItTokens.minTouchTarget,
              ),
              icon: const Icon(Icons.close),
            ),
          ),
          Semantics(
            label: flashLabel,
            button: true,
            child: IconButton(
              onPressed: onToggleFlash,
              tooltip: flashLabel,
              color: flashMode == FlashMode.off ? Colors.white : activeColor,
              constraints: const BoxConstraints(
                minWidth: ScanItTokens.minTouchTarget,
                minHeight: ScanItTokens.minTouchTarget,
              ),
              icon: Icon(flashIcon),
            ),
          ),
          const SizedBox(width: ScanItTokens.spaceSm),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      label: autoEdgeEnabled
                          ? l10n.scannerAutoEdge
                          : l10n.scannerManual,
                      button: true,
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: onToggleEdgeMode,
                        borderRadius: BorderRadius.circular(
                          ScanItTokens.radiusFull,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: ScanItTokens.minTouchTarget,
                          ),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: ScanItTokens.spaceMd,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: autoEdgeEnabled
                                    ? activeColor.withValues(alpha: 0.18)
                                    : Colors.white12,
                                borderRadius: BorderRadius.circular(
                                  ScanItTokens.radiusFull,
                                ),
                                border: Border.all(
                                  color: autoEdgeEnabled
                                      ? activeColor
                                      : Colors.white24,
                                ),
                              ),
                              child: Text(
                                autoEdgeEnabled
                                    ? l10n.scannerAutoEdge
                                    : l10n.scannerManual,
                                style: TextStyle(
                                  color: autoEdgeEnabled
                                      ? activeColor
                                      : Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: ScanItTokens.spaceSm),
                    Semantics(
                      label: 'Scan quality $qualityLabel',
                      button: true,
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: onCycleQuality,
                        borderRadius: BorderRadius.circular(
                          ScanItTokens.radiusFull,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: ScanItTokens.minTouchTarget,
                          ),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: ScanItTokens.spaceMd,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white12,
                                borderRadius: BorderRadius.circular(
                                  ScanItTokens.radiusFull,
                                ),
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Text(
                                qualityLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerBottomBar extends StatelessWidget {
  const _ScannerBottomBar({
    required this.activeTeal,
    required this.batchPages,
    required this.isCapturing,
    required this.canCapture,
    required this.onImportGallery,
    required this.onCapture,
    required this.onFinishBatch,
    required this.l10n,
  });

  final Color activeTeal;
  final List<BatchCapturedPage> batchPages;
  final bool isCapturing;
  final bool canCapture;
  final VoidCallback onImportGallery;
  final VoidCallback onCapture;
  final VoidCallback onFinishBatch;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 112,
      color: const Color(0xFF070B10),
      padding: const EdgeInsets.symmetric(horizontal: ScanItTokens.spaceXxl),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Semantics(
            label: l10n.actionImportGallery,
            button: true,
            child: IconButton(
              onPressed: onImportGallery,
              tooltip: l10n.actionImportGallery,
              color: Colors.white,
              constraints: const BoxConstraints(
                minWidth: ScanItTokens.minTouchTarget,
                minHeight: ScanItTokens.minTouchTarget,
              ),
              icon: const Icon(Icons.photo_library_outlined, size: 28),
            ),
          ),
          Semantics(
            label: 'Capture document page',
            button: true,
            child: GestureDetector(
              onTap: canCapture && !isCapturing ? onCapture : null,
              child: SizedBox(
                width: ScanItTokens.shutterButtonSize,
                height: ScanItTokens.shutterButtonSize,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: canCapture ? activeTeal : Colors.white30,
                      width: 4,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: canCapture ? Colors.white : Colors.white38,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          _BatchDoneButton(
            count: batchPages.length,
            activeTeal: activeTeal,
            onPressed: batchPages.isNotEmpty && !isCapturing
                ? onFinishBatch
                : null,
          ),
        ],
      ),
    );
  }
}

class _BatchDoneButton extends StatelessWidget {
  const _BatchDoneButton({
    required this.count,
    required this.activeTeal,
    required this.onPressed,
  });

  final int count;
  final Color activeTeal;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: count > 0 ? 'Done scanning $count pages' : 'No pages captured',
      button: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: ScanItTokens.minTouchTarget,
          minHeight: ScanItTokens.minTouchTarget,
        ),
        child: count == 0
            ? const SizedBox(
                width: ScanItTokens.minTouchTarget,
                height: ScanItTokens.minTouchTarget,
              )
            : FilledButton(
                onPressed: onPressed,
                style: FilledButton.styleFrom(
                  backgroundColor: activeTeal,
                  foregroundColor: const Color(0xFF042F2E),
                  padding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceMd,
                  ),
                ),
                child: Text('Done ($count)'),
              ),
      ),
    );
  }
}

class _PermissionDeniedCard extends StatelessWidget {
  const _PermissionDeniedCard({
    required this.icon,
    required this.title,
    required this.actionLabel,
    required this.onAction,
    required this.secondaryLabel,
    required this.onSecondaryAction,
    required this.accentColor,
  });

  final IconData icon;
  final String title;
  final String actionLabel;
  final VoidCallback onAction;
  final String secondaryLabel;
  final VoidCallback onSecondaryAction;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xCC070B10),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(ScanItTokens.spaceXxl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Card(
          color: const Color(0xFF131C26),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusLg),
            side: const BorderSide(color: Color(0xFF273445)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(ScanItTokens.spaceXl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 42, color: accentColor),
                const SizedBox(height: ScanItTokens.spaceMd),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: ScanItTokens.spaceLg),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: onAction,
                    style: FilledButton.styleFrom(
                      backgroundColor: accentColor,
                      foregroundColor: const Color(0xFF042F2E),
                    ),
                    child: Text(actionLabel),
                  ),
                ),
                const SizedBox(height: ScanItTokens.spaceSm),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: onSecondaryAction,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white24),
                    ),
                    child: Text(secondaryLabel),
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

class _StatusConfidencePill extends StatelessWidget {
  const _StatusConfidencePill({
    required this.autoEdgeEnabled,
    required this.hasQuad,
    required this.isLocked,
    required this.isCapturing,
    required this.activeTeal,
    required this.l10n,
  });

  final bool autoEdgeEnabled;
  final bool hasQuad;
  final bool isLocked;
  final bool isCapturing;
  final Color activeTeal;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final String text;
    if (isCapturing) {
      text = 'Capturing...';
    } else if (!autoEdgeEnabled) {
      text = l10n.scannerManual;
    } else if (isLocked) {
      text = 'Document Locked — Hold Steady';
    } else if (hasQuad) {
      text = 'Edges Detected';
    } else {
      text = 'Point camera at document';
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ScanItTokens.spaceMd,
        vertical: 6,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(ScanItTokens.radiusFull),
        border: Border.all(color: isLocked ? activeTeal : Colors.white24),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isLocked ? activeTeal : Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _LiveQuadPainter extends CustomPainter {
  const _LiveQuadPainter({
    required this.quad,
    required this.strokeColor,
    required this.fillColor,
  });

  final QuadPoints quad;
  final Color strokeColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    Offset toOffset(NormPoint p) => Offset(p.x * size.width, p.y * size.height);

    final tl = toOffset(quad.topLeft);
    final tr = toOffset(quad.topRight);
    final br = toOffset(quad.bottomRight);
    final bl = toOffset(quad.bottomLeft);

    final path = Path()
      ..moveTo(tl.dx, tl.dy)
      ..lineTo(tr.dx, tr.dy)
      ..lineTo(br.dx, br.dy)
      ..lineTo(bl.dx, bl.dy)
      ..close();

    canvas.drawPath(path, Paint()..color = fillColor);
    canvas.drawPath(
      path,
      Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_LiveQuadPainter oldDelegate) =>
      oldDelegate.quad != quad || oldDelegate.strokeColor != strokeColor;
}
