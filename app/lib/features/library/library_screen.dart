import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../l10n/app_localizations.dart';
import 'library_controller.dart';

enum _DocMenuAction {
  rename,
  move,
  ocr,
  edit,
  exportPdf,
  exportDocx,
  share,
  delete,
}

/// Home Library screen matching Screen 1 specification, with adaptive
/// phone/tablet layout (`>=600dp` 3-4 col grid + Quick Inspector side pane).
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
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asyncState = ref.watch(libraryControllerProvider);
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isTablet = screenWidth >= ScanItTokens.tabletMediumMin;

    return asyncState.when(
      loading: () => Scaffold(
        appBar: AppBar(title: _BrandTitle(title: l10n.appTitle)),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: _BrandTitle(title: l10n.appTitle)),
        body: EmptyStateView(
          title: l10n.appTitle,
          subtitle: err.toString(),
          primaryLabel: l10n.actionScanDocument,
          onPrimaryPressed: () =>
              ref.read(libraryControllerProvider.notifier).refresh(),
        ),
      ),
      data: (libState) {
        return Scaffold(
          appBar: libState.isSelectionMode
              ? _buildSelectionAppBar(context, l10n, tokens, libState)
              : _buildMainAppBar(context, l10n, tokens, libState),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final showInspector = isTablet && libState.documents.isNotEmpty;
              final inspectorWidth = constraints.maxWidth >= 840
                  ? 340.0
                  : (constraints.maxWidth * 0.35).clamp(220.0, 320.0);

              final mainColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildSearchBar(context, l10n, tokens, libState),
                  _buildFolderStrip(context, l10n, tokens, libState),
                  _buildSortRow(context, l10n, tokens, libState),
                  Expanded(
                    child: _buildDocumentCollection(
                      context,
                      l10n,
                      tokens,
                      libState,
                      isTablet: isTablet,
                      availableWidth: showInspector
                          ? (constraints.maxWidth - inspectorWidth)
                          : constraints.maxWidth,
                    ),
                  ),
                ],
              );

              if (!showInspector) {
                return mainColumn;
              }

              final activeDoc = libState.activeDocument;
              return Row(
                children: [
                  Expanded(child: mainColumn),
                  VerticalDivider(width: 1, color: tokens.borderSubtle),
                  SizedBox(
                    width: inspectorWidth,
                    child: activeDoc == null
                        ? const SizedBox.shrink()
                        : _QuickInspectorPane(
                            key: const Key('library_quick_inspector'),
                            document: activeDoc,
                            folders: libState.folders,
                            onRead: () => unawaited(
                              _pushAndRefresh(
                                ScanItRoutes.readerPath(activeDoc.id),
                              ),
                            ),
                            onEdit: () => unawaited(
                              _pushAndRefresh(
                                ScanItRoutes.editorPath(activeDoc.id),
                              ),
                            ),
                            onOcr: () => unawaited(
                              _pushAndRefresh(
                                ScanItRoutes.ocrPath(activeDoc.id),
                              ),
                            ),
                            onShare: () => _shareOrExport(activeDoc),
                          ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  AppBar _buildMainAppBar(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
    LibraryState libState,
  ) {
    return AppBar(
      title: _BrandTitle(title: l10n.appTitle),
      actions: [
        Semantics(
          label: l10n.actionImportFile,
          button: true,
          child: IconButton(
            onPressed: _handleImport,
            tooltip: l10n.actionImportFile,
            icon: const Icon(Icons.file_upload_outlined),
          ),
        ),
        Semantics(
          label: libState.isGridView ? 'List view' : 'Grid view',
          button: true,
          child: IconButton(
            onPressed: () =>
                ref.read(libraryControllerProvider.notifier).toggleViewMode(),
            tooltip: libState.isGridView ? 'List view' : 'Grid view',
            icon: Icon(
              libState.isGridView
                  ? Icons.view_list_outlined
                  : Icons.grid_view_outlined,
            ),
          ),
        ),
        Semantics(
          label: 'Select documents',
          button: true,
          child: IconButton(
            onPressed: libState.documents.isEmpty
                ? null
                : () => ref
                      .read(libraryControllerProvider.notifier)
                      .toggleDocumentSelection(libState.documents.first.id),
            tooltip: 'Select documents',
            icon: const Icon(Icons.checklist_outlined),
          ),
        ),
      ],
    );
  }

  AppBar _buildSelectionAppBar(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
    LibraryState libState,
  ) {
    final count = libState.selectedDocumentIds.length;
    return AppBar(
      leading: IconButton(
        onPressed: () =>
            ref.read(libraryControllerProvider.notifier).clearSelection(),
        tooltip: l10n.actionCancel,
        icon: const Icon(Icons.close),
      ),
      title: Text('$count selected'),
      actions: [
        IconButton(
          onPressed: () =>
              ref.read(libraryControllerProvider.notifier).selectAllVisible(),
          tooltip: 'Select all',
          icon: const Icon(Icons.select_all),
        ),
        if (count >= 2)
          IconButton(
            onPressed: () => _handleBatchMerge(libState),
            tooltip: 'Merge PDFs',
            icon: const Icon(Icons.merge_type),
          ),
        IconButton(
          onPressed: () => _confirmBatchDelete(libState),
          tooltip: l10n.actionDelete,
          icon: Icon(Icons.delete_outline, color: tokens.statusDanger),
        ),
      ],
    );
  }

  Widget _buildSearchBar(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
    LibraryState libState,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ScanItTokens.spaceLg,
        ScanItTokens.spaceMd,
        ScanItTokens.spaceLg,
        ScanItTokens.spaceSm,
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => unawaited(
          ref.read(libraryControllerProvider.notifier).setSearchQuery(value),
        ),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: l10n.searchHint,
          filled: true,
          fillColor: tokens.bgSurfaceElevated,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: libState.searchQuery.isNotEmpty
              ? IconButton(
                  onPressed: () {
                    _searchController.clear();
                    unawaited(
                      ref
                          .read(libraryControllerProvider.notifier)
                          .setSearchQuery(''),
                    );
                  },
                  tooltip: l10n.actionCancel,
                  icon: const Icon(Icons.clear),
                )
              : null,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusXl),
            borderSide: BorderSide(color: tokens.borderSubtle),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusXl),
            borderSide: BorderSide(color: tokens.borderSubtle),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusXl),
            borderSide: BorderSide(color: tokens.brandPrimary, width: 2),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: ScanItTokens.spaceLg,
            vertical: ScanItTokens.spaceMd,
          ),
        ),
      ),
    );
  }

  Widget _buildFolderStrip(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
    LibraryState libState,
  ) {
    final controller = ref.read(libraryControllerProvider.notifier);

    return SizedBox(
      height: 52,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: ScanItTokens.spaceLg),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
              child: ChoiceChip(
                label: Text(
                  '${l10n.folderAll} (${libState.totalDocumentCount})',
                ),
                selected: libState.selectedFolderId == null,
                selectedColor: tokens.brandPrimary,
                labelStyle: TextStyle(
                  color: libState.selectedFolderId == null
                      ? tokens.onBrandPrimary
                      : tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
                checkmarkColor: tokens.onBrandPrimary,
                onSelected: (_) => unawaited(controller.selectFolder(null)),
              ),
            ),
            for (final folder in libState.folders)
              Padding(
                padding: const EdgeInsets.only(right: ScanItTokens.spaceSm),
                child: GestureDetector(
                  onLongPress: () => _showFolderOptionsSheet(folder),
                  child: ChoiceChip(
                    label: Text(folder.name),
                    selected: libState.selectedFolderId == folder.id,
                    selectedColor: tokens.brandPrimary,
                    labelStyle: TextStyle(
                      color: libState.selectedFolderId == folder.id
                          ? tokens.onBrandPrimary
                          : tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    checkmarkColor: tokens.onBrandPrimary,
                    onSelected: (_) =>
                        unawaited(controller.selectFolder(folder.id)),
                  ),
                ),
              ),
            ActionChip(
              avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
              label: Text('+ ${l10n.newFolder}'),
              onPressed: _showCreateFolderDialog,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSortRow(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
    LibraryState libState,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: ScanItTokens.spaceLg,
        vertical: ScanItTokens.spaceXs,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: ScanItTokens.spaceSm,
        runSpacing: ScanItTokens.spaceXs,
        children: [
          Text(
            l10n.documentCount(libState.documents.length),
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          DropdownButtonHideUnderline(
            child: DropdownButton<DocumentSortOrder>(
              isDense: true,
              value: libState.sortOrder,
              borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
              icon: const Icon(Icons.sort, size: 20),
              onChanged: (order) {
                if (order != null) {
                  unawaited(
                    ref
                        .read(libraryControllerProvider.notifier)
                        .setSortOrder(order),
                  );
                }
              },
              items: [
                DropdownMenuItem(
                  value: DocumentSortOrder.updatedDesc,
                  child: Text(l10n.sortUpdated),
                ),
                DropdownMenuItem(
                  value: DocumentSortOrder.nameAsc,
                  child: Text(l10n.sortName),
                ),
                DropdownMenuItem(
                  value: DocumentSortOrder.sizeDesc,
                  child: Text(l10n.sortSize),
                ),
                DropdownMenuItem(
                  value: DocumentSortOrder.pageCountDesc,
                  child: Text(l10n.sortPages),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDocumentCollection(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
    LibraryState libState, {
    required bool isTablet,
    required double availableWidth,
  }) {
    if (libState.documents.isEmpty) {
      final hasFilter =
          libState.searchQuery.trim().isNotEmpty ||
          libState.selectedFolderId != null;
      if (hasFilter) {
        return EmptyStateView(
          title: l10n.documentCount(0),
          subtitle: l10n.searchHint,
          primaryLabel: l10n.folderAll,
          onPrimaryPressed: () {
            _searchController.clear();
            final ctrl = ref.read(libraryControllerProvider.notifier);
            unawaited(ctrl.selectFolder(null));
            unawaited(ctrl.setSearchQuery(''));
          },
        );
      }

      return EmptyStateView(
        title: l10n.emptyLibraryTitle,
        subtitle: l10n.emptyLibrarySubtitle,
        primaryLabel: l10n.actionScanDocument,
        onPrimaryPressed: () =>
            unawaited(_pushAndRefresh(ScanItRoutes.scanner)),
        secondaryLabel: l10n.actionImportFile,
        onSecondaryPressed: _handleImport,
      );
    }

    if (!libState.isGridView) {
      return ListView.separated(
        padding: const EdgeInsets.all(ScanItTokens.spaceLg),
        itemCount: libState.documents.length,
        separatorBuilder: (_, _) =>
            const SizedBox(height: ScanItTokens.spaceMd),
        itemBuilder: (context, index) {
          final doc = libState.documents[index];
          return _DocumentListTile(
            document: doc,
            isSelected: libState.selectedDocumentIds.contains(doc.id),
            isActive: isTablet && libState.activeDocument?.id == doc.id,
            isSelectionMode: libState.isSelectionMode,
            onTap: () => _onDocumentTap(doc, libState, isTablet: isTablet),
            onLongPress: () => ref
                .read(libraryControllerProvider.notifier)
                .toggleDocumentSelection(doc.id),
            onMenuAction: (action) => _handleDocumentAction(doc, action),
          );
        },
      );
    }

    final cols = isTablet ? (availableWidth >= 680 ? 4 : 3) : 2;
    const spacing = ScanItTokens.spaceMd;
    const horizontalPad = ScanItTokens.spaceLg;
    final usableWidth =
        availableWidth - horizontalPad * 2 - spacing * (cols - 1);
    final itemWidth = (usableWidth / cols).clamp(100.0, 420.0);
    final thumbHeight = itemWidth / ScanItTokens.documentCardAspectRatio;
    final textScale = MediaQuery.textScalerOf(context)
        .scale(1.0)
        .clamp(1.0, 1.6);
    final mainAxisExtent = thumbHeight + (124.0 * textScale);

    return GridView.builder(
      padding: const EdgeInsets.all(horizontalPad),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing,
        mainAxisExtent: mainAxisExtent,
      ),
      itemCount: libState.documents.length,
      itemBuilder: (context, index) {
        final doc = libState.documents[index];
        return _DocumentGridCard(
          document: doc,
          isSelected: libState.selectedDocumentIds.contains(doc.id),
          isActive: isTablet && libState.activeDocument?.id == doc.id,
          isSelectionMode: libState.isSelectionMode,
          onTap: () => _onDocumentTap(doc, libState, isTablet: isTablet),
          onLongPress: () => ref
              .read(libraryControllerProvider.notifier)
              .toggleDocumentSelection(doc.id),
          onMenuAction: (action) => _handleDocumentAction(doc, action),
        );
      },
    );
  }

  Future<void> _pushAndRefresh(String route) async {
    await context.push(route);
    if (!mounted) return;
    await ref.read(libraryControllerProvider.notifier).refresh();
  }

  void _onDocumentTap(
    ScanDocument doc,
    LibraryState libState, {
    required bool isTablet,
  }) {
    final controller = ref.read(libraryControllerProvider.notifier);
    if (libState.isSelectionMode) {
      controller.toggleDocumentSelection(doc.id);
      return;
    }
    if (isTablet) {
      controller.setActiveDocument(doc.id);
      return;
    }
    unawaited(_pushAndRefresh(ScanItRoutes.readerPath(doc.id)));
  }

  Future<void> _handleImport() async {
    if (widget.onImportDocument != null) {
      await widget.onImportDocument!(context);
      if (!mounted) return;
      await ref.read(libraryControllerProvider.notifier).refresh();
      return;
    }
    if (!mounted) return;
    await _pushAndRefresh(ScanItRoutes.scanner);
  }

  Future<void> _handleDocumentAction(
    ScanDocument doc,
    _DocMenuAction action,
  ) async {
    switch (action) {
      case _DocMenuAction.rename:
        await _showRenameDocumentDialog(doc);
      case _DocMenuAction.move:
        await _showMoveDocumentDialog(doc);
      case _DocMenuAction.ocr:
        if (mounted) await _pushAndRefresh(ScanItRoutes.ocrPath(doc.id));
      case _DocMenuAction.edit:
        if (mounted) await _pushAndRefresh(ScanItRoutes.editorPath(doc.id));
      case _DocMenuAction.exportPdf:
        await _shareOrExport(doc, format: 'pdf');
      case _DocMenuAction.exportDocx:
        await _shareOrExport(doc, format: 'docx');
      case _DocMenuAction.share:
        await _shareOrExport(doc);
      case _DocMenuAction.delete:
        await _confirmDeleteDocument(doc);
    }
  }

  Future<void> _shareOrExport(ScanDocument doc, {String? format}) async {
    if (widget.onExportDocument != null) {
      await widget.onExportDocument!(doc, format: format);
      return;
    }

    final vault = ref.read(vaultStorageProvider);
    final repo = ref.read(libraryRepositoryProvider);
    final files = <XFile>[];

    if (doc.sourceType == DocumentSourceType.importedPdf &&
        doc.importedPdfRelPath != null &&
        doc.importedPdfRelPath!.isNotEmpty) {
      final f = await vault.resolveFile(doc.importedPdfRelPath!);
      if (f.existsSync()) files.add(XFile(f.path));
    } else {
      final pages = await repo.getPagesForDocument(doc.id);
      for (final page in pages) {
        final rel = page.processedRelPath.isNotEmpty
            ? page.processedRelPath
            : page.originalRelPath;
        if (rel.isEmpty) continue;
        final f = await vault.resolveFile(rel);
        if (f.existsSync()) files.add(XFile(f.path));
      }
    }

    if (files.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(doc.title)));
      return;
    }

    await SharePlus.instance.share(ShareParams(files: files, text: doc.title));
  }

  Future<void> _handleBatchMerge(LibraryState libState) async {
    final selectedDocs = libState.documents
        .where((d) => libState.selectedDocumentIds.contains(d.id))
        .toList(growable: false);
    if (widget.onMergeDocuments != null) {
      await widget.onMergeDocuments!(selectedDocs);
      if (!mounted) return;
      final notifier = ref.read(libraryControllerProvider.notifier);
      notifier.clearSelection();
      await notifier.refresh();
      return;
    }
    if (selectedDocs.isNotEmpty && mounted) {
      await _pushAndRefresh(ScanItRoutes.editorPath(selectedDocs.first.id));
    }
  }

  Future<void> _confirmBatchDelete(LibraryState libState) async {
    final l10n = AppLocalizations.of(context);
    final count = libState.selectedDocumentIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.actionDelete),
        content: Text('${l10n.actionDelete} ($count)?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.actionDelete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref
          .read(libraryControllerProvider.notifier)
          .deleteSelectedDocuments();
    }
  }

  Future<void> _showCreateFolderDialog() async {
    final l10n = AppLocalizations.of(context);
    final textController = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.newFolder),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: InputDecoration(hintText: l10n.newFolder),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(textController.text),
            child: Text(l10n.actionSave),
          ),
        ],
      ),
    );
    textController.dispose();
    if (name != null && name.trim().isNotEmpty) {
      await ref.read(libraryControllerProvider.notifier).createFolder(name);
    }
  }

  Future<void> _showFolderOptionsSheet(Folder folder) async {
    final l10n = AppLocalizations.of(context);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: Text(l10n.actionRename),
              onTap: () async {
                Navigator.of(ctx).pop();
                await _showRenameFolderDialog(folder);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: context.scanItTokens.statusDanger,
              ),
              title: Text(l10n.actionDelete),
              onTap: () async {
                Navigator.of(ctx).pop();
                await ref
                    .read(libraryControllerProvider.notifier)
                    .deleteFolder(folder.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showRenameFolderDialog(Folder folder) async {
    final l10n = AppLocalizations.of(context);
    final textController = TextEditingController(text: folder.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.actionRename),
        content: TextField(controller: textController, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(textController.text),
            child: Text(l10n.actionSave),
          ),
        ],
      ),
    );
    textController.dispose();
    if (nextName != null && nextName.trim().isNotEmpty) {
      await ref
          .read(libraryControllerProvider.notifier)
          .renameFolder(folder.id, nextName);
    }
  }

  Future<void> _showRenameDocumentDialog(ScanDocument doc) async {
    final l10n = AppLocalizations.of(context);
    final textController = TextEditingController(text: doc.title);
    final nextTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.actionRename),
        content: TextField(controller: textController, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(textController.text),
            child: Text(l10n.actionSave),
          ),
        ],
      ),
    );
    textController.dispose();
    if (nextTitle != null && nextTitle.trim().isNotEmpty) {
      await ref
          .read(libraryControllerProvider.notifier)
          .renameDocument(doc.id, nextTitle);
    }
  }

  Future<void> _showMoveDocumentDialog(ScanDocument doc) async {
    final l10n = AppLocalizations.of(context);
    final folders =
        ref.read(libraryControllerProvider).asData?.value.folders ?? const [];
    final chosen = await showDialog<({bool selected, String? folderId})>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(l10n.actionMove),
        children: [
          SimpleDialogOption(
            onPressed: () =>
                Navigator.of(ctx).pop((selected: true, folderId: null)),
            child: Row(
              children: [
                const Icon(Icons.folder_off_outlined),
                const SizedBox(width: ScanItTokens.spaceMd),
                Text(l10n.folderAll),
              ],
            ),
          ),
          for (final folder in folders)
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.of(ctx).pop((selected: true, folderId: folder.id)),
              child: Row(
                children: [
                  const Icon(Icons.folder_outlined),
                  const SizedBox(width: ScanItTokens.spaceMd),
                  Expanded(child: Text(folder.name)),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen != null && chosen.selected) {
      await ref
          .read(libraryControllerProvider.notifier)
          .moveDocument(doc.id, chosen.folderId);
    }
  }

  Future<void> _confirmDeleteDocument(ScanDocument doc) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.actionDelete),
        content: Text('${l10n.actionDelete} "${doc.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.actionDelete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(libraryControllerProvider.notifier).deleteDocument(doc.id);
    }
  }
}

