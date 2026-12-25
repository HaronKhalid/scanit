import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/resettable_slider.dart';
import '../../core/widgets/scanit_ui.dart';
import '../editor/pdf_manipulation_service.dart';
import '../export/docx_export_service.dart';
import '../export/export_sheet.dart';
import '../library/library_ui.dart';
import '../viewer/office_model.dart';
import '../viewer/open_document.dart';
import '../viewer/viewer_routes.dart';
import 'pdf_security.dart';
import 'pdf_tools_service.dart';
import 'tool_output_service.dart';
import 'tool_widgets.dart';

const List<String> _pdfAndOffice = [
  'pdf',
  'docx',
  'doc',
  'pptx',
  'ppt',
  'xlsx',
  'xls',
  'odt',
  'ods',
  'odp',
  'rtf',
  'txt',
  'csv',
];

/// Loads the `?docId=` document passed to a tool route.
mixin PreselectedInput<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  ToolInput? input;

  String? get preselectedDocId;

  void onInputChanged() {}

  @override
  void initState() {
    super.initState();
    final id = preselectedDocId;
    if (id != null && id.isNotEmpty) {
      unawaited(() async {
        final doc = await ref.read(libraryRepositoryProvider).getDocument(id);
        if (doc != null && mounted) {
          setState(() => input = ToolInput.document(doc));
          onInputChanged();
        }
      }());
    }
  }

  Future<void> chooseInput({
    ToolInputKind kind = ToolInputKind.anyDocument,
    List<String> extensions = _pdfAndOffice,
  }) async {
    final picked = await pickToolInput(
      context,
      ref,
      kind: kind,
      deviceExtensions: extensions,
    );
    if (picked != null && mounted) {
      setState(() => input = picked);
      onInputChanged();
    }
  }
}

String _suffixTitle(String title, String suffix) => '$title ($suffix)';

// ---------------------------------------------------------------------------
// Merge
// ---------------------------------------------------------------------------

class MergeToolScreen extends ConsumerStatefulWidget {
  const MergeToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<MergeToolScreen> createState() => _MergeToolScreenState();
}

