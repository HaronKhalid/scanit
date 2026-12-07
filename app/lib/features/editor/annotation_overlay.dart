import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../../core/theme/scanit_tokens.dart';
import 'pdf_manipulation_service.dart';

/// Active interaction mode on [AnnotationOverlay].
enum EditorAnnotationTool {
  select,
  highlight,
  ink,
  text,
  shapeRect,
  shapeArrow,
  signature,
}

/// Interactive normalized `[0..1]` overlay rendering and editing all five
/// [PageAnnotation] types (`HighlightAnnotation`, `InkAnnotation`,
/// `TextAnnotation`, `ShapeAnnotation`, `SignatureAnnotation`).
class AnnotationOverlay extends StatefulWidget {
  const AnnotationOverlay({
    super.key,
    required this.annotations,
    required this.activeTool,
    required this.activeColorHex,
    required this.strokeWidth,
    required this.fontSize,
    required this.signaturePngs,
    required this.onAnnotationsChanged,
    this.selectedAnnotationId,
    this.onSelectedAnnotationChanged,
    this.onPlaceSignatureAt,
    this.nextId,
  });

  final List<PageAnnotation> annotations;
  final EditorAnnotationTool activeTool;
  final int activeColorHex;
  final double strokeWidth;
  final double fontSize;
  final Map<String, Uint8List> signaturePngs;
  final ValueChanged<List<PageAnnotation>> onAnnotationsChanged;
  final String? selectedAnnotationId;
  final ValueChanged<String?>? onSelectedAnnotationChanged;
  final ValueChanged<NormPoint>? onPlaceSignatureAt;
  final String Function()? nextId;

  @override
  State<AnnotationOverlay> createState() => _AnnotationOverlayState();
}

class _AnnotationOverlayState extends State<AnnotationOverlay> {
  final List<NormPoint> _activeInkPoints = [];
  NormPoint? _dragStart;
  NormPoint? _dragCurrent;

  int _fallbackIdCounter = 0;

  String _allocateId() {
    if (widget.nextId != null) return widget.nextId!();
    _fallbackIdCounter++;
    return 'ann_${DateTime.now().microsecondsSinceEpoch}_$_fallbackIdCounter';
  }

  NormPoint _toNorm(Offset local, Size size) {
    final w = size.width <= 0 ? 1.0 : size.width;
    final h = size.height <= 0 ? 1.0 : size.height;
    return NormPoint(
      (local.dx / w).clamp(0.0, 1.0),
      (local.dy / h).clamp(0.0, 1.0),
    );
  }

  NormRect _rectFromPoints(NormPoint a, NormPoint b) {
    return NormRect(
      left: math.min(a.x, b.x),
      top: math.min(a.y, b.y),
      right: math.max(a.x, b.x),
      bottom: math.max(a.y, b.y),
    );
  }

  void _select(String? id) {
    widget.onSelectedAnnotationChanged?.call(id);
  }

  void _updateAnnotation(PageAnnotation updated) {
    final next = [
      for (final a in widget.annotations)
        if (a.id == updated.id) updated else a,
    ];
    widget.onAnnotationsChanged(next);
  }

  void _deleteAnnotation(String id) {
    final next = [
      for (final a in widget.annotations)
        if (a.id != id) a,
    ];
    if (widget.selectedAnnotationId == id) {
      _select(null);
    }
    widget.onAnnotationsChanged(next);
  }

