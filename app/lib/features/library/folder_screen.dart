import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../export/export_sheet.dart';
import '../reader/pdf_search_service.dart';
import 'document_actions_sheet.dart';
import 'library_controller.dart';
import 'library_dialogs.dart';
import 'library_ui.dart';
import 'starred_documents.dart';

enum _FolderSort {
  newest('Newest first'),
  oldest('Oldest first'),
  name('Name A–Z'),
  size('Largest first');

  const _FolderSort(this.label);
  final String label;
}

/// Folder detail (design: Folder · Receipts): header with colour glyph,
/// in-folder search, month groups, sort, multi-select and
/// "Scan into this folder".
class FolderScreen extends ConsumerStatefulWidget {
  const FolderScreen({super.key, required this.folderId});

  final String folderId;

  @override
  ConsumerState<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends ConsumerState<FolderScreen> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  _FolderSort _sort = _FolderSort.newest;
  Set<String> _selected = const {};

  LibraryController get _controller =>
      ref.read(libraryControllerProvider.notifier);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ScanDocument> _visible(LibraryState lib) {
    final q = normalizeForSearch(_query).trim();
    final docs = lib
        .documentsInFolder(widget.folderId)
        .where(
          (d) =>
              q.isEmpty ||
              normalizeForSearch(d.title).contains(q) ||
              normalizeForSearch(d.ocrTextCache).contains(q),
        )
        .toList();
    switch (_sort) {
      case _FolderSort.newest:
        docs.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case _FolderSort.oldest:
        docs.sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      case _FolderSort.name:
        docs.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case _FolderSort.size:
        docs.sort((a, b) => b.byteSize.compareTo(a.byteSize));
    }
    return docs;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final lib = ref.watch(libraryControllerProvider).asData?.value;
    final folder = lib?.folderById(widget.folderId);
    final starred = ref.watch(starredDocumentsProvider);

    if (lib == null) {
      return Scaffold(
        backgroundColor: tokens.bgCanvas,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (folder == null) {
      return Scaffold(
        backgroundColor: tokens.bgCanvas,
        appBar: AppBar(),
        body: const Center(child: Text('This folder no longer exists.')),
      );
    }

    final all = lib.documentsInFolder(folder.id);
    final docs = _visible(lib);
    final totalBytes = all.fold<int>(0, (s, d) => s + d.byteSize);
    final selecting = _selected.isNotEmpty;
    final rtl = Directionality.of(context) == TextDirection.rtl;

    final children = <Widget>[];
    if (docs.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
          child: Text(
            all.isEmpty
                ? 'This folder is empty. Scan or move documents here.'
                : 'No documents match "$_query".',
            textAlign: TextAlign.center,
            style: TextStyle(color: tokens.textSecondary),
          ),
        ),
      );
    } else {
      final byMonth =
          _sort == _FolderSort.newest || _sort == _FolderSort.oldest;
      final groups = <String, List<ScanDocument>>{};
      for (final d in docs) {
        final key = byMonth ? DateFormat.yMMMM().format(d.updatedAt) : '';
        groups.putIfAbsent(key, () => []).add(d);
      }
      var first = true;
      for (final entry in groups.entries) {
        children.add(
          Padding(
            padding: EdgeInsets.only(top: first ? 0 : 16, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: entry.key.isEmpty
                      ? const SizedBox.shrink()
                      : SectionLabel(entry.key),
                ),
                if (first) _sortMenu(tokens),
              ],
            ),
          ),
        );
        first = false;
        children.add(
          Container(
            decoration: BoxDecoration(
              color: tokens.bgSurface,
              borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              children: [
                for (var i = 0; i < entry.value.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 12,
                      endIndent: 12,
                      color: tokens.borderSubtle,
                    ),
                  _row(entry.value[i], starred, selecting),
                ],
              ],
            ),
          ),
        );
      }
    }

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 120),
          children: [
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  if (selecting) ...[
                    HeaderIconButton(
                      iconPath: AppIcons.close,
                      tooltip: 'Cancel selection',
                      onPressed: () => setState(() => _selected = const {}),
                    ),
                    Expanded(
                      child: Text(
                        '${_selected.length} selected',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ] else ...[
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.brandPrimary,
                        padding: const EdgeInsetsDirectional.only(
                          start: 0,
                          end: 10,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: () => context.pop(),
                      icon: StrokeIcon(
                        rtl ? AppIcons.chevronRight : AppIcons.chevronLeft,
                        color: tokens.brandPrimary,
                      ),
                      label: const Text('Files'),
                    ),
                    const Spacer(),
                  ],
                  HeaderIconButton(
                    iconPath: AppIcons.select,
                    tooltip: 'Select documents',
                    onPressed: docs.isEmpty
                        ? null
                        : () => setState(
                            () => _selected = selecting
                                ? docs.map((d) => d.id).toSet()
                                : {docs.first.id},
                          ),
                  ),
                  HeaderIconButton(
                    iconPath: AppIcons.dotsHorizontal,
                    strokeWidth: 3.6,
                    tooltip: 'Folder options',
                    onPressed: () async {
                      final deleted = await showFolderOptionsSheet(
                        context,
                        ref,
                        folder,
                      );
                      if (deleted && context.mounted) context.pop();
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                FolderGlyph(
                  colorHex: folder.colorHex,
                  size: 52,
                  iconSize: 28,
                  radius: 16,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: rtl
                              ? ScanItTheme.fontFamilyUrdu
                              : ScanItTheme.fontFamilyDisplay,
                          fontSize: 28,
                          height: 32 / 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${all.length == 1 ? '1 document' : '${all.length} documents'} · ${formatBytes(totalBytes)}',
                        style: TextStyle(
                          fontSize: 13,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ScanItSearchField(
              hint: 'Search in ${folder.name}',
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
      floatingActionButton: selecting
          ? null
          : FloatingActionButton.extended(
              heroTag: 'folder-scan',
              backgroundColor: tokens.brandPrimary,
              foregroundColor: tokens.onBrandPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              onPressed: () => unawaited(_scanIntoFolder(lib)),
              icon: StrokeIcon(
                ScanItIcons.scan,
                strokeWidth: 2,
                color: tokens.onBrandPrimary,
              ),
              label: const Text(
                'Scan into this folder',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
      bottomNavigationBar: selecting
          ? SelectionActionBar(
              actions: [
                SelectionAction(
                  label: 'Move',
                  iconPath: AppIcons.move,
                  onTap: () => unawaited(_moveSelected()),
                ),
                SelectionAction(
                  label: 'Export',
                  iconPath: AppIcons.share,
                  onTap: _selected.length == 1
                      ? () => unawaited(
                          ExportSheet.show(
                            context,
                            documentId: _selected.single,
                          ),
                        )
                      : null,
                ),
                SelectionAction(
                  label: 'Delete',
                  iconPath: AppIcons.trash,
                  destructive: true,
                  onTap: () => unawaited(_deleteSelected()),
                ),
              ],
            )
          : null,
    );
  }

  Widget _row(ScanDocument doc, Set<String> starred, bool selecting) {
    final isSel = _selected.contains(doc.id);
    void toggle() => setState(() {
      final next = Set<String>.from(_selected);
      if (!next.add(doc.id)) next.remove(doc.id);
      _selected = next;
    });
    return DocumentRowCard(
      key: ValueKey('folder-doc-${doc.id}'),
      framed: false,
      document: doc,
      showBadge: false,
      meta:
          '${friendlyDate(doc.updatedAt, withTime: false)} · ${pagesLabel(doc.pageCount)}',
      trailingText: formatBytes(doc.byteSize),
      starred: starred.contains(doc.id),
      selectionMode: selecting,
      selected: isSel,
      onTap: selecting
          ? toggle
          : () => unawaited(openAndRefresh(context, ref, doc)),
      onLongPress: toggle,
      onMore: () => unawaited(showDocumentActionsSheet(context, ref, doc)),
    );
  }

  Widget _sortMenu(ScanItTokens tokens) {
    return PopupMenuButton<_FolderSort>(
      tooltip: 'Sort',
      initialValue: _sort,
      onSelected: (s) => setState(() => _sort = s),
      itemBuilder: (_) => [
        for (final s in _FolderSort.values)
          PopupMenuItem(value: s, child: Text(s.label)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _sort.label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            StrokeIcon(
              AppIcons.chevronDown,
              size: 16,
              strokeWidth: 2,
              color: tokens.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  /// Opens the scanner, then files any newly created documents here.
  Future<void> _scanIntoFolder(LibraryState before) async {
    final known = before.allDocuments.map((d) => d.id).toSet();
    await context.push(ScanItRoutes.scanner);
    if (!mounted) return;
    await _controller.refresh();
    final after = ref.read(libraryControllerProvider).asData?.value;
    if (after == null) return;
    final fresh = after.allDocuments
        .where((d) => !known.contains(d.id) && d.folderId == null)
        .map((d) => d.id)
        .toList();
    if (fresh.isNotEmpty) {
      await _controller.moveDocuments(fresh, widget.folderId);
    }
  }

  Future<void> _moveSelected() async {
    final picked = await showMoveToFolderSheet(
      context,
      ref,
      currentFolderId: widget.folderId,
    );
    if (picked == null) return;
    await _controller.moveDocuments(_selected, picked.folderId);
    if (mounted) setState(() => _selected = const {});
  }

  Future<void> _deleteSelected() async {
    final n = _selected.length;
    final ok = await showConfirmDialog(
      context,
      title: 'Delete documents',
      message:
          'Delete $n ${n == 1 ? 'document' : 'documents'} from this device?',
    );
    if (!ok) return;
    for (final id in _selected) {
      await _controller.deleteDocument(id);
    }
    if (mounted) setState(() => _selected = const {});
  }
}
