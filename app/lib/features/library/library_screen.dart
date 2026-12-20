import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/storage/library_repository.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/scanit_ui.dart';
import '../../l10n/app_localizations.dart';
import '../export/export_sheet.dart';
import '../home/home_routes.dart';
import 'document_actions_sheet.dart';
import 'library_controller.dart';
import 'library_dialogs.dart';
import 'library_ui.dart';
import 'starred_documents.dart';

/// Filter chips on the Files screen.
enum FilesFilter {
  all('All'),
  pdf('PDF'),
  images('Images'),
  docs('Docs'),
  starred('Starred');

  const FilesFilter(this.label);
  final String label;

  bool matches(ScanDocument doc, Set<String> starredIds) => switch (this) {
    FilesFilter.all => true,
    FilesFilter.pdf => docKindOf(doc) == DocKind.pdf,
    FilesFilter.images => docKindOf(doc) == DocKind.image,
    FilesFilter.docs => docKindOf(doc) == DocKind.office,
    FilesFilter.starred => starredIds.contains(doc.id),
  };
}

String sortOrderLabel(DocumentSortOrder order) => switch (order) {
  DocumentSortOrder.updatedDesc => 'Last modified',
  DocumentSortOrder.nameAsc => 'Name A–Z',
  DocumentSortOrder.sizeDesc => 'Largest first',
  DocumentSortOrder.pageCountDesc => 'Most pages',
};