class _BrandTitle extends StatelessWidget {
  const _BrandTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset('assets/icons/scanit_mark.svg', width: 28, height: 28),
        const SizedBox(width: ScanItTokens.spaceSm),
        Flexible(
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

class _DocumentGridCard extends StatelessWidget {
  const _DocumentGridCard({
    required this.document,
    required this.isSelected,
    required this.isActive,
    required this.isSelectionMode,
    required this.onTap,
    required this.onLongPress,
    required this.onMenuAction,
  });

  final ScanDocument document;
  final bool isSelected;
  final bool isActive;
  final bool isSelectionMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<_DocMenuAction> onMenuAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final hasOcr = document.ocrTextCache.trim().isNotEmpty;

    final borderColor = (isSelected || isActive)
        ? tokens.brandPrimary
        : tokens.borderSubtle;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
        side: BorderSide(
          color: borderColor,
          width: (isSelected || isActive) ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: ScanItTokens.documentCardAspectRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _DocumentThumbnail(relPath: document.thumbnailRelPath),
                  PositionedDirectional(
                    top: ScanItTokens.spaceSm,
                    end: ScanItTokens.spaceSm,
                    child: _BadgePill(
                      label: '${document.pageCount}p',
                      backgroundColor: tokens.bgScrim,
                      foregroundColor: tokens.textInverse,
                    ),
                  ),
                  if (hasOcr)
                    PositionedDirectional(
                      bottom: ScanItTokens.spaceSm,
                      start: ScanItTokens.spaceSm,
                      child: _BadgePill(
                        label: 'OCR',
                        backgroundColor: tokens.brandPrimary,
                        foregroundColor: tokens.onBrandPrimary,
                      ),
                    ),
                  if (isSelectionMode)
                    PositionedDirectional(
                      top: ScanItTokens.spaceSm,
                      start: ScanItTokens.spaceSm,
                      child: Icon(
                        isSelected
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: isSelected
                            ? tokens.brandPrimary
                            : tokens.textInverse,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  ScanItTokens.spaceMd,
                  ScanItTokens.spaceSm,
                  ScanItTokens.spaceXs,
                  ScanItTokens.spaceSm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      document.title,
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _formatDocumentMeta(context, document),
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        _DocumentOverflowMenu(onSelected: onMenuAction),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocumentListTile extends StatelessWidget {
  const _DocumentListTile({
    required this.document,
    required this.isSelected,
    required this.isActive,
    required this.isSelectionMode,
    required this.onTap,
    required this.onLongPress,
    required this.onMenuAction,
  });

  final ScanDocument document;
  final bool isSelected;
  final bool isActive;
  final bool isSelectionMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<_DocMenuAction> onMenuAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final hasOcr = document.ocrTextCache.trim().isNotEmpty;
    final borderColor = (isSelected || isActive)
        ? tokens.brandPrimary
        : tokens.borderSubtle;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
        side: BorderSide(
          color: borderColor,
          width: (isSelected || isActive) ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(ScanItTokens.spaceMd),
          child: Row(
            children: [
              SizedBox(
                width: 54,
                child: AspectRatio(
                  aspectRatio: ScanItTokens.documentCardAspectRatio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
                    child: _DocumentThumbnail(
                      relPath: document.thumbnailRelPath,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: ScanItTokens.spaceMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: ScanItTokens.spaceXs),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _formatDocumentMeta(context, document),
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: ScanItTokens.spaceSm),
                        _BadgePill(
                          label: '${document.pageCount}p',
                          backgroundColor: tokens.bgSurfaceElevated,
                          foregroundColor: tokens.textSecondary,
                        ),
                        if (hasOcr) ...[
                          const SizedBox(width: ScanItTokens.spaceXs),
                          _BadgePill(
                            label: 'OCR',
                            backgroundColor: tokens.brandPrimaryContainer,
                            foregroundColor: tokens.onBrandPrimaryContainer,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (isSelectionMode)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceSm,
                  ),
                  child: Icon(
                    isSelected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: isSelected
                        ? tokens.brandPrimary
                        : tokens.textSecondary,
                  ),
                )
              else
                _DocumentOverflowMenu(onSelected: onMenuAction),
            ],
          ),
        ),
      ),
    );
  }
}

class _DocumentOverflowMenu extends StatelessWidget {
  const _DocumentOverflowMenu({required this.onSelected});

  final ValueChanged<_DocMenuAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<_DocMenuAction>(
      tooltip: l10n.actionEdit,
      icon: const Icon(Icons.more_vert),
      constraints: const BoxConstraints(
        minWidth: ScanItTokens.minTouchTarget,
        minHeight: ScanItTokens.minTouchTarget,
      ),
      onSelected: onSelected,
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _DocMenuAction.rename,
          child: Text(l10n.actionRename),
        ),
        PopupMenuItem(value: _DocMenuAction.move, child: Text(l10n.actionMove)),
        PopupMenuItem(
          value: _DocMenuAction.ocr,
          child: Text(l10n.actionRunOcr),
        ),
        PopupMenuItem(value: _DocMenuAction.edit, child: Text(l10n.actionEdit)),
        PopupMenuItem(
          value: _DocMenuAction.exportPdf,
          child: Text(l10n.actionExportPdf),
        ),
        PopupMenuItem(
          value: _DocMenuAction.exportDocx,
          child: Text(l10n.actionExportDocx),
        ),
        PopupMenuItem(
          value: _DocMenuAction.share,
          child: Text(l10n.actionShare),
        ),
        PopupMenuItem(
          value: _DocMenuAction.delete,
          child: Text(
            l10n.actionDelete,
            style: TextStyle(color: context.scanItTokens.statusDanger),
          ),
        ),
      ],
    );
  }
}

class _DocumentThumbnail extends ConsumerWidget {
  const _DocumentThumbnail({required this.relPath});

