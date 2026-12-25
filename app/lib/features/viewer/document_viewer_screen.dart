import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:share_plus/share_plus.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/orientation_policy.dart';
import '../../core/widgets/scanit_ui.dart';
import '../library/library_controller.dart';
import '../scanner/document_importer.dart';
import 'office_model.dart';
import 'office_parser.dart';
import 'office_render.dart';
import 'office_to_pdf.dart';
import 'open_document.dart';

/// In-app reader for PDF, Word, PowerPoint, Excel, OpenDocument, RTF, CSV and
/// plain-text files. Opens either a library document ([documentId]) or any
/// local file ([filePath]).
class DocumentViewerScreen extends ConsumerStatefulWidget {
  const DocumentViewerScreen({
    super.key,
    this.filePath,
    this.documentId,
    @visibleForTesting this.preloaded,
    @visibleForTesting this.preloadedTitle,
  });

  final String? filePath;
  final String? documentId;
  final ParsedDocument? preloaded;
  final String? preloadedTitle;

  @override
  ConsumerState<DocumentViewerScreen> createState() =>
      _DocumentViewerScreenState();
}

class _Hit {
  const _Hit(this.unit, this.row);
  final int unit;
  final int row;
}

class _DocumentViewerScreenState extends ConsumerState<DocumentViewerScreen> {
  bool _loading = true;
  String? _error;
  String? _path;
  String _title = 'Document';
  int _byteSize = 0;
  OfficeFormat _format = OfficeFormat.unknown;
  ParsedDocument? _doc;
  List<List<DocBlock>> _pages = const [];
  ScanDocument? _libraryDoc;
  pdfx.PdfControllerPinch? _pdfController;
  int _pdfPages = 0;

  final ScrollController _scroll = ScrollController();
  final ScrollController _sheetScroll = ScrollController();
  final List<GlobalKey> _unitKeys = [];
  int _current = 0;
  int _sheetIndex = 0;
  double _zoom = 1;

  bool _searchOpen = false;
  final TextEditingController _queryCtrl = TextEditingController();
  String _query = '';
  List<_Hit> _hits = const [];
  int _hitIndex = 0;
  Timer? _searchDebounce;

  // Pinch tracking (Listener-based so scrolling keeps working).
  final Map<int, Offset> _pointers = {};
  double? _pinchStartDistance;
  double _pinchStartZoom = 1;

  bool _busy = false;

