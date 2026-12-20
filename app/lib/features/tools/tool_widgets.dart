import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../../core/models/models.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../library/library_controller.dart';
import '../library/library_ui.dart';
import '../viewer/open_document.dart';
import '../viewer/viewer_routes.dart';
import 'pdf_tools_service.dart';
import 'tool_output_service.dart';

/// Which inputs a tool accepts.
enum ToolInputKind {
  /// PDFs and anything that can become one (scans, images, Office files).
  anyDocument,

  /// Office/text files only (Word/Excel/PowerPoint to PDF).
  office,
}

/// Picks device files with [FilePicker]; replaceable in tests.
typedef DeviceFilePicker = Future<List<String>> Function(
  List<String> extensions, {
  bool multiple,
});

Future<List<String>> _defaultDevicePicker(
  List<String> extensions, {
  bool multiple = false,
}) async {
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: extensions,
  );
  final paths = files
      .map((f) => f.path)
      .whereType<String>()
      .where((p) => p.isNotEmpty)
      .toList();
  return multiple ? paths : paths.take(1).toList();
}

final deviceFilePickerProvider = Provider<DeviceFilePicker>(
  (ref) => _defaultDevicePicker,
);

bool _acceptsDoc(ScanDocument doc, ToolInputKind kind) {
  final office = isOfficeDocument(doc);
  return switch (kind) {
    ToolInputKind.anyDocument => true,
    ToolInputKind.office => office,
  };
}

/// Bottom sheet listing library documents plus a "From this device" entry.
Future<ToolInput?> pickToolInput(
  BuildContext context,
  WidgetRef ref, {
  ToolInputKind kind = ToolInputKind.anyDocument,
  List<String> deviceExtensions = const ['pdf'],
  String title = 'Choose a document',
  Set<String> excludeIds = const {},
}) {
  return showModalBottomSheet<ToolInput>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _InputPickerSheet(
      kind: kind,
      deviceExtensions: deviceExtensions,
      title: title,
      excludeIds: excludeIds,
    ),
  );
}

class _InputPickerSheet extends ConsumerStatefulWidget {
  const _InputPickerSheet({
    required this.kind,
    required this.deviceExtensions,
    required this.title,
    required this.excludeIds,
  });

  final ToolInputKind kind;
  final List<String> deviceExtensions;
  final String title;
  final Set<String> excludeIds;

  @override
  ConsumerState<_InputPickerSheet> createState() => _InputPickerSheetState();
}

class _InputPickerSheetState extends ConsumerState<_InputPickerSheet> {
  String _query = '';

