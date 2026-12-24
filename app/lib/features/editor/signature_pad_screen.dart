import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import 'signature_tools.dart';

enum _SigMode { draw, type, scan }

@immutable
class _SignatureStroke {
  const _SignatureStroke({
    required this.points,
    required this.color,
    required this.strokeWidth,
  });

  final List<Offset> points;
  final Color color;
  final double strokeWidth;
}

/// Screen 7: Transparent-PNG signature capture pad with pen color/width
/// controls, undo/clear, and a saved-signatures picker strip with delete.
class SignaturePadScreen extends ConsumerStatefulWidget {
  const SignaturePadScreen({super.key});

  @override
  ConsumerState<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _SignaturePadScreenState extends ConsumerState<SignaturePadScreen> {
  static const List<({String label, int hex})> _penColors = [
    (label: 'Ink black', hex: 0xFF0E1526),
    (label: 'Cobalt', hex: 0xFF2350E6),
    (label: 'Dark red', hex: 0xFF9E1F17),
  ];

  static const List<({String label, double width})> _strokeWidths = [
    (label: 'Fine', width: 2.0),
    (label: 'Medium', width: 3.5),
    (label: 'Bold', width: 5.5),
  ];

  _SigMode _mode = _SigMode.draw;
  final TextEditingController _typed = TextEditingController();
  Uint8List? _scannedPng;
  String? _scannedPath;
  bool _processingScan = false;

  final List<_SignatureStroke> _strokes = [];
  List<Offset>? _activePoints;
  Size _canvasSize = const Size(320, 180);

  int _selectedColorHex = _penColors.first.hex;
  double _selectedWidth = _strokeWidths[1].width;
  bool _isSaving = false;

  List<SignatureAsset> _savedSignatures = const [];
  final Map<String, Uint8List> _savedPngCache = {};
  bool _loadingSaved = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedSignatures());
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  bool get _canSave => switch (_mode) {
    _SigMode.draw => _strokes.isNotEmpty,
    _SigMode.type => _typed.text.trim().isNotEmpty,
    _SigMode.scan => _scannedPng != null,
  };

  TextStyle _typedStyle(double size) => TextStyle(
    fontFamily: 'Space Grotesk',
    fontStyle: FontStyle.italic,
    fontWeight: FontWeight.w500,
    fontSize: size,
    letterSpacing: -0.5,
    color: Color(_selectedColorHex),
    fontFamilyFallback: const ['Noto Naskh Arabic'],
  );