  Future<void> _openTextDialog({
    required NormPoint normPos,
    TextAnnotation? existing,
  }) async {
    final controller = TextEditingController(text: existing?.text ?? '');
    var isRtl =
        existing?.isRtl ??
        PdfManipulationService.containsArabicOrUrdu(controller.text);
    var textSize = existing?.fontSize ?? widget.fontSize;

    final result = await showDialog<({String text, bool isRtl, double size})>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final tokens = ctx.scanItTokens;
            return AlertDialog(
              title: Text(existing == null ? 'Add Text' : 'Edit Text'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: controller,
                      autofocus: true,
                      maxLines: 3,
                      textDirection: isRtl
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: isRtl ? 'Noto Naskh Arabic' : 'Inter',
                        fontSize: 16,
                      ),
                      decoration: InputDecoration(
                        hintText: isRtl
                            ? 'یہاں اردو یا انگریزی لکھیں...'
                            : 'Enter note or label...',
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (val) {
                        if (PdfManipulationService.containsArabicOrUrdu(val) &&
                            !isRtl) {
                          setDialogState(() => isRtl = true);
                        }
                      },
                    ),
                    const SizedBox(height: ScanItTokens.spaceMd),
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            label: 'Toggle RTL text direction',
                            toggled: isRtl,
                            child: SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Urdu / RTL'),
                              value: isRtl,
                              activeTrackColor: tokens.brandPrimary,
                              onChanged: (v) => setDialogState(() => isRtl = v),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Text('Size: ${textSize.round()}'),
                        Expanded(
                          child: Slider(
                            min: 10,
                            max: 36,
                            divisions: 13,
                            value: textSize.clamp(10, 36),
                            onChanged: (v) =>
                                setDialogState(() => textSize = v),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final trimmed = controller.text.trim();
                    if (trimmed.isEmpty) {
                      Navigator.of(dialogContext).pop();
                      return;
                    }
                    Navigator.of(dialogContext)
                        .pop((text: trimmed, isRtl: isRtl, size: textSize));
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == null || !mounted) return;
    if (existing != null) {
      _updateAnnotation(
        existing.copyWith(
          text: result.text,
          isRtl: result.isRtl,
          fontSize: result.size,
        ),
      );
    } else {
      final created = TextAnnotation(
        id: _allocateId(),
        text: result.text,
        x: normPos.x,
        y: normPos.y,
        fontSize: result.size,
        colorHex: widget.activeColorHex,
        isRtl: result.isRtl,
      );
      widget.onAnnotationsChanged([...widget.annotations, created]);
      _select(created.id);
    }
  }

  void _handleTapUp(TapUpDetails details, Size size) {
    final norm = _toNorm(details.localPosition, size);
    switch (widget.activeTool) {
      case EditorAnnotationTool.text:
        _openTextDialog(normPos: norm);
      case EditorAnnotationTool.signature:
        widget.onPlaceSignatureAt?.call(norm);
      case EditorAnnotationTool.select:
        final hit = _hitTest(norm);
        _select(hit?.id);
      case EditorAnnotationTool.highlight:
      case EditorAnnotationTool.ink:
      case EditorAnnotationTool.shapeRect:
      case EditorAnnotationTool.shapeArrow:
        break;
    }
  }

  PageAnnotation? _hitTest(NormPoint p) {
    for (final ann in widget.annotations.reversed) {
      switch (ann) {
        case SignatureAnnotation():
          if (_rectContains(ann.rect, p)) return ann;
        case ShapeAnnotation():
          if (_rectContains(ann.rect, p, pad: 0.02)) return ann;
        case HighlightAnnotation():
          if (ann.rects.any((r) => _rectContains(r, p))) return ann;
        case TextAnnotation():
          final r = NormRect(
            left: (ann.x - 0.02).clamp(0.0, 1.0),
            top: (ann.y - 0.05).clamp(0.0, 1.0),
            right: (ann.x + 0.32).clamp(0.0, 1.0),
            bottom: (ann.y + 0.04).clamp(0.0, 1.0),
          );
          if (_rectContains(r, p)) return ann;
        case InkAnnotation():
          for (final s in ann.strokes) {
            for (final pt in s.points) {
              final dx = pt.x - p.x;
              final dy = pt.y - p.y;
              if (dx * dx + dy * dy <= 0.035 * 0.035) return ann;
            }
          }
      }
    }
    return null;
  }

  bool _rectContains(NormRect r, NormPoint p, {double pad = 0.01}) {
    return p.x >= r.left - pad &&
        p.x <= r.right + pad &&
        p.y >= r.top - pad &&
        p.y <= r.bottom + pad;
  }

  void _handlePanStart(DragStartDetails details, Size size) {
    final norm = _toNorm(details.localPosition, size);
    switch (widget.activeTool) {
      case EditorAnnotationTool.ink:
        setState(() {
          _activeInkPoints
            ..clear()
            ..add(norm);
        });
      case EditorAnnotationTool.highlight:
      case EditorAnnotationTool.shapeRect:
      case EditorAnnotationTool.shapeArrow:
        setState(() {
          _dragStart = norm;
          _dragCurrent = norm;
        });
      case EditorAnnotationTool.select:
      case EditorAnnotationTool.text:
      case EditorAnnotationTool.signature:
        break;
    }
  }

  void _handlePanUpdate(DragUpdateDetails details, Size size) {
    final norm = _toNorm(details.localPosition, size);
    switch (widget.activeTool) {
      case EditorAnnotationTool.ink:
        setState(() {
          _activeInkPoints.add(norm);
        });
      case EditorAnnotationTool.highlight:
      case EditorAnnotationTool.shapeRect:
      case EditorAnnotationTool.shapeArrow:
        setState(() {
          _dragCurrent = norm;
        });
      case EditorAnnotationTool.select:
      case EditorAnnotationTool.text:
      case EditorAnnotationTool.signature:
        break;
    }
  }

  void _handlePanEnd(DragEndDetails details) {
    switch (widget.activeTool) {
      case EditorAnnotationTool.ink:
        if (_activeInkPoints.isNotEmpty) {
          final created = InkAnnotation(
            id: _allocateId(),
            strokes: [InkStroke(List<NormPoint>.from(_activeInkPoints))],
            colorHex: widget.activeColorHex,
            strokeWidth: widget.strokeWidth,
          );
          widget.onAnnotationsChanged([...widget.annotations, created]);
        }
        setState(() => _activeInkPoints.clear());

      case EditorAnnotationTool.highlight:
      case EditorAnnotationTool.shapeRect:
      case EditorAnnotationTool.shapeArrow:
        if (_dragStart != null && _dragCurrent != null) {
          final rect = _rectFromPoints(_dragStart!, _dragCurrent!);
          if (rect.width > 0.01 && rect.height > 0.01) {
            final PageAnnotation created = switch (widget.activeTool) {
              EditorAnnotationTool.highlight => HighlightAnnotation(
                id: _allocateId(),
                rects: [rect],
                colorHex: widget.activeColorHex,
              ),
              EditorAnnotationTool.shapeRect => ShapeAnnotation(
                id: _allocateId(),
                shapeType: AnnotationShapeType.rectangle,
                rect: rect,
                colorHex: widget.activeColorHex,
                strokeWidth: widget.strokeWidth,
              ),
              EditorAnnotationTool.shapeArrow => ShapeAnnotation(
                id: _allocateId(),
                shapeType: AnnotationShapeType.arrow,
                rect: rect,
                colorHex: widget.activeColorHex,
                strokeWidth: widget.strokeWidth,
              ),
              _ => throw StateError('unreachable'),
            };
            widget.onAnnotationsChanged([...widget.annotations, created]);
            _select(created.id);
          }
        }
        setState(() {
          _dragStart = null;
          _dragCurrent = null;
        });

      case EditorAnnotationTool.select:
      case EditorAnnotationTool.text:
      case EditorAnnotationTool.signature:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final allowDrawing =
            widget.activeTool == EditorAnnotationTool.ink ||
            widget.activeTool == EditorAnnotationTool.highlight ||
            widget.activeTool == EditorAnnotationTool.shapeRect ||
            widget.activeTool == EditorAnnotationTool.shapeArrow;

        return Semantics(
          label: 'Page annotations canvas',
          container: true,
          explicitChildNodes: true,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Vector & highlight layer
              Positioned.fill(
                child: CustomPaint(
                  painter: _AnnotationVectorPainter(
                    annotations: widget.annotations,
                    selectedId: widget.selectedAnnotationId,
                    activeTool: widget.activeTool,
                    activeColorHex: widget.activeColorHex,
                    strokeWidth: widget.strokeWidth,
                    activeInkPoints: _activeInkPoints,
                    dragStart: _dragStart,
                    dragCurrent: _dragCurrent,
                    selectionColor: tokens.brandPrimary,
                  ),
                ),
              ),

              // Signature PNG widgets (supporting drag/resize/delete)
              for (final ann
                  in widget.annotations.whereType<SignatureAnnotation>())
                _buildSignatureLayer(ann, size, tokens),

              // Text annotation widgets (supporting Urdu RTL + drag/edit/delete)
              for (final ann in widget.annotations.whereType<TextAnnotation>())
                _buildTextLayer(ann, size, tokens),

              // Main tap / draw detector
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTapUp: (d) => _handleTapUp(d, size),
                  onPanStart: allowDrawing
                      ? (d) => _handlePanStart(d, size)
                      : null,
                  onPanUpdate: allowDrawing
                      ? (d) => _handlePanUpdate(d, size)
                      : null,
                  onPanEnd: allowDrawing ? _handlePanEnd : null,
                ),
              ),

              // Selected non-positioned annotation delete pill (Highlight / Ink / Shape)
              if (widget.selectedAnnotationId != null)
                ..._buildSelectionActionPill(size, tokens),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSignatureLayer(
    SignatureAnnotation ann,
    Size size,
    ScanItTokens tokens,
  ) {
    final pngBytes = widget.signaturePngs[ann.signatureAssetId];
    final isSelected = widget.selectedAnnotationId == ann.id;
    final left = ann.rect.left * size.width;
    final top = ann.rect.top * size.height;
    final width = (ann.rect.width * size.width).clamp(24.0, size.width);
    final height = (ann.rect.height * size.height).clamp(16.0, size.height);

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: GestureDetector(
        onTap: () => _select(ann.id),
        onPanUpdate: (details) {
          final dx = details.delta.dx / size.width;
          final dy = details.delta.dy / size.height;
          final w = ann.rect.width;
          final h = ann.rect.height;
          final nl = (ann.rect.left + dx).clamp(0.0, 1.0 - w);
          final nt = (ann.rect.top + dy).clamp(0.0, 1.0 - h);
          _updateAnnotation(
            ann.copyWith(
              rect: NormRect(left: nl, top: nt, right: nl + w, bottom: nt + h),
            ),
          );
        },
        child: Container(
          decoration: isSelected
              ? BoxDecoration(
                  border: Border.all(color: tokens.brandPrimary, width: 1.5),
                  borderRadius: BorderRadius.circular(ScanItTokens.radiusXs),
                )
              : null,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: pngBytes != null && pngBytes.isNotEmpty
                    ? Image.memory(pngBytes, fit: BoxFit.contain)
                    : Center(
                        child: Icon(
                          Icons.draw_outlined,
                          color: tokens.brandPrimary,
                        ),
                      ),
              ),
              if (isSelected)
                Positioned(
                  right: -12,
                  top: -12,
                  child: _DeleteBadge(
                    label: 'Delete signature',
                    onTap: () => _deleteAnnotation(ann.id),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTextLayer(TextAnnotation ann, Size size, ScanItTokens tokens) {
    final isSelected = widget.selectedAnnotationId == ann.id;
    final isUrdu =
        ann.isRtl || PdfManipulationService.containsArabicOrUrdu(ann.text);
    final scaleFactor = size.width / 595.0;
    final displayFontSize = (ann.fontSize * scaleFactor.clamp(0.55, 1.5)).clamp(
      10.0,
      42.0,
    );
    final left = ann.x * size.width;
    final top = (ann.y * size.height - displayFontSize).clamp(
      0.0,
      size.height - 20.0,
    );

    return Positioned(
      left: left,
      top: top,
      child: GestureDetector(
        onTap: () {
          if (isSelected) {
            _openTextDialog(normPos: NormPoint(ann.x, ann.y), existing: ann);
          } else {
            _select(ann.id);
          }
        },
        onPanUpdate: (details) {
          final dx = details.delta.dx / size.width;
          final dy = details.delta.dy / size.height;
          _updateAnnotation(
            ann.copyWith(
              x: (ann.x + dx).clamp(0.02, 0.95),
              y: (ann.y + dy).clamp(0.04, 0.98),
            ),
          );
        },
        child: Container(
          constraints: BoxConstraints(maxWidth: size.width * 0.78),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: isSelected
              ? BoxDecoration(
                  color: tokens.bgSurface.withValues(alpha: 0.85),
                  border: Border.all(color: tokens.brandPrimary, width: 1.5),
                  borderRadius: BorderRadius.circular(ScanItTokens.radiusXs),
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Directionality(
                  textDirection: isUrdu ? TextDirection.rtl : TextDirection.ltr,
                  child: Text(
                    ann.text,
                    style: TextStyle(
                      fontFamily: isUrdu ? 'Noto Naskh Arabic' : 'Inter',
                      fontSize: displayFontSize,
                      color: Color(ann.colorHex),
                      fontWeight: FontWeight.w600,
                      height: isUrdu ? 1.5 : 1.25,
                    ),
                  ),
                ),
              ),
              if (isSelected) ...[
                const SizedBox(width: 4),
                _DeleteBadge(
                  label: 'Delete text annotation',
                  onTap: () => _deleteAnnotation(ann.id),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSelectionActionPill(Size size, ScanItTokens tokens) {
    PageAnnotation? selected;
    for (final a in widget.annotations) {
      if (a.id == widget.selectedAnnotationId) {
        selected = a;
        break;
      }
    }
    if (selected == null ||
        selected is TextAnnotation ||
        selected is SignatureAnnotation) {
      return const [];
    }

    final NormPoint anchor = switch (selected) {
      HighlightAnnotation(:final rects) when rects.isNotEmpty => NormPoint(
        rects.first.right,
        rects.first.top,
      ),
      ShapeAnnotation(:final rect) => NormPoint(rect.right, rect.top),
      InkAnnotation(:final strokes)
          when strokes.isNotEmpty && strokes.first.points.isNotEmpty =>
        strokes.first.points.first,
      _ => const NormPoint(0.5, 0.1),
    };

    return [
      Positioned(
        left: (anchor.x * size.width - 20).clamp(8.0, size.width - 48),
        top: (anchor.y * size.height - 20).clamp(8.0, size.height - 48),
        child: _DeleteBadge(
          label: 'Delete selected annotation',
          onTap: () => _deleteAnnotation(selected!.id),
        ),
      ),
    ];
  }
}

class _DeleteBadge extends StatelessWidget {
  const _DeleteBadge({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Semantics(
      label: label,
      button: true,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: ScanItTokens.minTouchTarget,
          height: ScanItTokens.minTouchTarget,
          child: Center(
            child: Material(
              color: tokens.statusDanger,
              shape: const CircleBorder(),
              elevation: 2,
              child: SizedBox(
                width: 28,
                height: 28,
                child: Icon(
                  Icons.close,
                  size: 16,
                  color: tokens.onStatusDanger,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnnotationVectorPainter extends CustomPainter {
  const _AnnotationVectorPainter({
    required this.annotations,
    required this.selectedId,
    required this.activeTool,
    required this.activeColorHex,
    required this.strokeWidth,
    required this.activeInkPoints,
    required this.dragStart,
    required this.dragCurrent,
    required this.selectionColor,
  });

  final List<PageAnnotation> annotations;
  final String? selectedId;
  final EditorAnnotationTool activeTool;
  final int activeColorHex;
  final double strokeWidth;
  final List<NormPoint> activeInkPoints;
  final NormPoint? dragStart;
  final NormPoint? dragCurrent;
  final Color selectionColor;

  @override
  void paint(Canvas canvas, Size size) {
    for (final ann in annotations) {
      final isSelected = ann.id == selectedId;
      switch (ann) {
        case HighlightAnnotation():
          final paint = Paint()
            ..color = Color(ann.colorHex)
                .withValues(alpha: ann.opacity.clamp(0.05, 0.85))
            ..style = PaintingStyle.fill;
          for (final r in ann.rects) {
            final rect = Rect.fromLTRB(
              r.left * size.width,
              r.top * size.height,
              r.right * size.width,
              r.bottom * size.height,
            );
            canvas.drawRect(rect, paint);
            if (isSelected) {
              canvas.drawRect(
                rect,
                Paint()
                  ..color = selectionColor
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1.5,
              );
            }
          }

        case InkAnnotation():
          final paint = Paint()
            ..color = Color(ann.colorHex)
            ..style = PaintingStyle.stroke
            ..strokeWidth = ann.strokeWidth
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round;
          for (final stroke in ann.strokes) {
            _drawStroke(canvas, size, stroke.points, paint);
          }

        case ShapeAnnotation():
          final paint = Paint()
            ..color = Color(ann.colorHex)
            ..style = PaintingStyle.stroke
            ..strokeWidth = ann.strokeWidth
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round;
          final rect = Rect.fromLTRB(
            ann.rect.left * size.width,
            ann.rect.top * size.height,
            ann.rect.right * size.width,
            ann.rect.bottom * size.height,
          );
          if (ann.shapeType == AnnotationShapeType.rectangle) {
            canvas.drawRect(rect, paint);
          } else {
            _drawArrow(canvas, rect.topLeft, rect.bottomRight, paint);
          }
          if (isSelected) {
            canvas.drawRect(
              rect.inflate(3),
              Paint()
                ..color = selectionColor
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5,
            );
          }

        case TextAnnotation():
        case SignatureAnnotation():
          break;
      }
    }

    // Active ink stroke preview
    if (activeInkPoints.isNotEmpty) {
      final paint = Paint()
        ..color = Color(activeColorHex)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      _drawStroke(canvas, size, activeInkPoints, paint);
    }

    // Active drag shape / highlight preview
    if (dragStart != null && dragCurrent != null) {
      final rect = Rect.fromLTRB(
        math.min(dragStart!.x, dragCurrent!.x) * size.width,
        math.min(dragStart!.y, dragCurrent!.y) * size.height,
        math.max(dragStart!.x, dragCurrent!.x) * size.width,
        math.max(dragStart!.y, dragCurrent!.y) * size.height,
      );
      if (activeTool == EditorAnnotationTool.highlight) {
        canvas.drawRect(
          rect,
          Paint()
            ..color = Color(activeColorHex).withValues(alpha: 0.42)
            ..style = PaintingStyle.fill,
        );
      } else if (activeTool == EditorAnnotationTool.shapeRect) {
        canvas.drawRect(
          rect,
          Paint()
            ..color = Color(activeColorHex)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth,
        );
      } else if (activeTool == EditorAnnotationTool.shapeArrow) {
        _drawArrow(
          canvas,
          rect.topLeft,
          rect.bottomRight,
          Paint()
            ..color = Color(activeColorHex)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  void _drawStroke(
    Canvas canvas,
    Size size,
    List<NormPoint> points,
    Paint paint,
  ) {
    if (points.isEmpty) return;
    if (points.length == 1) {
      canvas.drawCircle(
        Offset(points.first.x * size.width, points.first.y * size.height),
        paint.strokeWidth / 2,
        Paint()
          ..color = paint.color
          ..style = PaintingStyle.fill,
      );
      return;
    }
    final path = Path()
      ..moveTo(points.first.x * size.width, points.first.y * size.height);
    for (var i = 1; i < points.length; i++) {
      final prev = Offset(
        points[i - 1].x * size.width,
        points[i - 1].y * size.height,
      );
      final curr = Offset(points[i].x * size.width, points[i].y * size.height);
      final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.lineTo(points.last.x * size.width, points.last.y * size.height);
    canvas.drawPath(path, paint);
  }

  void _drawArrow(Canvas canvas, Offset start, Offset end, Paint paint) {
    canvas.drawLine(start, end, paint);
    final angle = math.atan2(end.dy - start.dy, end.dx - start.dx);
    const headLen = 14.0;
    const headAngle = math.pi / 6;
    canvas.drawLine(
      end,
      Offset(
        end.dx - headLen * math.cos(angle - headAngle),
        end.dy - headLen * math.sin(angle - headAngle),
      ),
      paint,
    );
    canvas.drawLine(
      end,
      Offset(
        end.dx - headLen * math.cos(angle + headAngle),
        end.dy - headLen * math.sin(angle + headAngle),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _AnnotationVectorPainter oldDelegate) {
    return oldDelegate.annotations != annotations ||
        oldDelegate.selectedId != selectedId ||
        oldDelegate.activeTool != activeTool ||
        oldDelegate.activeColorHex != activeColorHex ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.activeInkPoints.length != activeInkPoints.length ||
        oldDelegate.dragStart != dragStart ||
        oldDelegate.dragCurrent != dragCurrent;
  }
}