  /// In landscape the bars are hidden until the page is tapped.
  bool _showBars = false;
  Offset? _tapStart;
  DateTime? _tapTime;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateCurrentUnit);
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scroll.dispose();
    _sheetScroll.dispose();
    _queryCtrl.dispose();
    _pdfController?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------------------

  Future<void> _load() async {
    if (widget.preloaded != null) {
      _setDocument(widget.preloaded!);
      setState(() {
        _title = widget.preloadedTitle ?? 'Document';
        _format = widget.preloaded!.format;
        _loading = false;
      });
      return;
    }
    try {
      String? path = widget.filePath;
      if (widget.documentId != null) {
        final repo = ref.read(libraryRepositoryProvider);
        final doc = await repo.getDocument(widget.documentId!);
        if (doc == null) {
          throw const OfficeParseException('Document not found.');
        }
        _libraryDoc = doc;
        _title = doc.title;
        final rel = doc.importedPdfRelPath;
        if (rel == null || rel.isEmpty) {
          // Scans and image documents belong to the regular reader.
          if (mounted) {
            context.pushReplacement('/reader/${doc.id}');
          }
          return;
        }
        path = (await ref.read(vaultStorageProvider).resolveFile(rel)).path;
      } else if (path != null) {
        _title = p.basenameWithoutExtension(path);
      }
      if (path == null || !File(path).existsSync()) {
        throw const OfficeParseException('The file could not be found.');
      }
      _path = path;
      _byteSize = await File(path).length();
      _format = OfficeFormat.fromPath(path);
      if (_format == OfficeFormat.pdf) {
        if (!pdfRenderingSupported) {
          throw const OfficeParseException(
            'PDF viewing is not available on this device.',
          );
        }
        _pdfController = pdfx.PdfControllerPinch(
          document: pdfx.PdfDocument.openFile(path),
        );
        if (mounted) setState(() => _loading = false);
        return;
      }
      if (_format == OfficeFormat.unknown) {
        throw const OfficeParseException(
          'ScanIt cannot open this file type yet.',
        );
      }
      final parsed = await parseOfficeFileInBackground(path, _format);
      if (!mounted) return;
      _setDocument(parsed);
      setState(() => _loading = false);
    } on OfficeParseException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'This file could not be opened. It may be damaged.';
          _loading = false;
        });
      }
    }
  }

  void _setDocument(ParsedDocument doc) {
    _doc = doc;
    _pages = doc.layout == OfficeLayout.pages ? doc.pages : const [];
    final units = switch (doc.layout) {
      OfficeLayout.pages => _pages.length,
      OfficeLayout.slides => doc.slides.length,
      _ => 0,
    };
    _unitKeys
      ..clear()
      ..addAll(List.generate(units, (_) => GlobalKey()));
  }

  int get _unitCount => switch (_format.layout) {
    OfficeLayout.pdf => _pdfPages,
    OfficeLayout.sheets => _doc?.sheets.length ?? 0,
    OfficeLayout.slides => _doc?.slides.length ?? 0,
    OfficeLayout.pages => _pages.length,
  };

  String get _unitName => switch (_format.layout) {
    OfficeLayout.slides => 'Slide',
    OfficeLayout.sheets => 'Sheet',
    _ => 'Page',
  };

  // ---------------------------------------------------------------------------
  // Scroll position / navigation
  // ---------------------------------------------------------------------------

  void _updateCurrentUnit() {
    if (_unitKeys.isEmpty) return;
    final viewport = context.findRenderObject() as RenderBox?;
    if (viewport == null) return;
    final probe = viewport.size.height * 0.35;
    var index = _current;
    for (var i = 0; i < _unitKeys.length; i++) {
      final box = _unitKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top <= probe) index = i;
      if (top > probe) break;
    }
    if (index != _current) setState(() => _current = index);
  }

  Future<void> _goToUnit(int index, {int row = 0}) async {
    if (_format.layout == OfficeLayout.sheets) {
      setState(() {
        _sheetIndex = index;
        _current = index;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (_sheetScroll.hasClients) {
        final target = math.max(0.0, (row - 3) * SheetGrid.rowHeight * _zoom);
        _sheetScroll.jumpTo(
          math.min(target, _sheetScroll.position.maxScrollExtent),
        );
      }
      return;
    }
    if (index < 0 || index >= _unitKeys.length) return;
    final ctx = _unitKeys[index].currentContext;
    if (ctx != null) {
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 250),
        alignment: 0.05,
      );
    } else if (_scroll.hasClients) {
      // Not built yet: estimate the offset, then refine.
      final estimate =
          _scroll.position.maxScrollExtent * index / math.max(1, _unitCount);
      _scroll.jumpTo(estimate);
      await WidgetsBinding.instance.endOfFrame;
      final again = _unitKeys[index].currentContext;
      if (again != null && again.mounted) {
        await Scrollable.ensureVisible(again, alignment: 0.05);
      }
    }
    if (mounted) setState(() => _current = index);
  }

  // ---------------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------------

  void _onQueryChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 220), () {
      _runSearch(value.trim());
    });
  }

  void _runSearch(String query) {
    final doc = _doc;
    final hits = <_Hit>[];
    if (doc != null && query.isNotEmpty) {
      switch (doc.layout) {
        case OfficeLayout.pages:
          for (var i = 0; i < _pages.length; i++) {
            final n = countMatches(_pages[i].map(blockText).join('\n'), query);
            for (var k = 0; k < n; k++) {
              hits.add(_Hit(i, 0));
            }
          }
        case OfficeLayout.slides:
          for (var i = 0; i < doc.slides.length; i++) {
            final n = countMatches(doc.slides[i].text, query);
            for (var k = 0; k < n; k++) {
              hits.add(_Hit(i, 0));
            }
          }
        case OfficeLayout.sheets:
          for (var s = 0; s < doc.sheets.length; s++) {
            final rows = doc.sheets[s].rows;
            for (var r = 0; r < rows.length; r++) {
              final n = countMatches(rows[r].join('\u0001'), query);
              for (var k = 0; k < n; k++) {
                hits.add(_Hit(s, r));
              }
            }
          }
        case OfficeLayout.pdf:
          break;
      }
    }
    setState(() {
      _query = query;
      _hits = hits;
      _hitIndex = 0;
    });
    if (hits.isNotEmpty) {
      unawaited(_goToUnit(hits.first.unit, row: hits.first.row));
    }
  }

  void _stepHit(int delta) {
    if (_hits.isEmpty) return;
    final next = (_hitIndex + delta) % _hits.length;
    setState(() => _hitIndex = next < 0 ? next + _hits.length : next);
    final hit = _hits[_hitIndex];
    unawaited(_goToUnit(hit.unit, row: hit.row));
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    _queryCtrl.clear();
    setState(() {
      _searchOpen = false;
      _query = '';
      _hits = const [];
    });
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  void _snack(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  Future<void> _share() async {
    final path = _path;
    if (path == null) return;
    await SharePlus.instance.share(
      ShareParams(files: [XFile(path)], subject: _title),
    );
  }

  Future<void> _runBusy(Future<void> Function() task) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) _snack('Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _convertToPdf() => _runBusy(() async {
    final path = _path;
    if (path == null) return;
    final tmp = await getTemporaryDirectory();
    final out = p.join(
      tmp.path,
      'scanit_convert',
      '${_safeName(_title)}_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
    await ref
        .read(officeToPdfConverterProvider)
        .convert(inputPath: path, outputPath: out);
    final doc = await ref
        .read(documentImporterProvider)
        .importPdfFile(out, title: _title, folderId: _libraryDoc?.folderId);
    unawaited(File(out).delete().catchError((_) => File(out)));
    await ref.read(libraryControllerProvider.notifier).refresh();
    if (!mounted) return;
    if (doc == null) {
      _snack('The PDF could not be created.');
      return;
    }
    _snack(
      'Saved "${doc.title}.pdf" to Files',
      action: SnackBarAction(
        label: 'Open',
        onPressed: () => openDocument(context, doc),
      ),
    );
  });

  Future<void> _saveToLibrary() => _runBusy(() async {
    final path = _path;
    if (path == null) return;
    final importer = ref.read(documentImporterProvider);
    final doc = _format == OfficeFormat.pdf
        ? await importer.importPdfFile(path, title: _title)
        : await importer.importOfficeFile(path, title: _title);
    await ref.read(libraryControllerProvider.notifier).refresh();
    if (!mounted) return;
    if (doc == null) {
      _snack('This file could not be saved.');
      return;
    }
    setState(() => _libraryDoc = doc);
    _snack(
      'Saved to Files',
      action: _format == OfficeFormat.pdf
          ? SnackBarAction(
              label: 'Open',
              onPressed: () => openDocument(context, doc),
            )
          : null,
    );
  });

  void _present([int start = 0]) {
    final doc = _doc;
    if (doc == null || doc.slides.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => SlidePresentation(document: doc, initialSlide: start),
      ),
    );
  }

  static String _safeName(String s) {
    final cleaned = s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return cleaned.isEmpty ? 'document' : cleaned;
  }

  void _setZoom(double z) => setState(() => _zoom = z.clamp(0.6, 3.0));

  void _onPointerDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2) {
      final pts = _pointers.values.toList();
      _pinchStartDistance = (pts[0] - pts[1]).distance;
      _pinchStartZoom = _zoom;
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    final start = _pinchStartDistance;
    if (_pointers.length == 2 && start != null && start > 0) {
      final pts = _pointers.values.toList();
      final d = (pts[0] - pts[1]).distance;
      _setZoom(_pinchStartZoom * d / start);
    }
  }

  void _onPointerUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2) _pinchStartDistance = null;
  }

  void _onTapDown(PointerDownEvent e) {
    _tapStart = e.position;
    _tapTime = DateTime.now();
  }

  void _onTapUp(PointerUpEvent e) {
    final start = _tapStart, time = _tapTime;
    _tapStart = null;
    if (start == null || time == null) return;
    if ((e.position - start).distance < 18 &&
        DateTime.now().difference(time) < const Duration(milliseconds: 300)) {
      setState(() => _showBars = !_showBars);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height && size.shortestSide < 600;
    if (!landscape) _showBars = false;
    final bars = !landscape || _showBars || _searchOpen || _error != null;
    final body = Expanded(
      child: landscape
          ? Listener(
              onPointerDown: _onTapDown,
              onPointerUp: _onTapUp,
              child: _body(context),
            )
          : _body(context),
    );
    return ReadingScope(
      immersive: !bars,
      child: Scaffold(
        backgroundColor: tokens.bgCanvas,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              if (bars) _header(context),
              if (_searchOpen) _searchBar(context),
              if (bars && _doc?.notice != null) _notice(context, _doc!.notice!),
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              body,
              if (bars && !_loading && _error == null) _footer(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final tokens = context.scanItTokens;
    final theme = Theme.of(context);
    final parts = <String>[
      _format.label,
      if (_unitCount > 0)
        '$_unitCount ${_unitName.toLowerCase()}${_unitCount == 1 ? '' : 's'}',
      if (_byteSize > 0) _formatBytes(_byteSize),
    ];
    final canSearch = _doc != null && _format.layout != OfficeLayout.pdf;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: StrokeIcon(ScanItIcons.back, color: tokens.textPrimary),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontFamily: 'Space Grotesk',
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                if (!_loading && _error == null)
                  Text(
                    parts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (canSearch)
            IconButton(
              key: const ValueKey('viewer-search'),
              tooltip: 'Search in document',
              onPressed: () => setState(() => _searchOpen = !_searchOpen),
              icon: StrokeIcon(ScanItIcons.search, color: tokens.textPrimary),
            ),
          if (_path != null)
            IconButton(
              tooltip: 'Share',
              onPressed: _share,
              icon: Icon(Icons.ios_share_rounded, color: tokens.textPrimary),
            ),
          if (_path != null || (_doc?.slides.isNotEmpty ?? false))
            PopupMenuButton<String>(
              key: const ValueKey('viewer-more'),
              tooltip: 'More',
              icon: StrokeIcon(ScanItIcons.more, color: tokens.textPrimary),
              onSelected: (v) {
                switch (v) {
                  case 'present':
                    _present(_current);
                  case 'pdf':
                    unawaited(_convertToPdf());
                  case 'save':
                    unawaited(_saveToLibrary());
                  case 'zoomIn':
                    _setZoom(_zoom + 0.25);
                  case 'zoomOut':
                    _setZoom(_zoom - 0.25);
                }
              },
              itemBuilder: (_) => [
                if (_doc?.slides.isNotEmpty ?? false)
                  const PopupMenuItem(value: 'present', child: Text('Present')),
                if (_path != null && _format != OfficeFormat.pdf)
                  const PopupMenuItem(
                    value: 'pdf',
                    child: Text('Convert to PDF'),
                  ),
                if (_path != null && _libraryDoc == null)
                  const PopupMenuItem(
                    value: 'save',
                    child: Text('Save to ScanIt'),
                  ),
                if (_format.layout != OfficeLayout.pdf) ...[
                  const PopupMenuItem(value: 'zoomIn', child: Text('Zoom in')),
                  const PopupMenuItem(
                    value: 'zoomOut',
                    child: Text('Zoom out'),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _searchBar(BuildContext context) {
    final tokens = context.scanItTokens;
    final count = _hits.isEmpty
        ? (_query.isEmpty ? '' : '0 results')
        : '${_hitIndex + 1} of ${_hits.length}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('viewer-search-field'),
              controller: _queryCtrl,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _onQueryChanged,
              onSubmitted: (v) {
                _searchDebounce?.cancel();
                if (v.trim() == _query && _hits.isNotEmpty) {
                  _stepHit(1);
                } else {
                  _runSearch(v.trim());
                }
              },
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Find in document',
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(10),
                  child: StrokeIcon(
                    ScanItIcons.search,
                    size: 18,
                    color: tokens.textSecondary,
                  ),
                ),
                suffixText: count,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Previous match',
            onPressed: _hits.isEmpty ? null : () => _stepHit(-1),
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
          ),
          IconButton(
            tooltip: 'Next match',
            onPressed: _hits.isEmpty ? null : () => _stepHit(1),
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
          ),
          IconButton(
            tooltip: 'Close search',
            onPressed: _closeSearch,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _notice(BuildContext context, String text) {
    final tokens = context.scanItTokens;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.statusWarningContainer,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
      ),
      child: Text(
        text,
        style: TextStyle(color: tokens.onStatusWarning, fontSize: 13),
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final tokens = context.scanItTokens;
    final total = _unitCount;
    if (total == 0) return const SizedBox.shrink();
    if (_format.layout == OfficeLayout.sheets) {
      final sheets = _doc!.sheets;
      return Container(
        decoration: BoxDecoration(
          color: tokens.bgSurface,
          border: Border(top: BorderSide(color: tokens.borderSubtle)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 52,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: sheets.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => ChoiceChip(
                label: Text(sheets[i].name),
                selected: i == _sheetIndex,
                onSelected: (_) => _goToUnit(i),
              ),
            ),
          ),
        ),
      );
    }
    final current = _format.layout == OfficeLayout.pdf
        ? (_pdfController?.pageListenable.value ?? 1)
        : _current + 1;
    return Container(
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        border: Border(top: BorderSide(color: tokens.borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous ${_unitName.toLowerCase()}',
                onPressed: current > 1 ? () => _jump(current - 2) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  '$_unitName $current of $total',
                  key: const ValueKey('viewer-counter'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_format.layout == OfficeLayout.slides)
                TextButton.icon(
                  onPressed: () => _present(_current),
                  icon: const Icon(Icons.slideshow_rounded, size: 18),
                  label: const Text('Present'),
                ),
              IconButton(
                tooltip: 'Next ${_unitName.toLowerCase()}',
                onPressed: current < total ? () => _jump(current) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _jump(int index) {
    if (_format.layout == OfficeLayout.pdf) {
      _pdfController?.jumpToPage(index + 1);
      return;
    }
    unawaited(_goToUnit(index));
  }

  Widget _body(BuildContext context) {
    final tokens = context.scanItTokens;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.description_outlined,
                size: 48,
                color: tokens.textMuted,
              ),
              const SizedBox(height: 12),
              Text(
                "Can't open this file",
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                _error!,
                key: const ValueKey('viewer-error'),
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.textSecondary),
              ),
              if (_path != null) ...[
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: _share,
                  child: const Text('Share file'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (_format.layout == OfficeLayout.pdf) {
      final controller = _pdfController!;
      return ColoredBox(
        color: tokens.bgSurfaceSunken,
        child: pdfx.PdfViewPinch(
          controller: controller,
          padding: 12,
          onDocumentLoaded: (d) => setState(() => _pdfPages = d.pagesCount),
          onPageChanged: (_) => setState(() {}),
          onDocumentError: (_) => setState(
            () => _error =
                'This PDF could not be opened. It may be damaged '
                'or password-protected.',
          ),
        ),
      );
    }
    final doc = _doc!;
    if (doc.layout == OfficeLayout.sheets) {
      if (doc.sheets.isEmpty) {
        return const Center(child: Text('This spreadsheet is empty.'));
      }
      final sheet = doc.sheets[_sheetIndex.clamp(0, doc.sheets.length - 1)];
      return Column(
        children: [
          if (sheet.truncated)
            _notice(
              context,
              'Large sheet: showing the first '
              '${OfficeParser.maxSheetRows} rows and '
              '${OfficeParser.maxSheetCols} columns.',
            ),
          Expanded(
            child: Listener(
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerUp,
              child: SelectionArea(
                child: SheetGrid(
                  key: ValueKey('sheet-$_sheetIndex'),
                  sheet: sheet,
                  verticalController: _sheetScroll,
                  query: _query,
                  zoom: _zoom,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final isSlides = doc.layout == OfficeLayout.slides;
    final count = isSlides ? doc.slides.length : _pages.length;
    if (count == 0) {
      return Center(
        child: Text(
          isSlides ? 'This presentation has no slides.' : 'This file is empty.',
          style: TextStyle(color: tokens.textSecondary),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxReadable = isSlides ? 900.0 : 760.0;
        var baseWidth = math.min(constraints.maxWidth - 24, maxReadable);
        if (isSlides && constraints.maxWidth > constraints.maxHeight) {
          // Show a whole slide when the screen is wider than tall.
          baseWidth = math.min(
            baseWidth,
            (constraints.maxHeight - 12) * doc.slideWidth / doc.slideHeight,
          );
        }
        final width = baseWidth * _zoom;
        final contentWidth = math.max(constraints.maxWidth, width + 24);
        final list = ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
          itemCount: count,
          itemBuilder: (context, i) {
            final Widget page;
            if (isSlides) {
              page = GestureDetector(
                onDoubleTap: () => _present(i),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x1F0E1526),
                        blurRadius: 10,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ScaledBox(
                    naturalWidth: doc.slideWidth,
                    width: width,
                    child: SlideView(
                      slide: doc.slides[i],
                      width: doc.slideWidth,
                      height: doc.slideHeight,
                      query: _query,
                    ),
                  ),
                ),
              );
            } else {
              page = ScaledBox(
                naturalWidth: kPaperWidth,
                width: width,
                child: PaperPage(blocks: _pages[i], query: _query),
              );
            }
            return Padding(
              key: _unitKeys[i],
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                children: [
                  page,
                  if (isSlides && doc.slides[i].notes.isNotEmpty)
                    Container(
                      width: width,
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: tokens.bgSurface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Notes: ${doc.slides[i].notes}',
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
        final zoomed = _zoom > 1.01
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: contentWidth, child: list),
              )
            : list;
        return Listener(
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerUp,
          child: SelectionArea(child: zoomed),
        );
      },
    );
  }
}

/// Parses [path] in a background isolate. Top-level so the isolate closure
/// captures only its arguments.
Future<ParsedDocument> parseOfficeFileInBackground(
  String path,
  OfficeFormat format,
) =>
    Isolate.run(() => OfficeParser.parse(File(path).readAsBytesSync(), format));

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Full-screen slide show with swipe and tap navigation.
class SlidePresentation extends StatefulWidget {
  const SlidePresentation({
    super.key,
    required this.document,
    this.initialSlide = 0,
  });

  final ParsedDocument document;
  final int initialSlide;

  @override
  State<SlidePresentation> createState() => _SlidePresentationState();
}

class _SlidePresentationState extends State<SlidePresentation> {
  late final PageController _controller = PageController(
    initialPage: widget.initialSlide,
  );
  late int _index = widget.initialSlide;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _go(int delta) {
    final next = (_index + delta).clamp(0, widget.document.slides.length - 1);
    _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.document;
    return ReadingScope(
      immersive: true,
      child: Scaffold(
        backgroundColor: ScanItTokens.night,
        body: SafeArea(
          child: Stack(
            children: [
              PageView.builder(
                controller: _controller,
                itemCount: doc.slides.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) => GestureDetector(
                  onTapUp: (d) {
                    final w = context.size?.width ?? 0;
                    _go(d.localPosition.dx < w / 3 ? -1 : 1);
                  },
                  child: Center(
                    child: InteractiveViewer(
                      maxScale: 4,
                      child: AspectRatio(
                        aspectRatio: doc.slideWidth / doc.slideHeight,
                        child: FittedBox(
                          child: SlideView(
                            slide: doc.slides[i],
                            width: doc.slideWidth,
                            height: doc.slideHeight,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                left: 4,
                child: IconButton(
                  tooltip: 'Close',
                  color: Colors.white,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
              Positioned(
                bottom: 12,
                left: 0,
                right: 0,
                child: Center(
                  child: Text(
                    '${_index + 1} / ${doc.slides.length}',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
