import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/models/models.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../export/export_sheet.dart';
import '../tools/tools_routes.dart';
import '../viewer/open_document.dart';
import 'library_controller.dart';
import 'library_dialogs.dart';
import 'library_ui.dart';
import 'starred_documents.dart';

/// Outcome of the document actions sheet, so callers can refresh or close.
enum DocumentActionResult { none, changed, deleted }

/// Every action offered by the sheet.
enum DocumentAction {
  open,
  rename,
  move,
  duplicate,
  star,
  share,
  edit,
  sign,
  extractText,
  merge,
  split,
  compress,
  protect,
  toWord,
  toPdf,
  details,
  delete,
}

/// Exports/shares a document; defaults to [ExportSheet].
typedef DocumentExportCallback = Future<void> Function(
  ScanDocument document, {
  String? format,
});

/// Tool route with the document preselected (`?docId=`).
String toolRouteFor(String toolPath, String documentId) =>
    Uri(path: toolPath, queryParameters: {'docId': documentId}).toString();

/// Shows the Document actions bottom sheet (design: Document actions) and
/// performs the chosen action. Reused by Home, Files, Folder, Search and the
/// reader.
Future<DocumentActionResult> showDocumentActionsSheet(
  BuildContext context,
  WidgetRef ref,
  ScanDocument document, {
  DocumentExportCallback? onExport,
  bool showOpen = true,
}) async {
  final starred = ref.read(starredDocumentsProvider).contains(document.id);
  final folder = ref
      .read(libraryControllerProvider)
      .asData
      ?.value
      .folderById(document.folderId);
  final action = await showModalBottomSheet<DocumentAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.scanItTokens.bgSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(ScanItTokens.radiusSheet),
      ),
    ),
    builder: (ctx) => DocumentActionsPanel(
      document: document,
      starred: starred,
      folderName: folder?.name,
      showOpen: showOpen,
      onSelected: (a) => Navigator.of(ctx).pop(a),
    ),
  );
  if (action == null || !context.mounted) return DocumentActionResult.none;
  return performDocumentAction(
    context,
    ref,
    document,
    action,
    onExport: onExport,
  );
}

/// Executes [action] for [document]. Exposed for direct use (e.g. reader
/// bottom bar) and tests.
Future<DocumentActionResult> performDocumentAction(
  BuildContext context,
  WidgetRef ref,
  ScanDocument document,
  DocumentAction action, {
  DocumentExportCallback? onExport,
}) async {
  final controller = ref.read(libraryControllerProvider.notifier);

  Future<DocumentActionResult> pushRoute(String route) async {
    await context.push(route);
    await controller.refresh();
    return DocumentActionResult.changed;
  }

  switch (action) {
    case DocumentAction.open:
      await openDocument(context, document);
      await controller.refresh();
      return DocumentActionResult.none;
    case DocumentAction.rename:
      final name = await showTextInputDialog(
        context,
        title: 'Rename document',
        initialValue: document.title,
      );
      if (name == null || name == document.title) {
        return DocumentActionResult.none;
      }
      await controller.renameDocument(document.id, name);
      return DocumentActionResult.changed;
    case DocumentAction.move:
      final picked = await showMoveToFolderSheet(
        context,
        ref,
        currentFolderId: document.folderId,
      );
      if (picked == null) return DocumentActionResult.none;
      await controller.moveDocument(document.id, picked.folderId);
      return DocumentActionResult.changed;
    case DocumentAction.duplicate:
      final copy = await controller.duplicateDocument(document.id);
      if (context.mounted && copy != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Created "${copy.title}"')));
      }
      return DocumentActionResult.changed;
    case DocumentAction.star:
      await ref.read(starredDocumentsProvider.notifier).toggle(document.id);
      return DocumentActionResult.changed;
    case DocumentAction.share:
      if (onExport != null) {
        await onExport(document);
      } else {
        await ExportSheet.show(context, documentId: document.id);
      }
      return DocumentActionResult.none;
    case DocumentAction.toWord:
      if (onExport != null) {
        await onExport(document, format: 'docx');
        return DocumentActionResult.none;
      }
      return pushRoute(toolRouteFor(ToolsRoutes.pdfToWord, document.id));
    case DocumentAction.edit:
      return pushRoute(ScanItRoutes.editorPath(document.id));
    case DocumentAction.sign:
      return pushRoute(toolRouteFor(ToolsRoutes.sign, document.id));
    case DocumentAction.extractText:
      return pushRoute(toolRouteFor(ToolsRoutes.extractText, document.id));
    case DocumentAction.merge:
      return pushRoute(toolRouteFor(ToolsRoutes.merge, document.id));
    case DocumentAction.split:
      return pushRoute(toolRouteFor(ToolsRoutes.split, document.id));
    case DocumentAction.compress:
      return pushRoute(toolRouteFor(ToolsRoutes.compress, document.id));
    case DocumentAction.protect:
      return pushRoute(toolRouteFor(ToolsRoutes.protect, document.id));
    case DocumentAction.toPdf:
      return pushRoute(toolRouteFor(ToolsRoutes.officeToPdf, document.id));
    case DocumentAction.details:
      final folder = ref
          .read(libraryControllerProvider)
          .asData
          ?.value
          .folderById(document.folderId);
      await showDocumentDetailsDialog(context, document, folder?.name);
      return DocumentActionResult.none;
    case DocumentAction.delete:
      final ok = await showConfirmDialog(
        context,
        title: 'Delete document',
        message:
            'Delete "${document.title}" from this device? This can\'t be undone.',
      );
      if (!ok) return DocumentActionResult.none;
      await controller.deleteDocument(document.id);
      await ref.read(starredDocumentsProvider.notifier).remove(document.id);
      return DocumentActionResult.deleted;
  }
}