  final String? relPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.scanItTokens;
    final path = relPath;
    if (path == null || path.isEmpty) {
      return _PlaceholderThumb(tokens: tokens);
    }

    final vault = ref.watch(vaultStorageProvider);
    return FutureBuilder<File>(
      future: vault.resolveFile(path),
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null || !file.existsSync()) {
          return _PlaceholderThumb(tokens: tokens);
        }
        return Image.file(
          file,
          cacheWidth: 320,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _PlaceholderThumb(tokens: tokens),
        );
      },
    );
  }
}

class _PlaceholderThumb extends StatelessWidget {
  const _PlaceholderThumb({required this.tokens});

  final ScanItTokens tokens;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: tokens.bgSurfaceElevated,
      child: Center(
        child: Icon(
          Icons.description_outlined,
          size: 36,
          color: tokens.textMuted,
        ),
      ),
    );
  }
}

class _BadgePill extends StatelessWidget {
  const _BadgePill({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusXs),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: foregroundColor),
      ),
    );
  }
}

class _QuickInspectorPane extends StatelessWidget {
  const _QuickInspectorPane({
    super.key,
    required this.document,
    required this.folders,
    required this.onRead,
    required this.onEdit,
    required this.onOcr,
    required this.onShare,
  });

  final ScanDocument document;
  final List<Folder> folders;
  final VoidCallback onRead;
  final VoidCallback onEdit;
  final VoidCallback onOcr;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final folderName = folders
        .where((f) => f.id == document.folderId)
        .map((f) => f.name)
        .firstOrNull;
    final isUrdu = Localizations.localeOf(context).languageCode == 'ur';
    final readLabel = isUrdu ? 'پڑھیں' : 'Read';