/// Files tab (v1.1 "Files" design): filter chips, folders grid, documents
/// grid/list, sort, multi-select (merge / move / export / delete) and import.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    this.onImportDocument,
    this.onExportDocument,
    this.onMergeDocuments,
  });

  final Future<void> Function(BuildContext context)? onImportDocument;
  final Future<void> Function(ScanDocument document, {String? format})?
  onExportDocument;
  final Future<void> Function(List<ScanDocument> documents)? onMergeDocuments;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  FilesFilter _filter = FilesFilter.all;

  LibraryController get _controller =>
      ref.read(libraryControllerProvider.notifier);

  @override
  Widget build(BuildContext context) {
    final asyncState = ref.watch(libraryControllerProvider);
    final tokens = context.scanItTokens;
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        bottom: false,
        child: asyncState.when(
          loading: () => Column(
            children: [
              _header(context, null),
              const Expanded(child: Center(child: CircularProgressIndicator())),
            ],
          ),
          error: (err, _) => Column(
            children: [
              _header(context, null),
              Expanded(
                child: EmptyStateView(
                  title: 'Could not open your library',
                  subtitle: err.toString(),
                  primaryLabel: 'Try again',
                  onPrimaryPressed: () => unawaited(_controller.refresh()),
                ),
              ),
            ],
          ),
          data: (lib) => _buildData(context, lib),
        ),
      ),
      bottomNavigationBar: asyncState.asData?.value.isSelectionMode == true
          ? _selectionBar(asyncState.asData!.value)
          : null,
    );
  }

  Widget _buildData(BuildContext context, LibraryState lib) {
    final l10n = AppLocalizations.of(context);
    final starred = ref.watch(starredDocumentsProvider);
    final width = MediaQuery.sizeOf(context).width;
    final gutter = width >= ScanItTokens.tabletMediumMin ? 24.0 : 20.0;
    final docs = lib.allDocuments
        .where((d) => _filter.matches(d, starred))
        .toList(growable: false);
    final counts = lib.folderDocumentCounts;
    final folderCols = width >= 1000 ? 4 : (width >= 600 ? 3 : 2);
    final docCols = (width / 190).floor().clamp(2, 6);

    final slivers = <Widget>[
      SliverToBoxAdapter(child: _header(context, lib)),
      SliverToBoxAdapter(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Row(
            children: [
              for (final f in FilesFilter.values) ...[
                if (f != FilesFilter.values.first) const SizedBox(width: 8),
                PillChip(
                  key: ValueKey('files-filter-${f.name}'),
                  label: f.label,
                  selected: f == _filter,
                  onTap: () => setState(() => _filter = f),
                ),
              ],
            ],
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 18)),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverToBoxAdapter(
          child: SectionTitle(
            'Folders',
            trailing: LinkButton(
              key: const Key('files-new-folder'),
              label: 'New folder',
              iconPath: AppIcons.plus,
              onPressed: () => unawaited(showCreateFolderDialog(context, ref)),
            ),
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 10)),
      if (lib.folders.isEmpty)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverToBoxAdapter(child: _noFoldersHint(context)),
        )
      else
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: folderCols,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 64,
            ),
            delegate: SliverChildBuilderDelegate((context, i) {
              final folder = lib.folders[i];
              final n = counts[folder.id] ?? 0;
              return FolderTile(
                folder: folder,
                subtitle: n == 1 ? '1 file' : '$n files',
                onTap: () =>
                    unawaited(context.push(HomeRoutes.folderPath(folder.id))),
                onLongPress: () =>
                    unawaited(showFolderOptionsSheet(context, ref, folder)),
              );
            }, childCount: lib.folders.length),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 18)),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverToBoxAdapter(
          child: SectionTitle(
            _filter == FilesFilter.all
                ? 'All documents'
                : '${_filter.label} (${docs.length})',
            trailing: _sortMenu(context, lib),
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 10)),
    ];

    if (lib.allDocuments.isEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: EmptyStateView(
            title: l10n.emptyLibraryTitle,
            subtitle: l10n.emptyLibrarySubtitle,
            primaryLabel: l10n.actionScanDocument,
            onPrimaryPressed: () =>
                unawaited(_pushAndRefresh(ScanItRoutes.scanner)),
            secondaryLabel: 'Import file',
            onSecondaryPressed: () => unawaited(_handleImport()),
          ),
        ),
      );
    } else if (docs.isEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
            child: Text(
              _filter == FilesFilter.starred
                  ? 'No starred documents yet. Star a document from its menu.'
                  : 'No ${_filter.label.toLowerCase()} documents on this device.',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.scanItTokens.textSecondary),
            ),
          ),
        ),
      );
    } else if (lib.isGridView) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: docCols,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 196,
            ),
            delegate: SliverChildBuilderDelegate((context, i) {
              final doc = docs[i];
              return DocumentGridCard(
                key: ValueKey('doc-grid-${doc.id}'),
                document: doc,
                selectionMode: lib.isSelectionMode,
                selected: lib.selectedDocumentIds.contains(doc.id),
                starred: starred.contains(doc.id),
                onTap: () => _onDocTap(doc, lib),
                onLongPress: () => _controller.toggleDocumentSelection(doc.id),
                onMore: () => unawaited(_showActions(doc)),
              );
            }, childCount: docs.length),
          ),
        ),
      );
    } else {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverList.separated(
            itemCount: docs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final doc = docs[i];
              final folder = lib.folderById(doc.folderId);
              return DocumentRowCard(
                key: ValueKey('doc-row-${doc.id}'),
                document: doc,
                meta:
                    '${pagesLabel(doc.pageCount)} · ${friendlyDate(doc.updatedAt)}'
                    '${folder == null ? '' : ' · ${folder.name}'}',
                trailingText: width >= 420 ? formatBytes(doc.byteSize) : null,
                selectionMode: lib.isSelectionMode,
                selected: lib.selectedDocumentIds.contains(doc.id),
                starred: starred.contains(doc.id),
                onTap: () => _onDocTap(doc, lib),
                onLongPress: () => _controller.toggleDocumentSelection(doc.id),
                onMore: () => unawaited(_showActions(doc)),
              );
            },
          ),
        ),
      );
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 32)));

    return RefreshIndicator(
      onRefresh: _controller.refresh,
      child: CustomScrollView(
        key: const Key('files-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: slivers,
      ),
    );
  }

  Widget _header(BuildContext context, LibraryState? lib) {
    final tokens = context.scanItTokens;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = width >= ScanItTokens.tabletMediumMin ? 24.0 : 20.0;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    if (lib != null && lib.isSelectionMode) {
      final visible = lib.allDocuments
          .where((d) => _filter.matches(d, ref.read(starredDocumentsProvider)))
          .map((d) => d.id)
          .toSet();
      final allSelected = visible.every(lib.selectedDocumentIds.contains);
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter - 10, 12, gutter - 6, 12),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              HeaderIconButton(
                iconPath: AppIcons.close,
                tooltip: 'Cancel selection',
                onPressed: _controller.clearSelection,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '${lib.selectedDocumentIds.length} selected',
                  style: TextStyle(
                    fontFamily: rtl ? null : ScanItTheme.fontFamilyDisplay,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _controller.selectDocuments(
                  allSelected ? const {} : visible,
                ),
                child: Text(allSelected ? 'Select none' : 'Select all'),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 12, gutter - 8, 12),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  AppLocalizations.of(context).navFiles,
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
              ),
            ),
            HeaderIconButton(
              iconPath: ScanItIcons.search,
              tooltip: 'Search documents',
              onPressed: () => unawaited(context.push(HomeRoutes.search)),
            ),
            HeaderIconButton(
              iconPath: AppIcons.upload,
              tooltip: 'Import file',
              onPressed: () => unawaited(_handleImport()),
            ),
            HeaderIconButton(
              key: const Key('files-view-toggle'),
              iconPath: (lib?.isGridView ?? true)
                  ? AppIcons.list
                  : ScanItIcons.tools,
              tooltip: (lib?.isGridView ?? true)
                  ? 'Switch to list view'
                  : 'Switch to grid view',
              onPressed: lib == null ? null : _controller.toggleViewMode,
            ),
            HeaderIconButton(
              key: const Key('files-select'),
              iconPath: AppIcons.select,
              tooltip: 'Select documents',
              onPressed: lib == null || lib.allDocuments.isEmpty
                  ? null
                  : () {
                      final first = lib.allDocuments.firstWhere(
                        (d) => _filter.matches(
                          d,
                          ref.read(starredDocumentsProvider),
                        ),
                        orElse: () => lib.allDocuments.first,
                      );
                      _controller.toggleDocumentSelection(first.id);
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _sortMenu(BuildContext context, LibraryState lib) {
    final tokens = context.scanItTokens;
    return PopupMenuButton<DocumentSortOrder>(
      tooltip: 'Sort documents',
      initialValue: lib.sortOrder,
      onSelected: (o) => unawaited(_controller.setSortOrder(o)),
      itemBuilder: (_) => [
        for (final o in DocumentSortOrder.values)
          PopupMenuItem(value: o, child: Text(sortOrderLabel(o))),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StrokeIcon(AppIcons.sort, size: 16, color: tokens.textSecondary),
            const SizedBox(width: 4),
            Text(
              sortOrderLabel(lib.sortOrder),
              style: TextStyle(fontSize: 13, color: tokens.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _noFoldersHint(BuildContext context) {
    final tokens = context.scanItTokens;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        border: Border.all(color: tokens.borderStrong),
      ),
      child: Row(
        children: [
          FolderGlyph(colorHex: folderSwatches.first.value),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Group receipts, IDs and work papers into folders.',
              style: TextStyle(fontSize: 13, color: tokens.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _selectionBar(LibraryState lib) {
    final selected = lib.allDocuments
        .where((d) => lib.selectedDocumentIds.contains(d.id))
        .toList(growable: false);
    return SelectionActionBar(
      actions: [
        SelectionAction(
          label: 'Merge',
          iconPath: AppIcons.merge,
          onTap: selected.length >= 2
              ? () => unawaited(_mergeSelected(selected))
              : null,
        ),
        SelectionAction(
          label: 'Move',
          iconPath: AppIcons.move,
          onTap: () => unawaited(_moveSelected(selected)),
        ),
        SelectionAction(
          label: 'Export',
          iconPath: AppIcons.share,
          onTap: selected.length == 1
              ? () => unawaited(_export(selected.single))
              : null,
        ),
        SelectionAction(
          label: 'Delete',
          iconPath: AppIcons.trash,
          destructive: true,
          onTap: () => unawaited(_deleteSelected(selected.length)),
        ),
      ],
    );
  }

  void _onDocTap(ScanDocument doc, LibraryState lib) {
    if (lib.isSelectionMode) {
      _controller.toggleDocumentSelection(doc.id);
      return;
    }
    unawaited(openAndRefresh(context, ref, doc));
  }

  Future<void> _showActions(ScanDocument doc) async {
    await showDocumentActionsSheet(
      context,
      ref,
      doc,
      onExport: widget.onExportDocument,
    );
  }

  Future<void> _pushAndRefresh(String route) async {
    await context.push(route);
    if (!mounted) return;
    await _controller.refresh();
  }

  Future<void> _handleImport() async {
    if (widget.onImportDocument != null) {
      await widget.onImportDocument!(context);
      if (!mounted) return;
      await _controller.refresh();
      return;
    }
    await _pushAndRefresh(ScanItRoutes.scanner);
  }

  Future<void> _export(ScanDocument doc) async {
    if (widget.onExportDocument != null) {
      await widget.onExportDocument!(doc);
    } else {
      await ExportSheet.show(context, documentId: doc.id);
    }
  }

  Future<void> _mergeSelected(List<ScanDocument> docs) async {
    if (widget.onMergeDocuments != null) {
      await widget.onMergeDocuments!(docs);
    }
    if (!mounted) return;
    _controller.clearSelection();
    await _controller.refresh();
  }

  Future<void> _moveSelected(List<ScanDocument> docs) async {
    final picked = await showMoveToFolderSheet(context, ref);
    if (picked == null) return;
    await _controller.moveDocuments(docs.map((d) => d.id), picked.folderId);
  }

  Future<void> _deleteSelected(int count) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete documents',
      message:
          'Delete $count ${count == 1 ? 'document' : 'documents'} from this device?',
    );
    if (ok) await _controller.deleteSelectedDocuments();
  }
}