  Future<Uint8List> _renderTypedPng() async {
    final painter = TextPainter(
      text: TextSpan(text: _typed.text.trim(), style: _typedStyle(96)),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = (painter.width + 48).ceil();
    final h = (painter.height + 32).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    painter.paint(canvas, const Offset(24, 16));
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  Future<void> _pickScan(ImageSource source) async {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2000,
    );
    if (picked == null || !mounted) return;
    _scannedPath = picked.path;
    await _processScan();
  }

  Future<void> _processScan() async {
    final path = _scannedPath;
    if (path == null) return;
    setState(() => _processingScan = true);
    final png = await signatureFromPhotoFile(path, _selectedColorHex);
    if (!mounted) return;
    setState(() {
      _scannedPng = png;
      _processingScan = false;
    });
    if (png == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No signature found. Sign on white paper and fill the photo.',
          ),
        ),
      );
    }
  }

  Future<void> _loadSavedSignatures() async {
    try {
      final repo = ref.read(libraryRepositoryProvider);
      final vault = ref.read(vaultStorageProvider);
      final list = await repo.listSignatures();
      final bytesMap = <String, Uint8List>{};
      for (final sig in list) {
        final file = await vault.resolveFile(sig.imageRelPath);
        if (file.existsSync()) {
          bytesMap[sig.id] = await file.readAsBytes();
        }
      }
      if (!mounted) return;
      setState(() {
        _savedSignatures = list;
        _savedPngCache
          ..clear()
          ..addAll(bytesMap);
        _loadingSaved = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSaved = false);
    }
  }

  void _undo() {
    if (_strokes.isEmpty) return;
    setState(() {
      _strokes.removeLast();
    });
  }

  void _clear() {
    if (_strokes.isEmpty && _activePoints == null) return;
    setState(() {
      _strokes.clear();
      _activePoints = null;
    });
  }

  Future<void> _deleteSavedSignature(SignatureAsset asset) async {
    final repo = ref.read(libraryRepositoryProvider);
    await repo.deleteSignature(asset.id);
    if (!mounted) return;
    setState(() {
      _savedSignatures = _savedSignatures
          .where((s) => s.id != asset.id)
          .toList(growable: false);
      _savedPngCache.remove(asset.id);
    });
  }

  Future<Uint8List> _renderTransparentPng() async {
    const outWidth = 640;
    const outHeight = 260;
    final srcW = _canvasSize.width <= 0 ? 320.0 : _canvasSize.width;
    final srcH = _canvasSize.height <= 0 ? 180.0 : _canvasSize.height;
    final scaleX = outWidth / srcW;
    final scaleY = outHeight / srcH;
    final strokeScale = (scaleX + scaleY) * 0.5;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, outWidth.toDouble(), outHeight.toDouble()),
    );

    // Explicitly keep background transparent (no fill).
    for (final stroke in _strokes) {
      if (stroke.points.isEmpty) continue;
      final scaledPoints = [
        for (final pt in stroke.points) Offset(pt.dx * scaleX, pt.dy * scaleY),
      ];
      final paint = Paint()
        ..color = stroke.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke.strokeWidth * strokeScale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;

      if (scaledPoints.length == 1) {
        canvas.drawCircle(
          scaledPoints.first,
          paint.strokeWidth / 2,
          Paint()
            ..color = stroke.color
            ..style = PaintingStyle.fill
            ..isAntiAlias = true,
        );
      } else {
        final path = Path()
          ..moveTo(scaledPoints.first.dx, scaledPoints.first.dy);
        for (var i = 1; i < scaledPoints.length; i++) {
          final prev = scaledPoints[i - 1];
          final curr = scaledPoints[i];
          final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
          path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
        }
        path.lineTo(scaledPoints.last.dx, scaledPoints.last.dy);
        canvas.drawPath(path, paint);
      }
    }

    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(outWidth, outHeight);
      try {
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) {
          throw StateError('Failed to encode signature PNG');
        }
        return byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        );
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  Future<void> _saveAndPlace() async {
    if (!_canSave || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final pngBytes = switch (_mode) {
        _SigMode.draw => await _renderTransparentPng(),
        _SigMode.type => await _renderTypedPng(),
        _SigMode.scan => _scannedPng!,
      };
      final vault = ref.read(vaultStorageProvider);
      final repo = ref.read(libraryRepositoryProvider);
      final id = const Uuid().v4();
      final relPath = vault.signatureRelPath(id);
      await vault.writeBytesAtomic(relPath, pngBytes);
      final asset = SignatureAsset(
        id: id,
        name: 'Signature ${_savedSignatures.length + 1}',
        imageRelPath: relPath,
        createdAt: DateTime.now(),
      );
      await repo.saveSignature(asset);
      if (!mounted) return;
      Navigator.of(context).pop(asset);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to save signature: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final hasStrokes =
        _strokes.isNotEmpty || (_activePoints?.isNotEmpty ?? false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add signature'),
        actions: [
          Semantics(
            label: 'Undo signature stroke',
            button: true,
            child: IconButton(
              onPressed: _strokes.isNotEmpty ? _undo : null,
              icon: const Icon(Icons.undo),
              tooltip: 'Undo',
            ),
          ),
          Semantics(
            label: 'Clear signature canvas',
            button: true,
            child: IconButton(
              onPressed: hasStrokes ? _clear : null,
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Clear',
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(ScanItTokens.spaceLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<_SigMode>(
                key: const ValueKey('signature-mode'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _SigMode.draw, label: Text('Draw')),
                  ButtonSegment(value: _SigMode.type, label: Text('Type')),
                  ButtonSegment(value: _SigMode.scan, label: Text('Scan')),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() => _mode = s.first),
              ),
              const SizedBox(height: ScanItTokens.spaceMd),
              if (_mode == _SigMode.type)
                Expanded(flex: 3, child: _typePanel(tokens))
              else if (_mode == _SigMode.scan)
                Expanded(flex: 3, child: _scanPanel(tokens))
              else
                // Drawing Canvas
                Expanded(
                  flex: 3,
                  child: Semantics(
                    label: 'Signature drawing canvas',
                    container: true,
                    child: ExcludeSemantics(
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.bgSurface,
                          borderRadius: BorderRadius.circular(
                            ScanItTokens.radiusMd,
                          ),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            _canvasSize = Size(
                              constraints.maxWidth,
                              constraints.maxHeight,
                            );
                            return GestureDetector(
                              onPanStart: (details) {
                                setState(() {
                                  _activePoints = [details.localPosition];
                                });
                              },
                              onPanUpdate: (details) {
                                setState(() {
                                  _activePoints?.add(details.localPosition);
                                });
                              },
                              onPanEnd: (_) {
                                final pts = _activePoints;
                                if (pts != null && pts.isNotEmpty) {
                                  setState(() {
                                    _strokes.add(
                                      _SignatureStroke(
                                        points: List<Offset>.from(pts),
                                        color: Color(_selectedColorHex),
                                        strokeWidth: _selectedWidth,
                                      ),
                                    );
                                    _activePoints = null;
                                  });
                                }
                              },
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: _SignaturePadPainter(
                                        strokes: _strokes,
                                        activePoints: _activePoints,
                                        activeColor: Color(_selectedColorHex),
                                        activeWidth: _selectedWidth,
                                        baselineColor: tokens.borderSubtle,
                                      ),
                                    ),
                                  ),
                                  if (!hasStrokes)
                                    Center(
                                      child: IgnorePointer(
                                        child: Text(
                                          'Sign here',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                color: tokens.textMuted,
                                              ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: ScanItTokens.spaceMd),

              // Pen Color & Stroke Width Strip
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: ScanItTokens.spaceMd,
                  vertical: ScanItTokens.spaceSm,
                ),
                decoration: BoxDecoration(
                  color: tokens.bgSurfaceElevated,
                  borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
                ),
                child: Wrap(
                  spacing: ScanItTokens.spaceMd,
                  runSpacing: ScanItTokens.spaceSm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final item in _penColors)
                          Padding(
                            padding: const EdgeInsets.only(
                              right: ScanItTokens.spaceSm,
                            ),
                            child: Semantics(
                              label: '${item.label} pen color',
                              selected: _selectedColorHex == item.hex,
                              button: true,
                              child: InkResponse(
                                onTap: () {
                                  setState(() => _selectedColorHex = item.hex);
                                  if (_mode == _SigMode.scan) {
                                    unawaited(_processScan());
                                  }
                                },
                                radius: 24,
                                child: SizedBox(
                                  width: ScanItTokens.minTouchTarget,
                                  height: ScanItTokens.minTouchTarget,
                                  child: Center(
                                    child: Container(
                                      width: 28,
                                      height: 28,
                                      decoration: BoxDecoration(
                                        color: Color(item.hex),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: _selectedColorHex == item.hex
                                              ? tokens.brandPrimary
                                              : tokens.borderSubtle,
                                          width: _selectedColorHex == item.hex
                                              ? 3
                                              : 1.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    SegmentedButton<double>(
                      segments: [
                        for (final w in _strokeWidths)
                          ButtonSegment<double>(
                            value: w.width,
                            label: Text(w.label),
                          ),
                      ],
                      selected: {_selectedWidth},
                      onSelectionChanged: (sel) {
                        setState(() => _selectedWidth = sel.first);
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: ScanItTokens.spaceMd),

              // Saved Signatures Picker Strip
              Text(
                'Saved Signatures',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: ScanItTokens.spaceXs),
              SizedBox(
                height: 84,
                child: _loadingSaved
                    ? const Center(child: CircularProgressIndicator())
                    : _savedSignatures.isEmpty
                    ? Center(
                        child: Text(
                          'No saved signatures yet',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: tokens.textMuted),
                        ),
                      )
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _savedSignatures.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(width: ScanItTokens.spaceSm),
                        itemBuilder: (context, index) {
                          final sig = _savedSignatures[index];
                          final bytes = _savedPngCache[sig.id];
                          return _SavedSignatureTile(
                            asset: sig,
                            pngBytes: bytes,
                            onTap: () => Navigator.of(context).pop(sig),
                            onDelete: () => _deleteSavedSignature(sig),
                          );
                        },
                      ),
              ),
              const SizedBox(height: ScanItTokens.spaceMd),

              // Bottom CTA Row
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: ScanItTokens.minTouchTarget,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  const SizedBox(width: ScanItTokens.spaceMd),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: ScanItTokens.minTouchTarget,
                      child: FilledButton(
                        onPressed: _canSave && !_isSaving
                            ? _saveAndPlace
                            : null,
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Save & Place Signature'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _typePanel(ScanItTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('signature-typed-name'),
          controller: _typed,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Your name'),
        ),
        const SizedBox(height: ScanItTokens.spaceMd),
        Expanded(
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _typed.text.trim().isEmpty ? 'Your signature' : _typed.text,
                style: _typedStyle(44).copyWith(
                  color: _typed.text.trim().isEmpty
                      ? tokens.textMuted
                      : Color(_selectedColorHex),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _scanPanel(ScanItTokens tokens) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      padding: const EdgeInsets.all(16),
      child: _processingScan
          ? const Center(child: CircularProgressIndicator())
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_scannedPng != null)
                  Expanded(
                    child: Image.memory(_scannedPng!, fit: BoxFit.contain),
                  )
                else ...[
                  Icon(Icons.draw_outlined, size: 40, color: tokens.textMuted),
                  const SizedBox(height: 8),
                  Text(
                    'Sign on white paper, then take a photo. The paper is '
                    'removed automatically.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: tokens.textSecondary),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => _pickScan(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera_outlined, size: 18),
                      label: const Text('Take photo'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _pickScan(ImageSource.gallery),
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: const Text('Choose image'),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _SavedSignatureTile extends StatelessWidget {
  const _SavedSignatureTile({
    required this.asset,
    required this.pngBytes,
    required this.onTap,
    required this.onDelete,
  });

  final SignatureAsset asset;
  final Uint8List? pngBytes;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Semantics(
      label: 'Place saved signature ${asset.name}',
      button: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
            child: Container(
              width: 120,
              height: 76,
              padding: const EdgeInsets.all(ScanItTokens.spaceSm),
              decoration: BoxDecoration(
                color: tokens.bgSurface,
                borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: pngBytes != null && pngBytes!.isNotEmpty
                  ? Image.memory(pngBytes!, fit: BoxFit.contain)
                  : Center(
                      child: Text(
                        asset.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
            ),
          ),
          Positioned(
            right: -12,
            top: -12,
            child: Semantics(
              label: 'Delete saved signature ${asset.name}',
              button: true,
              child: InkResponse(
                onTap: onDelete,
                radius: 24,
                child: SizedBox(
                  width: ScanItTokens.minTouchTarget,
                  height: ScanItTokens.minTouchTarget,
                  child: Center(
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: tokens.statusDanger,
                        shape: BoxShape.circle,
                      ),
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
          ),
        ],
      ),
    );
  }
}

class _SignaturePadPainter extends CustomPainter {
  const _SignaturePadPainter({
    required this.strokes,
    required this.activePoints,
    required this.activeColor,
    required this.activeWidth,
    required this.baselineColor,
  });

  final List<_SignatureStroke> strokes;
  final List<Offset>? activePoints;
  final Color activeColor;
  final double activeWidth;
  final Color baselineColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Ruled baseline at 72% height
    final baselineY = size.height * 0.72;
    canvas.drawLine(
      Offset(24, baselineY),
      Offset(size.width - 24, baselineY),
      Paint()
        ..color = baselineColor
        ..strokeWidth = 1.2,
    );

    for (final stroke in strokes) {
      _paintStroke(canvas, stroke.points, stroke.color, stroke.strokeWidth);
    }
    if (activePoints != null && activePoints!.isNotEmpty) {
      _paintStroke(canvas, activePoints!, activeColor, activeWidth);
    }
  }

  void _paintStroke(
    Canvas canvas,
    List<Offset> points,
    Color color,
    double width,
  ) {
    if (points.isEmpty) return;
    if (points.length == 1) {
      canvas.drawCircle(
        points.first,
        width / 2,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill,
      );
      return;
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.lineTo(points.last.dx, points.last.dy);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SignaturePadPainter oldDelegate) {
    return oldDelegate.strokes.length != strokes.length ||
        oldDelegate.activePoints?.length != activePoints?.length ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.activeWidth != activeWidth;
  }
}