  Future<void> _fromDevice() async {
    final picker = ref.read(deviceFilePickerProvider);
    final paths = await picker(widget.deviceExtensions);
    if (!mounted || paths.isEmpty) return;
    Navigator.of(context).pop(ToolInput.file(paths.first));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final docs =
        (ref.watch(libraryControllerProvider).value?.allDocuments ??
                const <ScanDocument>[])
            .where((d) => _acceptsDoc(d, widget.kind))
            .where((d) => !widget.excludeIds.contains(d.id))
            .where(
              (d) =>
                  _query.isEmpty ||
                  d.title.toLowerCase().contains(_query.toLowerCase()),
            )
            .toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, controller) => Column(
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: tokens.borderStrong,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ScanItSearchField(
              hint: 'Search your files',
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                _DeviceTile(
                  key: const ValueKey('tool-pick-device'),
                  extensions: widget.deviceExtensions,
                  onTap: _fromDevice,
                ),
                const SizedBox(height: 12),
                if (docs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      widget.kind == ToolInputKind.office
                          ? 'No Word, Excel or PowerPoint files in ScanIt yet.'
                          : 'No documents in ScanIt yet.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: tokens.textSecondary),
                    ),
                  )
                else ...[
                  SectionLabel('In ScanIt (${docs.length})'),
                  const SizedBox(height: 8),
                  for (final d in docs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: DocumentRowCard(
                        document: d,
                        meta:
                            '${pagesLabel(d.pageCount)} · ${formatBytes(d.byteSize)}',
                        onTap: () =>
                            Navigator.of(context).pop(ToolInput.document(d)),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({super.key, required this.extensions, required this.onTap});

  final List<String> extensions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final kinds = extensions.take(5).map((e) => e.toUpperCase()).join(', ');
    return Material(
      color: tokens.brandPrimaryContainer,
      borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
      child: InkWell(
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              StrokeIcon(
                AppIcons.folderOpen,
                color: tokens.onBrandPrimaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'From this device',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: tokens.onBrandPrimaryContainer,
                      ),
                    ),
                    Text(
                      kinds,
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.onBrandPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              StrokeIcon(
                AppIcons.chevronRight,
                size: 18,
                color: tokens.onBrandPrimaryContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Standard layout for a tool: header, scrollable body and a primary action.
class ToolScaffold extends StatelessWidget {
  const ToolScaffold({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
    this.actionLabel,
    this.onAction,
    this.busy = false,
    this.progress,
    this.progressLabel,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool busy;
  final double? progress;
  final String? progressLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 16, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: busy ? null : () => Navigator.of(context).pop(),
                    icon: StrokeIcon(
                      ScanItIcons.back,
                      color: tokens.textPrimary,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: children,
              ),
            ),
            if (actionLabel != null)
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: BoxDecoration(
                  color: tokens.bgSurface,
                  border: Border(top: BorderSide(color: tokens.borderSubtle)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy) ...[
                      LinearProgressIndicator(value: progress),
                      if (progressLabel != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          progressLabel!,
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                    ],
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton(
                        key: const ValueKey('tool-action'),
                        onPressed: busy ? null : onAction,
                        child: Text(busy ? 'Working…' : actionLabel!),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// White card used to group tool options.
class ToolCard extends StatelessWidget {
  const ToolCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: tokens.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding ?? const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );
  }
}

/// Shows the selected input (or a prompt to choose one).
class ToolInputCard extends StatelessWidget {
  const ToolInputCard({
    super.key,
    required this.input,
    required this.onPick,
    this.detail,
    this.emptyLabel = 'Choose a document',
  });

  final ToolInput? input;
  final VoidCallback onPick;
  final String? detail;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final input = this.input;
    if (input == null) {
      return ToolCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          key: const ValueKey('tool-choose-input'),
          borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
          onTap: onPick,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            child: Column(
              children: [
                StrokeIcon(AppIcons.plus, color: tokens.brandPrimary),
                const SizedBox(height: 8),
                Text(
                  emptyLabel,
                  style: TextStyle(
                    color: tokens.brandPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'From ScanIt or from this device',
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final doc = input.document;
    return ToolCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          if (doc != null)
            DocThumbnail(document: doc, width: 44, height: 58)
          else
            Container(
              width: 44,
              height: 58,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tokens.bgSurfaceSunken,
                borderRadius: BorderRadius.circular(ScanItTokens.radiusThumb),
              ),
              child: Text(
                p.extension(input.filePath!).replaceAll('.', '').toUpperCase(),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  input.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                Text(
                  detail ??
                      (doc != null
                          ? '${pagesLabel(doc.pageCount)} · ${formatBytes(doc.byteSize)}'
                          : 'From this device'),
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          TextButton(onPressed: onPick, child: const Text('Change')),
        ],
      ),
    );
  }
}

/// Outcome of a tool run shown in [showToolResult].
class ToolResult {
  const ToolResult({
    required this.title,
    required this.files,
    this.message,
    this.savedDocuments = const [],
    this.beforeBytes,
    this.afterBytes,
  });

  final String title;

  /// Output files on disk (for sharing / saving to Downloads).
  final List<String> files;
  final String? message;
  final List<ScanDocument> savedDocuments;
  final int? beforeBytes;
  final int? afterBytes;
}

/// Bottom sheet summarising the output with Open / Share / Save actions.
Future<void> showToolResult(
  BuildContext context,
  WidgetRef ref,
  ToolResult result,
) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      final tokens = sheetContext.scanItTokens;
      final saved = result.savedDocuments;
      final before = result.beforeBytes;
      final after = result.afterBytes;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: tokens.statusSuccessContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.check_rounded, color: tokens.statusSuccess),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    result.title,
                    key: const ValueKey('tool-result-title'),
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            if (result.message != null) ...[
              const SizedBox(height: 10),
              Text(
                result.message!,
                style: TextStyle(color: tokens.textSecondary),
              ),
            ],
            if (before != null && after != null) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  _SizeStat(label: 'Before', value: formatFileSize(before)),
                  const SizedBox(width: 12),
                  _SizeStat(
                    label: 'After',
                    value: formatFileSize(after),
                    accent: true,
                  ),
                  const SizedBox(width: 12),
                  _SizeStat(
                    label: 'Saved',
                    value: before > 0
                        ? '${((before - after) * 100 / before).clamp(0, 100).round()}%'
                        : '0%',
                  ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            if (saved.isNotEmpty)
              FilledButton(
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(openDocument(context, saved.first));
                },
                child: Text(
                  saved.length == 1 ? 'Open' : 'Open first of ${saved.length}',
                ),
              )
            else if (result.files.length == 1 &&
                result.files.first.toLowerCase().endsWith('.pdf'))
              FilledButton(
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(
                    context.push(ViewerRoutes.filePath(result.files.first)),
                  );
                },
                child: const Text('Open'),
              ),
            if (result.files.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => ref
                          .read(toolOutputServiceProvider)
                          .share(result.files, subject: result.title),
                      icon: const Icon(Icons.ios_share_rounded, size: 18),
                      label: const Text('Share'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final service = ref.read(toolOutputServiceProvider);
                        String? last;
                        for (final f in result.files) {
                          last = await service.saveToDownloads(f);
                        }
                        if (!sheetContext.mounted) return;
                        ScaffoldMessenger.of(sheetContext).showSnackBar(
                          SnackBar(
                            content: Text(
                              last == null
                                  ? 'Saving to Downloads is not available here.'
                                  : 'Saved to $last',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Downloads'),
                    ),
                  ),
                ],
              ),
            ],
            if (saved.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                saved.length == 1
                    ? 'Saved to Files as "${saved.first.title}".'
                    : '${saved.length} documents saved to Files.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: tokens.textSecondary),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _SizeStat extends StatelessWidget {
  const _SizeStat({
    required this.label,
    required this.value,
    this.accent = false,
  });

  final String label;
  final String value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: accent
              ? tokens.statusSuccessContainer
              : tokens.bgSurfaceSunken,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11, color: tokens.textSecondary),
            ),
            Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: accent ? tokens.statusSuccess : tokens.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Runs a tool task with busy state and friendly error reporting.
mixin ToolRunner<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  double? progress;
  String? progressLabel;

  void setProgress(int done, int total, String label) {
    if (!mounted) return;
    setState(() {
      progress = total == 0 ? null : done / total;
      progressLabel = label;
    });
  }

  Future<void> runTool(Future<ToolResult?> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      progress = null;
      progressLabel = null;
    });
    ToolResult? result;
    try {
      result = await task();
    } catch (e) {
      if (mounted) {
        final text = e is FormatException
            ? e.message
            : e.toString().replaceFirst(
                RegExp(r'^[A-Za-z]+(Error|Exception): '),
                '',
              );
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (result != null && mounted) {
      await showToolResult(context, ref, result);
    }
  }

  void toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

/// Size of a file, or 0 when missing.
int fileSizeOf(String path) {
  try {
    return File(path).lengthSync();
  } catch (_) {
    return 0;
  }
}
