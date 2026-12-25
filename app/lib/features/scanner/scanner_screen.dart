import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/settings_repository.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../../l10n/app_localizations.dart';
import 'batch_review_strip.dart';
import 'camera_lifecycle_controller.dart';
import 'document_importer.dart';
import 'scan_modes.dart';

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
    this.initialMode,
  });

  /// Capture mode; when null it is read from the `?mode=` query parameter.
  final ScanMode? initialMode;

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
  ScanMode _mode = ScanMode.document;
  bool _modeResolved = false;
  bool _qrSheetOpen = false;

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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_modeResolved) return;
    _modeResolved = true;
    var mode = widget.initialMode;
    if (mode == null) {
      try {
        mode = ScanMode.fromName(
          GoRouterState.of(context).uri.queryParameters['mode'],
        );
      } catch (_) {
        mode = ScanMode.document;
      }
    }
    if (mode != ScanMode.document) unawaited(_setMode(mode));
  }

  Future<void> _setMode(ScanMode mode) async {
    if (_batchPages.isNotEmpty && mode != _mode) {
      _toast('Finish or remove the captured pages before switching mode.');
      return;
    }
    _cameraController.recordUserActivity();
    setState(() => _mode = mode);
    if (mode == ScanMode.qr) {
      await _cameraController.setAutoEdgeEnabled(false);
      await _cameraController.setFrameTap(_onQrFrame);
    } else {
      await _cameraController.setFrameTap(null);
      final autoEdge = ref.read(appSettingsProvider).autoEdgeDetect;
      await _cameraController.setAutoEdgeEnabled(
        mode.usesEdgeDetection && autoEdge,
      );
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _onQrFrame(CameraFrameData frame) {
    if (_qrSheetOpen || !mounted) return;
    _cameraController.frameTapBusy = true;
    unawaited(() async {
      String? text;
      try {
        text = await decodeQrLumaInBackground(
          frame.lumaBytes,
          frame.width,
          frame.height,
          frame.rowStride,
        );
      } catch (_) {
        text = null;
      } finally {
        _cameraController.frameTapBusy = false;
      }
      if (text != null && text.isNotEmpty && mounted) {
        await _showQrResult(text);
      }
    }());
  }

  Future<void> _decodeQrFromPath(String path) async {
    setState(() => _isSaving = true);
    String? text;
    try {
      text = await decodeQrFileInBackground(path);
    } catch (_) {
      text = null;
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      _toast('No QR code found. Hold steady with the code inside the frame.');
      return;
    }
    await _showQrResult(text);
  }

  Future<void> _showQrResult(String text) async {
    if (_qrSheetOpen || !mounted) return;
    _qrSheetOpen = true;
    unawaited(HapticFeedback.mediumImpact());
    try {
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        builder: (sheetContext) => QrResultSheet(text: text),
      );
    } finally {
      _qrSheetOpen = false;
      _cameraController.recordUserActivity();
    }
  }

  Future<void> _handleQrGallery() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    await _decodeQrFromPath(picked.path);
  }

  /// Applies the current mode to the captured batch (compose ID card or
  /// passport sheet, split book spreads) before import.
  Future<List<BatchCapturedPage>> _pagesForMode() async {
    final now = DateTime.now();
    BatchCapturedPage page(String path) =>
        BatchCapturedPage(id: _uuid.v4(), sourcePath: path, capturedAt: now);
    switch (_mode) {
      case ScanMode.idCard:
        final composed = await composeIdCardFiles(
          _batchPages[0].sourcePath,
          _batchPages[_batchPages.length > 1 ? 1 : 0].sourcePath,
        );
        return [page(composed)];
      case ScanMode.passport:
        return [page(await composePassportFile(_batchPages.first.sourcePath))];
      case ScanMode.book:
        final out = <BatchCapturedPage>[];
        for (final p in _batchPages) {
          for (final half in await splitBookFile(p.sourcePath)) {
            out.add(page(half));
          }
        }
        return out;
      case ScanMode.document:
      case ScanMode.whiteboard:
      case ScanMode.qr:
        return List.of(_batchPages);
    }
  }

  String? _titleForMode() {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${now.year}-${two(now.month)}-${two(now.day)}';
    return switch (_mode) {
      ScanMode.document || ScanMode.qr => null,
      ScanMode.idCard => 'ID card $date',
      ScanMode.passport => 'Passport photos $date',
      ScanMode.book => 'Book pages $date',
      ScanMode.whiteboard => 'Whiteboard $date',
    };
  }

  String get _currentHint {
    if (_mode == ScanMode.idCard && _batchPages.length == 1) {
      return 'Now flip the card and capture the BACK';
    }
    return _mode.hint;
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
    final capturedQuad =
        _cameraController.autoEdgeEnabled && _mode.guideAspect == null
        ? _cameraController.detectedQuad
        : null;
    final path = await _cameraController.capturePhoto();
    if (path == null || !mounted) return;
    if (_mode == ScanMode.qr) {
      await _decodeQrFromPath(path);
      return;
    }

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
    final setSize = _mode.shotsPerSet;
    if (setSize != null && _batchPages.length >= setSize) {
      await _handleFinishBatch();
    }
  }

  Future<void> _handleGalleryImport() async {
    if (_mode == ScanMode.qr) return _handleQrGallery();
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
      final batch = await _pagesForMode();
      final targetId = widget.targetDocumentId;
      if (targetId != null) {
        final library = ref.read(libraryRepositoryProvider);
        final existingPages = await library.getPagesForDocument(targetId);
        final existingIds = existingPages.map((p) => p.id).toSet();
        final updatedDoc = await importer.appendPagesToDocument(
          targetId,
          batch,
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
        batch,
        title: _titleForMode(),
        quality: _selectedQuality,
        defaultFilter: _mode.defaultFilter,
        deferInitialCropProcessing: true,
        // Composed ID card / passport sheets and split book pages are
        // already cropped.
        detectMissingQuads:
            _mode == ScanMode.document || _mode == ScanMode.whiteboard,
      );
      await disposeFuture;
      if (!mounted || doc == null) return;
      final pages = await ref
          .read(libraryRepositoryProvider)
          .getPagesForDocument(doc.id);
      if (!mounted) return;
      await _finishWithDocument(doc, pages);
    } catch (e) {
      if (mounted) _toast('Could not save the scan: $e');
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
    const chromeBg = ScanItTokens.night;
    const activeTeal = ScanItTokens.scanOrange;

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
              _ModeStrip(
                selected: _mode,
                enabled: !_isSaving,
                onSelected: (m) => unawaited(_setMode(m)),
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
          child: CircularProgressIndicator(color: ScanItTokens.scanOrange),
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
              if (_mode.guideAspect != null)
                IgnorePointer(
                  child: CustomPaint(
                    painter: _GuidePainter(
                      aspect: _mode.guideAspect!,
                      widthFraction: _mode.guideWidthFraction,
                      color: activeTeal,
                      oval: _mode == ScanMode.passport,
                    ),
                  ),
                ),
              if (quad != null &&
                  !isCapturingOrSaving &&
                  _mode.usesEdgeDetection)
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
          if (_mode != ScanMode.document)
            Positioned(
              bottom: ScanItTokens.spaceMd,
              left: ScanItTokens.spaceLg,
              right: ScanItTokens.spaceLg,
              child: Center(
                child: Container(
                  key: const ValueKey('scan-mode-hint'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _currentHint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ),
          if (_mode.usesEdgeDetection)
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
      color: ScanItTokens.night,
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

/// Horizontal list of capture modes under the viewfinder.
class _ModeStrip extends StatelessWidget {
  const _ModeStrip({
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });

  final ScanMode selected;
  final bool enabled;
  final ValueChanged<ScanMode> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ScanItTokens.night,
      height: 44,
      child: ListView(
        key: const ValueKey('scan-mode-strip'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final m in ScanMode.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Semantics(
                selected: m == selected,
                button: true,
                child: InkWell(
                  key: ValueKey('scan-mode-${m.name}'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: enabled ? () => onSelected(m) : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: m == selected
                          ? ScanItTokens.scanOrange
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StrokeIcon(
                          m.icon,
                          size: 16,
                          color: m == selected ? Colors.white : Colors.white70,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          m.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: m == selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: m == selected
                                ? Colors.white
                                : Colors.white70,
                          ),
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
}

/// Dims everything outside the capture guide and outlines it.
class _GuidePainter extends CustomPainter {
  _GuidePainter({
    required this.aspect,
    required this.widthFraction,
    required this.color,
    this.oval = false,
  });

  final double aspect;
  final double widthFraction;
  final Color color;
  final bool oval;

  @override
  void paint(Canvas canvas, Size size) {
    final r = guideRect(
      size.width.round(),
      size.height.round(),
      aspect,
      widthFraction,
    );
    final rect = Rect.fromLTWH(
      r.x.toDouble(),
      r.y.toDouble(),
      r.w.toDouble(),
      r.h.toDouble(),
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(rrect);
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = color,
    );
    if (oval) {
      final face = Rect.fromCenter(
        center: Offset(rect.center.dx, rect.top + rect.height * 0.42),
        width: rect.width * 0.62,
        height: rect.height * 0.58,
      );
      canvas.drawOval(
        face,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white70,
      );
    }
  }

  @override
  bool shouldRepaint(_GuidePainter old) =>
      old.aspect != aspect ||
      old.widthFraction != widthFraction ||
      old.color != color ||
      old.oval != oval;
}

/// Result of a QR scan: text with copy and share actions. No browser is
/// opened – ScanIt stays fully offline.
class QrResultSheet extends StatelessWidget {
  const QrResultSheet({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final link = isWebLink(text);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            link ? 'Link found' : 'QR code',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Container(
            constraints: const BoxConstraints(maxHeight: 220),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: tokens.bgSurfaceSunken,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                text,
                key: const ValueKey('qr-result-text'),
                style: TextStyle(
                  color: link ? tokens.brandPrimary : tokens.textPrimary,
                ),
              ),
            ),
          ),
          if (link) ...[
            const SizedBox(height: 8),
            Text(
              'ScanIt works offline, so links are not opened. Copy it into '
              'your browser if you trust it.',
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('Copied')));
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(link ? 'Copy link' : 'Copy'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () =>
                      SharePlus.instance.share(ShareParams(text: text)),
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text('Share'),
                ),
              ),
            ],
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Scan another'),
          ),
        ],
      ),
    );
  }
}