    return ColoredBox(
      color: tokens.bgSurface,
      child: ListView(
        padding: const EdgeInsets.all(ScanItTokens.spaceLg),
        children: [
          Center(
            child: SizedBox(
              width: 140,
              child: AspectRatio(
                aspectRatio: ScanItTokens.documentCardAspectRatio,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
                  child: _DocumentThumbnail(relPath: document.thumbnailRelPath),
                ),
              ),
            ),
          ),
          const SizedBox(height: ScanItTokens.spaceLg),
          Text(document.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: ScanItTokens.spaceXs),
          Text(
            '${document.pageCount}p · ${_formatDocumentMeta(context, document)}'
            '${folderName != null ? ' · $folderName' : ''}',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (document.ocrTextCache.trim().isNotEmpty) ...[
            const SizedBox(height: ScanItTokens.spaceMd),
            Container(
              padding: const EdgeInsets.all(ScanItTokens.spaceMd),
              decoration: BoxDecoration(
                color: tokens.bgSurfaceElevated,
                borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Text(
                document.ocrTextCache.trim(),
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
          const SizedBox(height: ScanItTokens.spaceLg),
          FilledButton.icon(
            onPressed: onRead,
            icon: const Icon(Icons.menu_book_outlined),
            label: Text(readLabel),
          ),
          const SizedBox(height: ScanItTokens.spaceSm),
          OutlinedButton.icon(
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined),
            label: Text(l10n.actionEdit),
          ),
          const SizedBox(height: ScanItTokens.spaceSm),
          OutlinedButton.icon(
            onPressed: onOcr,
            icon: const Icon(Icons.document_scanner_outlined),
            label: Text(l10n.actionRunOcr),
          ),
          const SizedBox(height: ScanItTokens.spaceSm),
          OutlinedButton.icon(
            onPressed: onShare,
            icon: const Icon(Icons.share_outlined),
            label: Text(l10n.actionShare),
          ),
        ],
      ),
    );
  }
}

String _formatDocumentMeta(BuildContext context, ScanDocument doc) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  final dateStr = DateFormat.MMMd(locale).format(doc.updatedAt);
  final sizeStr = _formatBytes(doc.byteSize);
  return '$dateStr · $sizeStr';
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
