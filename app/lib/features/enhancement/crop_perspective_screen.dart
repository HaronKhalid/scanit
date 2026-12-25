import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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

/// Interactive 4-corner quadrilateral crop & perspective correction screen
/// with a 96dp circular 2.5x loupe magnifier.
class CropPerspectiveScreen extends ConsumerStatefulWidget {
  const CropPerspectiveScreen({
    super.key,
    required this.docId,
    required this.pageId,
    this.libraryRepositoryOverride,
    this.vaultStorageOverride,
    this.onCropApplied,
    this.useIsolate = true,
  });

  final String docId;
  final String pageId;
  final LibraryRepository? libraryRepositoryOverride;
  final VaultStorage? vaultStorageOverride;
  final void Function(ScanPage updatedPage)? onCropApplied;
  final bool useIsolate;

  @override
  ConsumerState<CropPerspectiveScreen> createState() =>
      _CropPerspectiveScreenState();
}

class _CropPerspectiveScreenState extends ConsumerState<CropPerspectiveScreen> {
  ScanDocument? _document;
  List<ScanPage> _pages = const [];
  ScanPage? _page;
  Uint8List? _originalBytes;
  Size? _imageNaturalSize;

  QuadPoints _quad = QuadPoints.fullFrame;
  int _rotationQuarterTurns = 0;
  int? _activeCornerIndex;
  Offset? _activeDragCanvasPos;
  bool _isLoading = true;
  bool _isApplying = false;
  bool _isDetecting = false;
  String? _errorMessage;

  LibraryRepository get _library =>
      widget.libraryRepositoryOverride ?? ref.read(libraryRepositoryProvider);
  VaultStorage get _vault =>
      widget.vaultStorageOverride ?? ref.read(vaultStorageProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_loadPage());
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

      final relPath = page.originalRelPath.isNotEmpty
          ? page.originalRelPath
          : page.processedRelPath;
      final file = await _vault.resolveFile(relPath);
      final bytes = await file.readAsBytes();
      final decodedSize = await _decodeImageSize(bytes);