class _MergeToolScreenState extends ConsumerState<MergeToolScreen>
    with ToolRunner<MergeToolScreen> {
  final List<ToolInput> _items = [];

  @override
  void initState() {
    super.initState();
    final id = widget.docId;
    if (id != null) {
      unawaited(() async {
        final doc = await ref.read(libraryRepositoryProvider).getDocument(id);
        if (doc != null && mounted) {
          setState(() => _items.add(ToolInput.document(doc)));
        }
      }());
    }
  }

  Future<void> _add() async {
    final picked = await pickToolInput(
      context,
      ref,
      deviceExtensions: _pdfAndOffice,
      title: 'Add a document',
      excludeIds: {
        for (final i in _items)
          if (i.document != null) i.document!.id,
      },
    );
    if (picked != null && mounted) setState(() => _items.add(picked));
  }

  Future<void> _merge() => runTool(() async {
    if (_items.length < 2) {
      throw const FormatException('Add at least two documents to merge.');
    }
    final service = ref.read(toolOutputServiceProvider);
    final resolved = <ResolvedPdf>[];
    try {
      for (var i = 0; i < _items.length; i++) {
        setProgress(i, _items.length + 1, 'Preparing ${_items[i].title}…');
        resolved.add(await service.resolvePdf(_items[i]));
      }
      setProgress(_items.length, _items.length + 1, 'Merging…');
      final out = await service.tempPath('merged.pdf');
      await ref.read(pdfManipulationServiceProvider).mergePdfs([
        for (final r in resolved) r.path,
      ], out);
      final title = _suffixTitle(_items.first.title, 'Merged');
      final doc = await service.savePdfToLibrary(
        out,
        title: title,
        folderId: _items.first.folderId,
      );
      final pages = doc?.pageCount ?? await readPdfPageCount(out);
      return ToolResult(
        title: 'PDFs merged',
        message: '${_items.length} documents combined into $pages pages.',
        files: [out],
        savedDocuments: [?doc],
      );
    } finally {
      for (final r in resolved) {
        await r.dispose();
      }
    }
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return ToolScaffold(
      title: 'Merge PDFs',
      subtitle: 'Combine documents in the order shown',
      actionLabel: _items.length < 2
          ? 'Add ${2 - _items.length} more to merge'
          : 'Merge ${_items.length} documents',
      onAction: _items.length < 2 ? _add : _merge,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        if (_items.isNotEmpty)
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) => setState(() {
              _items.insert(to, _items.removeAt(from));
            }),
            children: [
              for (var i = 0; i < _items.length; i++)
                Padding(
                  key: ValueKey(_items[i]),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ToolCard(
                    padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                        CircleAvatar(
                          radius: 12,
                          backgroundColor: tokens.brandPrimaryContainer,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tokens.onBrandPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (_items[i].document != null) ...[
                          DocThumbnail(
                            document: _items[i].document!,
                            width: 34,
                            height: 44,
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _items[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                _items[i].document != null
                                    ? pagesLabel(_items[i].document!.pageCount)
                                    : 'From this device',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          onPressed: busy
                              ? null
                              : () => setState(() => _items.removeAt(i)),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        OutlinedButton.icon(
          key: const ValueKey('merge-add'),
          onPressed: busy ? null : _add,
          icon: const Icon(Icons.add_rounded),
          label: Text(_items.isEmpty ? 'Add documents' : 'Add another'),
        ),
        const SizedBox(height: 12),
        Text(
          'Scans, images and Office files are converted to PDF automatically. '
          'The merged PDF is saved to Files.',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Split
// ---------------------------------------------------------------------------

enum _SplitMode { extract, ranges, every }

class SplitToolScreen extends ConsumerStatefulWidget {
  const SplitToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<SplitToolScreen> createState() => _SplitToolScreenState();
}

class _SplitToolScreenState extends ConsumerState<SplitToolScreen>
    with ToolRunner<SplitToolScreen>, PreselectedInput<SplitToolScreen> {
  _SplitMode _mode = _SplitMode.extract;
  final TextEditingController _pages = TextEditingController();
  int _every = 1;

  @override
  String? get preselectedDocId => widget.docId;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _run() => runTool(() async {
    final input = this.input;
    if (input == null) throw const FormatException('Choose a document first.');
    final service = ref.read(toolOutputServiceProvider);
    final manip = ref.read(pdfManipulationServiceProvider);
    final src = await service.resolvePdf(input);
    try {
      final count = await readPdfPageCount(src.path);
      final outputs = <(String, String)>[]; // (path, title)
      switch (_mode) {
        case _SplitMode.extract:
          final pages = parsePageSelection(_pages.text, count);
          final out = await service.tempPath('extract.pdf');
          await manip.reorderAndRotatePages(src.path, [
            for (final p in pages) PageTransform(pageIndex: p - 1),
          ], out);
          outputs.add((
            out,
            _suffixTitle(
              input.title,
              'pages ${_pages.text.replaceAll(' ', '')}',
            ),
          ));
        case _SplitMode.ranges:
          final groups = _pages.text
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
          if (groups.isEmpty) {
            throw const FormatException('Enter ranges like 1-3, 4-6.');
          }
          for (final g in groups) {
            final pages = parsePageSelection(g, count);
            final out = await service.tempPath('part.pdf');
            await manip.reorderAndRotatePages(src.path, [
              for (final p in pages) PageTransform(pageIndex: p - 1),
            ], out);
            outputs.add((out, _suffixTitle(input.title, 'pages $g')));
          }
        case _SplitMode.every:
          if (count <= _every) {
            throw FormatException(
              'This document has only $count page${count == 1 ? '' : 's'}.',
            );
          }
          for (final r in chunkPages(count, _every)) {
            final out = await service.tempPath('part.pdf');
            await manip.reorderAndRotatePages(src.path, [
              for (var p = r[0]; p <= r[1]; p++)
                PageTransform(pageIndex: p - 1),
            ], out);
            outputs.add((
              out,
              _suffixTitle(
                input.title,
                r[0] == r[1] ? 'page ${r[0]}' : 'pages ${r[0]}-${r[1]}',
              ),
            ));
          }
      }
      final saved = <ScanDocument>[];
      for (var i = 0; i < outputs.length; i++) {
        setProgress(i, outputs.length, 'Saving part ${i + 1}…');
        final doc = await service.savePdfToLibrary(
          outputs[i].$1,
          title: outputs[i].$2,
          folderId: input.folderId,
        );
        if (doc != null) saved.add(doc);
      }
      return ToolResult(
        title: outputs.length == 1 ? 'Pages extracted' : 'PDF split',
        message: outputs.length == 1
            ? 'Created a new PDF from the selected pages.'
            : 'Created ${outputs.length} PDFs.',
        files: [for (final o in outputs) o.$1],
        savedDocuments: saved,
      );
    } finally {
      await src.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final pageCount = input?.document?.pageCount;
    return ToolScaffold(
      title: 'Split PDF',
      subtitle: 'Extract pages or break a PDF into parts',
      actionLabel: 'Split',
      onAction: input == null ? chooseInput : _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(input: input, onPick: chooseInput),
        ToolCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<_SplitMode>(
                segments: const [
                  ButtonSegment(
                    value: _SplitMode.extract,
                    label: Text('Extract'),
                  ),
                  ButtonSegment(
                    value: _SplitMode.ranges,
                    label: Text('Ranges'),
                  ),
                  ButtonSegment(
                    value: _SplitMode.every,
                    label: Text('Every N'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() => _mode = s.first),
              ),
              const SizedBox(height: 14),
              if (_mode != _SplitMode.every) ...[
                TextField(
                  key: const ValueKey('split-pages'),
                  controller: _pages,
                  keyboardType: TextInputType.text,
                  decoration: InputDecoration(
                    labelText: _mode == _SplitMode.extract
                        ? 'Pages to keep'
                        : 'One PDF per range',
                    hintText: _mode == _SplitMode.extract
                        ? 'e.g. 1-3, 5, 8-'
                        : 'e.g. 1-3, 4-6, 7-',
                    helperText: pageCount == null
                        ? null
                        : 'This document has $pageCount pages',
                  ),
                ),
              ] else
                Row(
                  children: [
                    const Expanded(child: Text('Pages per part')),
                    IconButton(
                      onPressed: _every > 1
                          ? () => setState(() => _every--)
                          : null,
                      icon: const Icon(Icons.remove_rounded),
                    ),
                    Text(
                      '$_every',
                      key: const ValueKey('split-every'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _every++),
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Text(
          'Your original stays unchanged. New PDFs are saved to Files.',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Compress
// ---------------------------------------------------------------------------

class CompressToolScreen extends ConsumerStatefulWidget {
  const CompressToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<CompressToolScreen> createState() => _CompressToolScreenState();
}

class _CompressToolScreenState extends ConsumerState<CompressToolScreen>
    with ToolRunner<CompressToolScreen>, PreselectedInput<CompressToolScreen> {
  CompressionLevel _level = CompressionLevel.recommended;

  @override
  String? get preselectedDocId => widget.docId;

  Future<void> _run() => runTool(() async {
    final input = this.input;
    if (input == null) throw const FormatException('Choose a document first.');
    final service = ref.read(toolOutputServiceProvider);
    final src = await service.resolvePdf(input);
    try {
      final before = fileSizeOf(src.path);
      final pages = await ref
          .read(pdfPageRasterizerProvider)
          .render(
            src.path,
            dpi: _level.dpi,
            jpegQuality: _level.quality,
            onProgress: (d, t) =>
                setProgress(d, t + 1, 'Compressing page $d of $t…'),
          );
      final bytes = await buildPdfFromRenderedPages(pages, title: input.title);
      if (bytes.length >= before) {
        toast(
          'This PDF is already well optimised – compressing would not make it smaller.',
        );
        return null;
      }
      final out = await service.tempPath('compressed.pdf');
      await File(out).writeAsBytes(bytes, flush: true);
      final doc = await service.savePdfToLibrary(
        out,
        title: _suffixTitle(input.title, 'compressed'),
        folderId: input.folderId,
      );
      return ToolResult(
        title: 'PDF compressed',
        files: [out],
        savedDocuments: [?doc],
        beforeBytes: before,
        afterBytes: bytes.length,
        message:
            'Pages were re-encoded as images; text in the compressed copy is '
            'not selectable. Your original is unchanged.',
      );
    } finally {
      await src.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return ToolScaffold(
      title: 'Compress PDF',
      subtitle: 'Make files smaller to share',
      actionLabel: 'Compress',
      onAction: input == null ? chooseInput : _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(input: input, onPick: chooseInput),
        const SectionLabel('Compression level'),
        const SizedBox(height: 8),
        for (final level in CompressionLevel.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ChoiceCard(
              key: ValueKey('compress-${level.name}'),
              selected: _level == level,
              title: level.label,
              subtitle: '${level.description} · ${level.dpi.round()} dpi',
              onTap: () => setState(() => _level = level),
            ),
          ),
        const SizedBox(height: 4),
        Text(
          'The compressed copy is only kept if it is smaller than the original.',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    super.key,
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Material(
      color: selected ? tokens.brandPrimaryContainer : tokens.bgSurface,
      borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
      child: InkWell(
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
            border: Border.all(
              color: selected ? tokens.brandPrimary : tokens.borderSubtle,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: selected ? tokens.brandPrimary : tokens.textMuted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
                      ),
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

// ---------------------------------------------------------------------------
// Protect
// ---------------------------------------------------------------------------

/// 0..4 password strength score.
int passwordStrength(String pw) {
  if (pw.isEmpty) return 0;
  var score = 0;
  if (pw.length >= 8) score++;
  if (pw.length >= 12) score++;
  if (RegExp(r'[A-Z]').hasMatch(pw) && RegExp(r'[a-z]').hasMatch(pw)) score++;
  if (RegExp(r'\d').hasMatch(pw)) score++;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(pw)) score++;
  return math.min(4, math.max(1, score));
}

class ProtectToolScreen extends ConsumerStatefulWidget {
  const ProtectToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<ProtectToolScreen> createState() => _ProtectToolScreenState();
}

class _ProtectToolScreenState extends ConsumerState<ProtectToolScreen>
    with ToolRunner<ProtectToolScreen>, PreselectedInput<ProtectToolScreen> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  bool _obscure = true;

  @override
  String? get preselectedDocId => widget.docId;

  @override
  void dispose() {
    _pw.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _run() => runTool(() async {
    final input = this.input;
    if (input == null) throw const FormatException('Choose a document first.');
    final password = _pw.text;
    if (password.length < 4) {
      throw const FormatException('Use a password with at least 4 characters.');
    }
    if (password != _confirm.text) {
      throw const FormatException('The passwords do not match.');
    }
    final service = ref.read(toolOutputServiceProvider);
    final src = await service.resolvePdf(input);
    try {
      setProgress(0, 1, 'Encrypting…');
      final srcPath = src.path;
      final locked = await encryptPdfFileInBackground(srcPath, password);
      final out = p.join(
        p.dirname(await service.tempPath('x.pdf')),
        '${safeFileName(input.title)} (protected).pdf',
      );
      await File(out).writeAsBytes(locked, flush: true);
      return ToolResult(
        title: 'PDF protected',
        message:
            'Encrypted with AES-128. Anyone opening this PDF must enter the '
            'password. Share it or save it to Downloads – your copy in ScanIt '
            'stays unlocked.',
        files: [out],
      );
    } finally {
      await src.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final strength = passwordStrength(_pw.text);
    const labels = ['', 'Weak', 'Fair', 'Good', 'Strong'];
    final colors = [
      tokens.borderSubtle,
      tokens.statusDanger,
      tokens.statusWarning,
      tokens.statusInfo,
      tokens.statusSuccess,
    ];
    return ToolScaffold(
      title: 'Protect PDF',
      subtitle: 'Add a password to open the file',
      actionLabel: 'Protect PDF',
      onAction: input == null ? chooseInput : _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(input: input, onPick: chooseInput),
        ToolCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('protect-password'),
                controller: _pw,
                obscureText: _obscure,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Password',
                  suffixIcon: IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var i = 1; i <= 4; i++)
                    Expanded(
                      child: Container(
                        height: 4,
                        margin: const EdgeInsets.only(right: 4),
                        decoration: BoxDecoration(
                          color: i <= strength
                              ? colors[strength]
                              : tokens.borderSubtle,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  const SizedBox(width: 8),
                  Text(
                    labels[strength],
                    style: TextStyle(fontSize: 12, color: colors[strength]),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('protect-confirm'),
                controller: _confirm,
                obscureText: _obscure,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Confirm password',
                  errorText:
                      _confirm.text.isNotEmpty && _confirm.text != _pw.text
                      ? 'Passwords do not match'
                      : null,
                ),
              ),
            ],
          ),
        ),
        ToolCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StrokeIcon(AppIcons.shield, color: tokens.statusSuccess),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Encryption happens on this phone. ScanIt cannot recover a '
                  'forgotten password, so keep it somewhere safe.',
                  style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Reorder pages
// ---------------------------------------------------------------------------

class _PageItem {
  _PageItem(this.index, this.thumb);
  final int index;
  final Uint8List thumb;
  int turns = 0;
}

class ReorderToolScreen extends ConsumerStatefulWidget {
  const ReorderToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<ReorderToolScreen> createState() => _ReorderToolScreenState();
}

class _ReorderToolScreenState extends ConsumerState<ReorderToolScreen>
    with ToolRunner<ReorderToolScreen>, PreselectedInput<ReorderToolScreen> {
  ResolvedPdf? _src;
  List<_PageItem> _pages = [];
  bool _loadingPages = false;
  String? _loadError;

  @override
  String? get preselectedDocId => widget.docId;

  @override
  void onInputChanged() => unawaited(_loadPages());

  @override
  void dispose() {
    unawaited(_src?.dispose());
    super.dispose();
  }

  Future<void> _loadPages() async {
    final input = this.input;
    if (input == null) return;
    setState(() {
      _loadingPages = true;
      _loadError = null;
      _pages = [];
    });
    try {
      await _src?.dispose();
      final src = await ref.read(toolOutputServiceProvider).resolvePdf(input);
      _src = src;
      final rendered = await ref
          .read(pdfPageRasterizerProvider)
          .render(src.path, dpi: 24, jpegQuality: 60);
      if (!mounted) return;
      setState(() {
        _pages = [
          for (var i = 0; i < rendered.length; i++)
            _PageItem(i, rendered[i].jpeg),
        ];
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = 'Could not load pages: $e');
    } finally {
      if (mounted) setState(() => _loadingPages = false);
    }
  }

  Future<void> _save() => runTool(() async {
    final input = this.input;
    final src = _src;
    if (input == null || src == null || _pages.isEmpty) {
      throw const FormatException('Choose a document first.');
    }
    final service = ref.read(toolOutputServiceProvider);
    final out = await service.tempPath('reordered.pdf');
    await ref.read(pdfManipulationServiceProvider).reorderAndRotatePages(
      src.path,
      [
        for (final pg in _pages)
          PageTransform(pageIndex: pg.index, quarterTurns: pg.turns % 4),
      ],
      out,
    );
    final doc = await service.savePdfToLibrary(
      out,
      title: _suffixTitle(input.title, 'reordered'),
      folderId: input.folderId,
    );
    return ToolResult(
      title: 'Pages saved',
      message: 'Saved ${_pages.length} pages in the new order.',
      files: [out],
      savedDocuments: [?doc],
    );
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return ToolScaffold(
      title: 'Reorder pages',
      subtitle: 'Drag to reorder · rotate · remove',
      actionLabel: 'Save as new PDF',
      onAction: input == null ? chooseInput : (_pages.isEmpty ? null : _save),
      busy: busy,
      children: [
        ToolInputCard(input: input, onPick: chooseInput),
        if (_loadingPages)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (_loadError != null)
          Text(_loadError!, style: TextStyle(color: tokens.statusDanger)),
        if (_pages.isNotEmpty)
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) => setState(() {
              _pages.insert(to, _pages.removeAt(from));
            }),
            children: [
              for (var i = 0; i < _pages.length; i++)
                Padding(
                  key: ValueKey('page-${_pages[i].index}'),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ToolCard(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 52,
                          height: 64,
                          child: RotatedBox(
                            quarterTurns: _pages[i].turns,
                            child: Image.memory(
                              _pages[i].thumb,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Page ${_pages[i].index + 1}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Rotate',
                          onPressed: () => setState(() => _pages[i].turns++),
                          icon: const Icon(Icons.rotate_right_rounded),
                        ),
                        IconButton(
                          tooltip: 'Remove page',
                          onPressed: _pages.length <= 1
                              ? null
                              : () => setState(() => _pages.removeAt(i)),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Watermark
// ---------------------------------------------------------------------------

class WatermarkToolScreen extends ConsumerStatefulWidget {
  const WatermarkToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<WatermarkToolScreen> createState() =>
      _WatermarkToolScreenState();
}

class _WatermarkToolScreenState extends ConsumerState<WatermarkToolScreen>
    with
        ToolRunner<WatermarkToolScreen>,
        PreselectedInput<WatermarkToolScreen> {
  final TextEditingController _text = TextEditingController(
    text: 'CONFIDENTIAL',
  );
  double _opacity = 0.2;
  double _angle = -35;
  double _size = 40;
  bool _tiled = false;
  int _color = 0xFF334155;

  static const _colors = [0xFF334155, 0xFFD33A2C, 0xFF2350E6, 0xFF138A52];

  @override
  String? get preselectedDocId => widget.docId;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  WatermarkConfig get _config => WatermarkConfig(
    enabled: true,
    text: _text.text.trim(),
    opacity: _opacity,
    angleDegrees: _angle,
    fontSize: _size,
    tiled: _tiled,
    colorHex: _color,
  );

  Future<void> _run() => runTool(() async {
    final input = this.input;
    if (input == null) throw const FormatException('Choose a document first.');
    if (_text.text.trim().isEmpty) {
      throw const FormatException('Enter the watermark text.');
    }
    final service = ref.read(toolOutputServiceProvider);
    final src = await service.resolvePdf(input);
    try {
      setProgress(0, 1, 'Adding watermark…');
      final fonts = await EditorFontBundle.loadFromAssets();
      final out = await service.tempPath('watermarked.pdf');
      await ref
          .read(pdfManipulationServiceProvider)
          .applyAnnotationsAndWatermark(
            src.path,
            const {},
            _config,
            const {},
            out,
            latinFontBytes: fonts.latinFontBytes,
            urduFontBytes: fonts.urduFontBytes,
          );
      final doc = await service.savePdfToLibrary(
        out,
        title: _suffixTitle(input.title, 'watermarked'),
        folderId: input.folderId,
      );
      return ToolResult(
        title: 'Watermark added',
        message: 'Added "${_text.text.trim()}" to every page.',
        files: [out],
        savedDocuments: [?doc],
      );
    } finally {
      await src.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final color = Color(_color).withValues(alpha: _opacity.clamp(0.05, 1));
    final label = _text.text.trim().isEmpty ? ' ' : _text.text.trim();
    Widget mark() => Transform.rotate(
      angle: _angle * math.pi / 180,
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: color,
          fontSize: _size * 0.45,
          fontWeight: FontWeight.w700,
          fontFamilyFallback: const ['Noto Naskh Arabic'],
        ),
      ),
    );
    return ToolScaffold(
      title: 'Watermark',
      subtitle: 'Stamp text on every page',
      actionLabel: 'Apply watermark',
      onAction: input == null ? chooseInput : _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(input: input, onPick: chooseInput),
        Center(
          child: Container(
            width: 170,
            height: 220,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: tokens.borderSubtle),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < 9; i++)
                        Container(
                          height: 5,
                          width: i.isEven ? 120 : 90,
                          margin: const EdgeInsets.only(bottom: 12),
                          color: const Color(0xFFE3E7EF),
                        ),
                    ],
                  ),
                ),
                if (_tiled)
                  Positioned.fill(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (var r = 0; r < 3; r++)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              for (var c = 0; c < 2; c++)
                                Flexible(child: FittedBox(child: mark())),
                            ],
                          ),
                      ],
                    ),
                  )
                else
                  Positioned.fill(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: FittedBox(child: mark()),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ToolCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('watermark-text'),
                controller: _text,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Text'),
              ),
              const SizedBox(height: 8),
              _SliderRow(
                label: 'Opacity',
                defaultValue: 0.2,
                value: _opacity,
                min: 0.05,
                max: 0.8,
                display: '${(_opacity * 100).round()}%',
                onChanged: (v) => setState(() => _opacity = v),
              ),
              _SliderRow(
                label: 'Angle',
                defaultValue: -35,
                value: _angle,
                min: -90,
                max: 90,
                display: '${_angle.round()}°',
                onChanged: (v) => setState(() => _angle = v),
              ),
              _SliderRow(
                label: 'Size',
                defaultValue: 40,
                value: _size,
                min: 16,
                max: 96,
                display: '${_size.round()} pt',
                onChanged: (v) => setState(() => _size = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Repeat across the page'),
                value: _tiled,
                onChanged: (v) => setState(() => _tiled = v),
              ),
              Row(
                children: [
                  const Text('Colour'),
                  const Spacer(),
                  for (final c in _colors)
                    GestureDetector(
                      onTap: () => setState(() => _color = c),
                      child: Container(
                        width: 28,
                        height: 28,
                        margin: const EdgeInsets.only(left: 8),
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _color == c
                                ? tokens.textPrimary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.defaultValue,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final double defaultValue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return ResetOnDoubleTap(
      onReset: () => onChanged(defaultValue),
      child: Row(
        children: [
          SizedBox(width: 64, child: Text(label)),
          Expanded(
            child: ResettableSlider(
              value: value,
              min: min,
              max: max,
              defaultValue: defaultValue,
              onChanged: onChanged,
            ),
          ),
          SizedBox(width: 48, child: Text(display, textAlign: TextAlign.end)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// PDF to JPG
// ---------------------------------------------------------------------------

class PdfToImageToolScreen extends ConsumerStatefulWidget {
  const PdfToImageToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<PdfToImageToolScreen> createState() =>
      _PdfToImageToolScreenState();
}

class _PdfToImageToolScreenState extends ConsumerState<PdfToImageToolScreen>
    with
        ToolRunner<PdfToImageToolScreen>,
        PreselectedInput<PdfToImageToolScreen> {
  bool _high = false;
  bool _saveToLibrary = false;
  final TextEditingController _pages = TextEditingController();

  @override
  String? get preselectedDocId => widget.docId;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _run() => runTool(() async {
    final input = this.input;
    if (input == null) throw const FormatException('Choose a document first.');
    final service = ref.read(toolOutputServiceProvider);
    final rasterizer = ref.read(pdfPageRasterizerProvider);
    final src = await service.resolvePdf(input);
    try {
      final count = await rasterizer.pageCount(src.path);
      final selection = _pages.text.trim().isEmpty
          ? null
          : [for (final p in parsePageSelection(_pages.text, count)) p - 1];
      final rendered = await rasterizer.render(
        src.path,
        dpi: _high ? 220 : 150,
        jpegQuality: _high ? 92 : 85,
        pages: selection,
        onProgress: (d, t) => setProgress(d, t, 'Page $d of $t…'),
      );
      final base = safeFileName(input.title);
      final dir = p.dirname(await service.tempPath('x.jpg'));
      final files = <String>[];
      for (var i = 0; i < rendered.length; i++) {
        final pageNo = (selection?[i] ?? i) + 1;
        final path = p.join(dir, '${base}_page_$pageNo.jpg');
        await File(path).writeAsBytes(rendered[i].jpeg, flush: true);
        files.add(path);
      }
      final saved = <ScanDocument>[];
      if (_saveToLibrary) {
        final doc = await service.saveImagesToLibrary(
          files,
          title: _suffixTitle(input.title, 'images'),
        );
        if (doc != null) saved.add(doc);
      }
      return ToolResult(
        title: 'Converted to JPG',
        message:
            '${files.length} image${files.length == 1 ? '' : 's'} ready to share or save.',
        files: files,
        savedDocuments: saved,
      );
    } finally {
      await src.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    return ToolScaffold(
      title: 'PDF to JPG',
      subtitle: 'Turn pages into images',
      actionLabel: 'Convert',
      onAction: input == null ? chooseInput : _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(input: input, onPick: chooseInput),
        ToolCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Standard · 150 dpi'),
                  ),
                  ButtonSegment(value: true, label: Text('High · 220 dpi')),
                ],
                selected: {_high},
                onSelectionChanged: (s) => setState(() => _high = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pages,
                decoration: const InputDecoration(
                  labelText: 'Pages (optional)',
                  hintText: 'All pages, or e.g. 1-3, 5',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Also save as an image document'),
                value: _saveToLibrary,
                onChanged: (v) => setState(() => _saveToLibrary = v),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Image to PDF
// ---------------------------------------------------------------------------

class ImageToPdfToolScreen extends ConsumerStatefulWidget {
  const ImageToPdfToolScreen({super.key});

  @override
  ConsumerState<ImageToPdfToolScreen> createState() =>
      _ImageToPdfToolScreenState();
}

class _ImageToPdfToolScreenState extends ConsumerState<ImageToPdfToolScreen>
    with ToolRunner<ImageToPdfToolScreen> {
  final List<String> _images = [];
  ImagePageSize _size = ImagePageSize.a4;

  Future<void> _add() async {
    final paths = await ref.read(deviceFilePickerProvider)(const [
      'jpg',
      'jpeg',
      'png',
      'webp',
      'bmp',
      'gif',
    ], multiple: true);
    if (paths.isNotEmpty && mounted) setState(() => _images.addAll(paths));
  }

  Future<void> _run() => runTool(() async {
    if (_images.isEmpty) throw const FormatException('Add images first.');
    setProgress(0, 1, 'Building PDF…');
    final service = ref.read(toolOutputServiceProvider);
    final bytes = await buildPdfFromImages(List.of(_images), pageSize: _size);
    final out = await service.tempPath('images.pdf');
    await File(out).writeAsBytes(bytes, flush: true);
    final now = DateTime.now();
    final title =
        'Images ${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final doc = await service.savePdfToLibrary(out, title: title);
    return ToolResult(
      title: 'PDF created',
      message:
          '${_images.length} image${_images.length == 1 ? '' : 's'} → 1 PDF.',
      files: [out],
      savedDocuments: [?doc],
    );
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return ToolScaffold(
      title: 'Image to PDF',
      subtitle: 'Combine photos into one PDF',
      actionLabel: _images.isEmpty ? 'Add images' : 'Create PDF',
      onAction: _images.isEmpty ? _add : _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        if (_images.isNotEmpty)
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) => setState(() {
              _images.insert(to, _images.removeAt(from));
            }),
            children: [
              for (var i = 0; i < _images.length; i++)
                Padding(
                  key: ValueKey('img-$i-${_images[i]}'),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ToolCard(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.file(
                            File(_images[i]),
                            width: 48,
                            height: 60,
                            fit: BoxFit.cover,
                            cacheWidth: 120,
                            errorBuilder: (_, _, _) =>
                                const SizedBox(width: 48, height: 60),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            p.basename(_images[i]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          onPressed: () => setState(() => _images.removeAt(i)),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        OutlinedButton.icon(
          onPressed: busy ? null : _add,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text(_images.isEmpty ? 'Add images' : 'Add more'),
        ),
        const SizedBox(height: 16),
        const SectionLabel('Page size'),
        const SizedBox(height: 8),
        SegmentedButton<ImagePageSize>(
          segments: [
            for (final s in ImagePageSize.values)
              ButtonSegment(value: s, label: Text(s.label)),
          ],
          selected: {_size},
          onSelectionChanged: (s) => setState(() => _size = s.first),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// PDF to Word
// ---------------------------------------------------------------------------

class PdfToWordToolScreen extends ConsumerStatefulWidget {
  const PdfToWordToolScreen({super.key, this.docId});
  final String? docId;

  @override
  ConsumerState<PdfToWordToolScreen> createState() =>
      _PdfToWordToolScreenState();
}

class _PdfToWordToolScreenState extends ConsumerState<PdfToWordToolScreen>
    with
        ToolRunner<PdfToWordToolScreen>,
        PreselectedInput<PdfToWordToolScreen> {
  @override
  String? get preselectedDocId => widget.docId;

  Future<void> _run() async {
    final input = this.input;
    if (input == null) return chooseInput(extensions: const ['pdf']);
    final doc = input.document;
    if (doc != null && !isOfficeDocument(doc)) {
      // The export sheet runs OCR-aware DOCX export for library documents.
      await ExportSheet.show(
        context,
        documentId: doc.id,
        initialFormat: ExportFormat.docx,
      );
      return;
    }
    await runTool(() async {
      final service = ref.read(toolOutputServiceProvider);
      final src = await service.resolvePdf(input);
      try {
        setProgress(0, 1, 'Extracting text…');
        final now = DateTime.now();
        final synthetic = ScanDocument(
          id: 'tool',
          title: input.title,
          sourceType: DocumentSourceType.importedPdf,
          pageCount: 0,
          byteSize: 0,
          createdAt: now,
          updatedAt: now,
        );
        final bytes = await ref
            .read(docxExportServiceProvider)
            .exportToBytes(
              document: synthetic,
              pages: const [],
              sourcePdfBytes: await File(src.path).readAsBytes(),
            );
        final out = p.join(
          p.dirname(await service.tempPath('x.docx')),
          '${safeFileName(input.title)}.docx',
        );
        await File(out).writeAsBytes(bytes, flush: true);
        return ToolResult(
          title: 'Word document ready',
          message:
              'Text was taken from the PDF. For scanned pages, save the PDF to '
              'ScanIt and run Extract text first.',
          files: [out],
        );
      } finally {
        await src.dispose();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return ToolScaffold(
      title: 'PDF to Word',
      subtitle: 'Editable .docx with your text',
      actionLabel: 'Convert to Word',
      onAction: _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(
          input: input,
          onPick: () => chooseInput(extensions: const ['pdf']),
        ),
        Text(
          'Scans use their recognised (OCR) text; PDFs use their embedded text.',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Office to PDF
// ---------------------------------------------------------------------------

class OfficeToPdfToolScreen extends ConsumerStatefulWidget {
  const OfficeToPdfToolScreen({super.key, this.kind, this.docId});

  /// `word`, `excel`, `powerpoint` or null for any.
  final String? kind;
  final String? docId;

  @override
  ConsumerState<OfficeToPdfToolScreen> createState() =>
      _OfficeToPdfToolScreenState();
}

class _OfficeToPdfToolScreenState extends ConsumerState<OfficeToPdfToolScreen>
    with
        ToolRunner<OfficeToPdfToolScreen>,
        PreselectedInput<OfficeToPdfToolScreen> {
  @override
  String? get preselectedDocId => widget.docId;

  (String, List<String>) get _spec => switch (widget.kind) {
    'word' => ('Word to PDF', const ['docx', 'doc', 'odt', 'rtf', 'txt']),
    'excel' => ('Excel to PDF', const ['xlsx', 'xls', 'ods', 'csv']),
    'powerpoint' => ('PowerPoint to PDF', const ['pptx', 'ppt', 'odp']),
    _ => ('Office to PDF', kOfficeExtensions.toList()..sort()),
  };

  Future<void> _pick() =>
      chooseInput(kind: ToolInputKind.office, extensions: _spec.$2);

  Future<void> _run() => runTool(() async {
    final input = this.input;
    if (input == null) throw const FormatException('Choose a file first.');
    final service = ref.read(toolOutputServiceProvider);
    setProgress(0, 1, 'Converting…');
    final src = await service.resolvePdf(input);
    try {
      final out = await service.tempPath('${input.title}.pdf');
      await File(src.path).copy(out);
      final doc = await service.savePdfToLibrary(
        out,
        title: input.title,
        folderId: input.folderId,
      );
      return ToolResult(
        title: 'PDF created',
        message: 'Converted on this phone – nothing was uploaded.',
        files: [out],
        savedDocuments: [?doc],
      );
    } finally {
      await src.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final (title, exts) = _spec;
    return ToolScaffold(
      title: title,
      subtitle: exts.take(4).map((e) => e.toUpperCase()).join(' · '),
      actionLabel: 'Convert to PDF',
      onAction: input == null ? _pick : _run,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(input: input, onPick: _pick, emptyLabel: 'Choose a file'),
        if (input != null && input!.filePath != null)
          TextButton.icon(
            onPressed: () =>
                context.push(ViewerRoutes.filePath(input!.filePath!)),
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: const Text('Preview'),
          ),
        Text(
          'Text, headings, tables, images and slides are laid out into a PDF. '
          'Complex layouts may look simpler than in Office.',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Sign / Extract text launchers
// ---------------------------------------------------------------------------

enum LauncherTarget { sign, extractText }

/// Picks a document then opens the editor (signature) or OCR screen. Files
/// from the device are saved to ScanIt first.
class DocumentLauncherScreen extends ConsumerStatefulWidget {
  const DocumentLauncherScreen({super.key, required this.target, this.docId});

  final LauncherTarget target;
  final String? docId;

  @override
  ConsumerState<DocumentLauncherScreen> createState() =>
      _DocumentLauncherScreenState();
}

class _DocumentLauncherScreenState extends ConsumerState<DocumentLauncherScreen>
    with
        ToolRunner<DocumentLauncherScreen>,
        PreselectedInput<DocumentLauncherScreen> {
  bool _autoLaunched = false;

  @override
  String? get preselectedDocId => widget.docId;

  @override
  void onInputChanged() {
    if (widget.docId != null && !_autoLaunched) {
      _autoLaunched = true;
      unawaited(_continue());
    }
  }

  Future<void> _continue() async {
    final input = this.input;
    if (input == null) return chooseInput();
    final sign = widget.target == LauncherTarget.sign;
    ScanDocument? doc = input.document;
    // Office files: text is already readable in the viewer.
    if (!sign &&
        ((doc != null && isOfficeDocument(doc)) ||
            (input.filePath != null &&
                OfficeFormat.fromPath(input.filePath!).layout !=
                    OfficeLayout.pdf))) {
      final route = doc != null
          ? ViewerRoutes.documentPath(doc.id)
          : ViewerRoutes.filePath(input.filePath!);
      if (mounted) context.pushReplacement(route);
      return;
    }
    if (doc == null || isOfficeDocument(doc)) {
      await runTool(() async {
        final service = ref.read(toolOutputServiceProvider);
        setProgress(0, 1, 'Preparing document…');
        final src = await service.resolvePdf(input);
        try {
          doc = await service.savePdfToLibrary(
            src.path,
            title: input.title,
            folderId: input.folderId,
          );
        } finally {
          await src.dispose();
        }
        return null;
      });
    }
    final target = doc;
    if (target == null || !mounted) return;
    context.pushReplacement(
      sign ? '/editor/${target.id}' : '/ocr/${target.id}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final sign = widget.target == LauncherTarget.sign;
    final tokens = context.scanItTokens;
    return ToolScaffold(
      title: sign ? 'Sign' : 'Extract text',
      subtitle: sign
          ? 'Draw, type or import your signature'
          : 'Recognise English and Urdu text on device',
      actionLabel: input == null
          ? 'Choose a document'
          : (sign ? 'Open signing' : 'Extract text'),
      onAction: _continue,
      busy: busy,
      progress: progress,
      progressLabel: progressLabel,
      children: [
        ToolInputCard(input: input, onPick: chooseInput),
        Text(
          sign
              ? 'Signatures are placed in the page editor. Files from your '
                    'device are saved to ScanIt first.'
              : 'OCR runs fully offline. Word and PowerPoint files already '
                    'contain text and open straight in the reader.',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Open file
// ---------------------------------------------------------------------------

class OpenFileToolScreen extends ConsumerStatefulWidget {
  const OpenFileToolScreen({super.key});

  @override
  ConsumerState<OpenFileToolScreen> createState() => _OpenFileToolScreenState();
}

class _OpenFileToolScreenState extends ConsumerState<OpenFileToolScreen> {
  Future<void> _pick() async {
    final exts = kViewerExtensions.toList()..sort();
    final paths = await ref.read(deviceFilePickerProvider)(exts);
    if (paths.isEmpty || !mounted) return;
    await context.push(ViewerRoutes.filePath(paths.first));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    const groups = [
      ('PDF', 'pdf', 0xFFD33A2C),
      ('Word', 'docx · doc · odt · rtf', 0xFF2350E6),
      ('PowerPoint', 'pptx · ppt · odp', 0xFFD0591E),
      ('Excel', 'xlsx · xls · ods · csv', 0xFF138A52),
      ('Text', 'txt · md · json · xml · log', 0xFF5F687C),
    ];
    return ToolScaffold(
      title: 'Open a document',
      subtitle: 'Read files without other apps',
      actionLabel: 'Browse files',
      onAction: _pick,
      children: [
        for (final g in groups)
          ToolCard(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Color(g.$3).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: StrokeIcon(
                    ScanItIcons.document,
                    color: Color(g.$3),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        g.$1,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        g.$2,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Text(
          'Tip: in your file manager or email app choose "Open with ScanIt".',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

/// Encrypts the PDF at [path] in a background isolate. Top-level so the
/// isolate closure captures only the two strings.
Future<Uint8List> encryptPdfFileInBackground(String path, String password) =>
    Isolate.run(
      () => PdfSecurity.encrypt(
        File(path).readAsBytesSync(),
        userPassword: password,
      ),
    );