/// Info dialog with type, pages, size, folder and dates.
Future<void> showDocumentDetailsDialog(
  BuildContext context,
  ScanDocument doc,
  String? folderName,
) {
  final fmt = DateFormat.yMMMd().add_Hm();
  final rows = <(String, String)>[
    ('Type', docTypeLabel(doc)),
    ('Pages', '${doc.pageCount}'),
    ('Size', formatBytes(doc.byteSize)),
    ('Folder', folderName ?? 'No folder'),
    ('Created', fmt.format(doc.createdAt)),
    ('Modified', fmt.format(doc.updatedAt)),
    ('Text recognised', doc.ocrTextCache.trim().isEmpty ? 'No' : 'Yes'),
    ('Stored', 'On this device only'),
  ];
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final tokens = ctx.scanItTokens;
      return AlertDialog(
        title: Text(doc.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 120,
                      child: Text(
                        label,
                        style: TextStyle(color: tokens.textSecondary),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        value,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}

/// The visual content of the actions sheet (testable on its own).
class DocumentActionsPanel extends StatelessWidget {
  const DocumentActionsPanel({
    super.key,
    required this.document,
    required this.onSelected,
    this.starred = false,
    this.folderName,
    this.showOpen = true,
  });

  final ScanDocument document;
  final ValueChanged<DocumentAction> onSelected;
  final bool starred;
  final String? folderName;
  final bool showOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final kind = docKindOf(document);
    final isOffice = kind == DocKind.office;

    final quick = <(DocumentAction, String, String)>[
      (DocumentAction.rename, 'Rename', AppIcons.rename),
      (DocumentAction.move, 'Move', AppIcons.move),
      (DocumentAction.duplicate, 'Duplicate', AppIcons.duplicate),
      (DocumentAction.star, starred ? 'Unstar' : 'Star', AppIcons.star),
    ];
    final items = <(DocumentAction, String, String)>[
      if (showOpen) (DocumentAction.open, 'Open', AppIcons.open),
      (DocumentAction.share, 'Share or export', AppIcons.share),
      if (!isOffice) (DocumentAction.edit, 'Edit pages', AppIcons.rename),
      if (!isOffice) (DocumentAction.sign, 'Sign', AppIcons.sign),
      (DocumentAction.extractText, 'Extract text', AppIcons.extractText),
      if (isOffice) (DocumentAction.toPdf, 'Convert to PDF', AppIcons.word),
      if (!isOffice)
        (DocumentAction.merge, 'Merge with another PDF', AppIcons.mergeWith),
      if (!isOffice && document.pageCount > 1)
        (DocumentAction.split, 'Split into pages', AppIcons.split),
      if (!isOffice)
        (DocumentAction.compress, 'Compress', AppIcons.compressAlt),
      if (!isOffice) (DocumentAction.protect, 'Add password', AppIcons.lock),
      if (!isOffice) (DocumentAction.toWord, 'Convert to Word', AppIcons.word),
      (DocumentAction.details, 'Details', AppIcons.info),
    ];

    final meta = [
      pagesLabel(document.pageCount),
      formatBytes(document.byteSize),
      docTypeLabel(document),
      ?folderName,
    ].join(' · ');

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        child: Column(
          key: const Key('document_actions_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: tokens.borderStrong,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                DocThumbnail(document: document),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        document.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
            const SizedBox(height: 14),
            Row(
              children: [
                for (var i = 0; i < quick.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _QuickAction(
                      label: quick[i].$2,
                      iconPath: quick[i].$3,
                      filledStar: quick[i].$1 == DocumentAction.star && starred,
                      onTap: () => onSelected(quick[i].$1),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < items.length; i++)
              _ActionRow(
                label: items[i].$2,
                iconPath: items[i].$3,
                divider: i > 0,
                onTap: () => onSelected(items[i].$1),
              ),
            _ActionRow(
              label: 'Delete',
              iconPath: AppIcons.trash,
              divider: true,
              destructive: true,
              onTap: () => onSelected(DocumentAction.delete),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 50,
              child: TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: tokens.bgCanvas,
                  foregroundColor: tokens.textPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      ScanItTokens.radiusButton,
                    ),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('Cancel'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.label,
    required this.iconPath,
    required this.onTap,
    this.filledStar = false,
  });

  final String label;
  final String iconPath;
  final VoidCallback onTap;
  final bool filledStar;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Material(
      color: tokens.bgCanvas,
      borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              if (filledStar)
                const ShapeIcon(
                  AppIcons.star,
                  size: 24,
                  color: ScanItTokens.scanOrange,
                  fill: ScanItTokens.scanOrange,
                )
              else
                StrokeIcon(iconPath, color: tokens.brandPrimary),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.label,
    required this.iconPath,
    required this.onTap,
    this.divider = false,
    this.destructive = false,
  });

  final String label;
  final String iconPath;
  final VoidCallback onTap;
  final bool divider;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final color = destructive ? tokens.statusDanger : tokens.textPrimary;
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          border: divider
              ? Border(top: BorderSide(color: tokens.borderSubtle))
              : null,
        ),
        child: Row(
          children: [
            StrokeIcon(
              iconPath,
              size: 22,
              color: destructive ? tokens.statusDanger : tokens.textSecondary,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: destructive ? FontWeight.w600 : FontWeight.w400,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens [doc] and refreshes the library afterwards.
Future<void> openAndRefresh(
  BuildContext context,
  WidgetRef ref,
  ScanDocument doc,
) async {
  await openDocument(context, doc);
  if (!context.mounted) return;
  unawaited(ref.read(libraryControllerProvider.notifier).refresh());
}