      if (!mounted) return;
      setState(() {
        _document = doc;
        _pages = pages;
        _page = page;
        _originalBytes = bytes;
        _imageNaturalSize = decodedSize;
        _quad = page.enhancement.cropQuad;
        _rotationQuarterTurns = page.enhancement.rotationQuarterTurns % 4;
        _isLoading = false;
      });
      // No outline yet: find the page automatically.
      if (page.enhancement.cropQuad == QuadPoints.fullFrame) {
        unawaited(_autoDetectQuad(silent: true));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString();
        });
      }
    }
  }

  static Future<Size> _decodeImageSize(Uint8List bytes) async {
    final completer = Completer<Size>();
    ui.decodeImageFromList(bytes, (ui.Image image) {
      completer.complete(Size(image.width.toDouble(), image.height.toDouble()));
      image.dispose();
    });
    return completer.future;
  }

  Size _orientedImageSize() {
    final raw = _imageNaturalSize ?? const Size(1000, 1400);
    return _rotationQuarterTurns.isOdd ? Size(raw.height, raw.width) : raw;
  }

  Rect _computeImageRect(Size canvasSize) {
    const padding = 24.0;
    final availW = math.max(1.0, canvasSize.width - padding * 2);
    final availH = math.max(1.0, canvasSize.height - padding * 2);
    final imgSize = _orientedImageSize();
    final scale = math.min(availW / imgSize.width, availH / imgSize.height);
    final drawW = imgSize.width * scale;
    final drawH = imgSize.height * scale;
    final left = (canvasSize.width - drawW) * 0.5;
    final top = (canvasSize.height - drawH) * 0.5;
    return Rect.fromLTWH(left, top, drawW, drawH);
  }

  Future<void> _autoDetectQuad({bool silent = false}) async {
    final bytes = _originalBytes;
    if (bytes == null || _isDetecting) return;
    setState(() => _isDetecting = true);
    try {
      final detected = await detectDocumentQuad(
        bytes,
        useIsolate: widget.useIsolate,
      );
      if (!mounted) return;
      if (detected != null) {
        setState(() {
          _quad = _rotateQuadClockwise(detected, _rotationQuarterTurns);
        });
      } else if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No clear document borders detected.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isDetecting = false);
      }
    }
  }

  void _resetFullFrame() {
    setState(() {
      _quad = QuadPoints.fullFrame;
    });
  }

  void _rotate90() {
    setState(() {
      _rotationQuarterTurns = (_rotationQuarterTurns + 1) % 4;
      _quad = _rotateQuadClockwise(_quad, 1);
    });
  }

  static QuadPoints _rotateQuadClockwise(QuadPoints quad, int quarterTurns) {
    var current = quad;
    final turns = quarterTurns % 4;
    NormPoint rot90(NormPoint p) => NormPoint(1.0 - p.y, p.x);
    for (var i = 0; i < turns; i++) {
      current = QuadPoints(
        topLeft: rot90(current.bottomLeft),
        topRight: rot90(current.topLeft),
        bottomRight: rot90(current.topRight),
        bottomLeft: rot90(current.bottomRight),
      );
    }
    return current;
  }

  void _updateCorner(int index, Offset canvasPos, Rect imageRect) {
    final nx = ((canvasPos.dx - imageRect.left) / imageRect.width).clamp(
      0.0,
      1.0,
    );
    final ny = ((canvasPos.dy - imageRect.top) / imageRect.height).clamp(
      0.0,
      1.0,
    );
    final nextPoint = NormPoint(nx, ny);
    setState(() {
      _activeCornerIndex = index;
      _activeDragCanvasPos = Offset(
        imageRect.left + nx * imageRect.width,
        imageRect.top + ny * imageRect.height,
      );
      _quad = switch (index) {
        0 => _quad.copyWith(topLeft: nextPoint),
        1 => _quad.copyWith(topRight: nextPoint),
        2 => _quad.copyWith(bottomRight: nextPoint),
        _ => _quad.copyWith(bottomLeft: nextPoint),
      };
    });
  }

  Future<void> _applyCrop() async {
    final page = _page;
    final doc = _document;
    if (page == null || doc == null || _isApplying) return;

    setState(() => _isApplying = true);
    try {
      final quality = ref.read(appSettingsProvider).defaultQuality;
      final origFile = await _vault.resolveFile(page.originalRelPath);
      final procFile = await _vault.resolveFile(page.processedRelPath);
      final thumbFile = await _vault.resolveFile(page.thumbnailRelPath);

      final updatedParams = page.enhancement.copyWith(
        cropQuad: _quad,
        rotationQuarterTurns: _rotationQuarterTurns,
      );

      final result = await processPageInIsolate(
        ProcessPageRequest(
          sourcePath: origFile.path,
          outputPath: procFile.path,
          thumbPath: thumbFile.path,
          params: updatedParams,
          maxOutputDim: quality.maxDim,
          jpegQuality: quality.jpegQuality,
        ),
        useIsolate: widget.useIsolate,
      );

      final updatedPage = page.copyWith(
        width: result.width,
        height: result.height,
        enhancement: updatedParams,
      );
      await _library.updatePage(updatedPage);

      if (page.pageIndex == 0 && thumbFile.existsSync()) {
        await _vault.copyFileAtomic(
          thumbFile.path,
          _vault.documentThumbnailRelPath(doc.id),
        );
      }

      if (!mounted) return;
      if (widget.onCropApplied != null) {
        widget.onCropApplied!(updatedPage);
      } else {
        context.go(ScanItRoutes.enhancePath(doc.id, updatedPage.id));
      }
    } finally {
      if (mounted) {
        setState(() => _isApplying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final pageNumber = (_page?.pageIndex ?? 0) + 1;
    final totalPages = _pages.isEmpty ? 1 : _pages.length;

    return Scaffold(
      backgroundColor: const Color(0xFF0B1118),
      appBar: AppBar(
        backgroundColor: const Color(0xFF131C26),
        foregroundColor: Colors.white,
        title: Text(
          _pages.length > 1
              ? 'Crop Page $pageNumber of $totalPages'
              : l10n.screenCropTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton.icon(
            onPressed: _isDetecting || _isApplying ? null : _autoDetectQuad,
            icon: _isDetecting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF2DD4BF),
                    ),
                  )
                : const Icon(
                    Icons.auto_fix_high_outlined,
                    color: Color(0xFF2DD4BF),
                  ),
            label: const Text(
              'Auto Detect',
              style: TextStyle(color: Color(0xFF2DD4BF)),
            ),
          ),
        ],
      ),
      body: _buildBody(context, tokens, l10n),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: const Color(0xFF131C26),
          padding: const EdgeInsets.symmetric(
            horizontal: ScanItTokens.spaceMd,
            vertical: ScanItTokens.spaceMd,
          ),
          child: Wrap(
            spacing: ScanItTokens.spaceSm,
            runSpacing: ScanItTokens.spaceSm,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: _isApplying ? null : _resetFullFrame,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white24),
                      padding: const EdgeInsets.symmetric(
                        horizontal: ScanItTokens.spaceMd,
                      ),
                      minimumSize: const Size(
                        ScanItTokens.minTouchTarget,
                        ScanItTokens.minTouchTarget,
                      ),
                    ),
                    child: const Text('Full Frame'),
                  ),
                  const SizedBox(width: ScanItTokens.spaceSm),
                  Semantics(
                    label: 'Rotate 90 degrees',
                    button: true,
                    excludeSemantics: true,
                    child: OutlinedButton.icon(
                      onPressed: _isApplying ? null : _rotate90,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white24),
                        padding: const EdgeInsets.symmetric(
                          horizontal: ScanItTokens.spaceMd,
                        ),
                        minimumSize: const Size(
                          ScanItTokens.minTouchTarget,
                          ScanItTokens.minTouchTarget,
                        ),
                      ),
                      icon: const Icon(Icons.rotate_90_degrees_cw, size: 18),
                      label: const Text('Rotate'),
                    ),
                  ),
                ],
              ),
              FilledButton.icon(
                onPressed: _isLoading || _isApplying || _page == null
                    ? null
                    : _applyCrop,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF2DD4BF),
                  foregroundColor: const Color(0xFF042F2E),
                  padding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceMd,
                  ),
                  minimumSize: const Size(
                    ScanItTokens.minTouchTarget,
                    ScanItTokens.minTouchTarget,
                  ),
                ),
                icon: _isApplying
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF042F2E),
                        ),
                      )
                    : const Icon(Icons.check),
                label: const Text('Apply Crop'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ScanItTokens tokens,
    AppLocalizations l10n,
  ) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF2DD4BF)),
      );
    }
    if (_errorMessage != null || _originalBytes == null) {
      return Center(
        child: Text(
          _errorMessage ?? 'Unable to load page image.',
          style: const TextStyle(color: Colors.white70),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
        final imageRect = _computeImageRect(canvasSize);
        final corners = _quad.corners
            .map(
              (c) => Offset(
                imageRect.left + c.x * imageRect.width,
                imageRect.top + c.y * imageRect.height,
              ),
            )
            .toList(growable: false);

        const cornerLabels = [
          'Top-left crop handle',
          'Top-right crop handle',
          'Bottom-right crop handle',
          'Bottom-left crop handle',
        ];

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: imageRect,
              child: RotatedBox(
                quarterTurns: _rotationQuarterTurns,
                child: Image.memory(
                  _originalBytes!,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                ),
              ),
            ),
            IgnorePointer(
              child: CustomPaint(
                painter: _CropOverlayPainter(
                  corners: corners,
                  scrimColor: Colors.black.withValues(alpha: 0.55),
                  strokeColor: const Color(0xFF2DD4BF),
                ),
              ),
            ),
            for (var i = 0; i < 4; i++)
              Positioned(
                left: corners[i].dx - ScanItTokens.cropHandleHitTarget * 0.5,
                top: corners[i].dy - ScanItTokens.cropHandleHitTarget * 0.5,
                width: ScanItTokens.cropHandleHitTarget,
                height: ScanItTokens.cropHandleHitTarget,
                child: Semantics(
                  label: cornerLabels[i],
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (details) {
                      setState(() {
                        _activeCornerIndex = i;
                        _activeDragCanvasPos = corners[i];
                      });
                    },
                    onPanUpdate: (details) {
                      final current = _activeDragCanvasPos ?? corners[i];
                      _updateCorner(i, current + details.delta, imageRect);
                    },
                    onPanEnd: (_) {
                      setState(() {
                        _activeCornerIndex = null;
                        _activeDragCanvasPos = null;
                      });
                    },
                    onPanCancel: () {
                      setState(() {
                        _activeCornerIndex = null;
                        _activeDragCanvasPos = null;
                      });
                    },
                    child: Center(
                      child: Container(
                        width: ScanItTokens.cropHandleVisual,
                        height: ScanItTokens.cropHandleVisual,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _activeCornerIndex == i
                              ? const Color(0xFF2DD4BF)
                              : Colors.white,
                          border: Border.all(
                            color: const Color(0xFF042F2E),
                            width: 2.5,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Colors.black45,
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_activeCornerIndex != null && _activeDragCanvasPos != null)
              _buildLoupeMagnifier(
                canvasSize: canvasSize,
                imageRect: imageRect,
                cornerNorm: _quad.corners[_activeCornerIndex!],
                fingerPos: _activeDragCanvasPos!,
              ),
          ],
        );
      },
    );
  }

  Widget _buildLoupeMagnifier({
    required Size canvasSize,
    required Rect imageRect,
    required NormPoint cornerNorm,
    required Offset fingerPos,
  }) {
    const loupeSize = 96.0;
    const loupeRadius = loupeSize * 0.5;
    const verticalOffset = 64.0;
    const zoom = 2.5;

    final left = (fingerPos.dx - loupeRadius)
        .clamp(8.0, math.max(8.0, canvasSize.width - loupeSize - 8.0))
        .toDouble();
    final preferredTop = fingerPos.dy - verticalOffset - loupeSize;
    final top = preferredTop >= 8.0
        ? preferredTop
        : math.min(canvasSize.height - loupeSize - 8.0, fingerPos.dy + 40.0);

    final zoomedW = imageRect.width * zoom;
    final zoomedH = imageRect.height * zoom;
    final imgLeft = loupeRadius - cornerNorm.x * zoomedW;
    final imgTop = loupeRadius - cornerNorm.y * zoomedH;

    return Positioned(
      left: left,
      top: top,
      width: loupeSize,
      height: loupeSize,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black,
            border: Border.all(color: const Color(0xFF2DD4BF), width: 2.5),
            boxShadow: const [
              BoxShadow(
                color: Colors.black54,
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: ClipOval(
            child: Stack(
              children: [
                Positioned(
                  left: imgLeft,
                  top: imgTop,
                  width: zoomedW,
                  height: zoomedH,
                  child: RotatedBox(
                    quarterTurns: _rotationQuarterTurns,
                    child: Image.memory(
                      _originalBytes!,
                      fit: BoxFit.fill,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
                const Positioned.fill(
                  child: CustomPaint(painter: _LoupeCrosshairPainter()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({
    required this.corners,
    required this.scrimColor,
    required this.strokeColor,
  });

  final List<Offset> corners;
  final Color scrimColor;
  final Color strokeColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (corners.length != 4) return;
    final quadPath = Path()
      ..moveTo(corners[0].dx, corners[0].dy)
      ..lineTo(corners[1].dx, corners[1].dy)
      ..lineTo(corners[2].dx, corners[2].dy)
      ..lineTo(corners[3].dx, corners[3].dy)
      ..close();

    final outerPath = Path()
      ..addRect(Offset.zero & size)
      ..addPath(quadPath, Offset.zero)
      ..fillType = PathFillType.evenOdd;

    canvas.drawPath(outerPath, Paint()..color = scrimColor);
    canvas.drawPath(
      quadPath,
      Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CropOverlayPainter oldDelegate) =>
      oldDelegate.corners != corners ||
      oldDelegate.scrimColor != scrimColor ||
      oldDelegate.strokeColor != strokeColor;
}

class _LoupeCrosshairPainter extends CustomPainter {
  const _LoupeCrosshairPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final paint = Paint()
      ..color = const Color(0xFF2DD4BF)
      ..strokeWidth = 1.5;

    canvas.drawLine(
      Offset(center.dx - 14, center.dy),
      Offset(center.dx + 14, center.dy),
      paint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - 14),
      Offset(center.dx, center.dy + 14),
      paint,
    );
    canvas.drawCircle(center, 3, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
