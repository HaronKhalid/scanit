import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import 'library_controller.dart';
import 'library_ui.dart';

/// Single text-field dialog (rename etc.). Returns the trimmed text or null.
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  String? hint,
  String confirmLabel = 'Save',
}) async {
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => _TextInputDialog(
      title: title,
      initialValue: initialValue,
      hint: hint,
      confirmLabel: confirmLabel,
    ),
  );
  final trimmed = result?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.initialValue,
    required this.hint,
    required this.confirmLabel,
  });

  final String title;
  final String initialValue;
  final String? hint;
  final String confirmLabel;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Yes/no confirmation dialog.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  bool destructive = true,
}) async {
  final tokens = context.scanItTokens;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: tokens.statusDanger,
                  foregroundColor: tokens.onStatusDanger,
                )
              : null,
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok ?? false;
}

class _ColorRow extends StatelessWidget {
  const _ColorRow({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final s in folderSwatches)
          Semantics(
            button: true,
            selected: s.value == selected,
            label: 'Folder colour',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onSelected(s.value),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: s.ink,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: s.value == selected
                        ? tokens.textPrimary
                        : Colors.transparent,
                    width: 3,
                  ),
                ),
                child: s.value == selected
                    ? const Center(
                        child: StrokeIcon(
                          AppIcons.check,
                          size: 18,
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : null,
              ),
            ),
          ),
      ],
    );
  }
}

/// "New folder" dialog with name + colour. Returns the created folder.
Future<Folder?> showCreateFolderDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final result = await showDialog<({String name, int color})>(
    context: context,
    builder: (ctx) => const _CreateFolderDialog(),
  );
  if (result == null || result.name.trim().isEmpty) return null;
  return ref
      .read(libraryControllerProvider.notifier)
      .createFolder(result.name, colorHex: result.color);
}

class _CreateFolderDialog extends StatefulWidget {
  const _CreateFolderDialog();

  @override
  State<_CreateFolderDialog> createState() => _CreateFolderDialogState();
}

class _CreateFolderDialogState extends State<_CreateFolderDialog> {
  final TextEditingController _controller = TextEditingController();
  int _color = folderSwatches.first.value;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New folder'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Folder name'),
          ),
          const SizedBox(height: ScanItTokens.spaceLg),
          _ColorRow(
            selected: _color,
            onSelected: (c) => setState(() => _color = c),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context)
                  .pop((name: _controller.text, color: _color)),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Colour picker dialog for an existing folder.
Future<void> showFolderColorDialog(
  BuildContext context,
  WidgetRef ref,
  Folder folder,
) async {
  var color = folder.colorHex;
  final picked = await showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Folder colour'),
        content: _ColorRow(
          selected: color,
          onSelected: (c) => setState(() => color = c),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(color),
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (picked != null) {
    await ref
        .read(libraryControllerProvider.notifier)
        .setFolderColor(folder.id, picked);
  }
}

/// Bottom sheet listing folders. Returns `(folderId: ...)` or null if
/// dismissed; `folderId == null` means "No folder".
Future<({String? folderId})?> showMoveToFolderSheet(
  BuildContext context,
  WidgetRef ref, {
  String? currentFolderId,
}) async {
  final folders =
      ref.read(libraryControllerProvider).asData?.value.folders ?? const [];
  final tokens = context.scanItTokens;
  return showModalBottomSheet<({String? folderId})>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: SectionTitle('Move to folder'),
            ),
            ListTile(
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tokens.bgSurfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: StrokeIcon(
                  ScanItIcons.document,
                  size: 20,
                  color: tokens.textSecondary,
                ),
              ),
              title: const Text('No folder'),
              trailing: currentFolderId == null
                  ? StrokeIcon(AppIcons.check, color: tokens.brandPrimary)
                  : null,
              onTap: () => Navigator.of(ctx).pop((folderId: null)),
            ),
            for (final f in folders)
              ListTile(
                leading: FolderGlyph(colorHex: f.colorHex),
                title: Text(f.name),
                trailing: currentFolderId == f.id
                    ? StrokeIcon(AppIcons.check, color: tokens.brandPrimary)
                    : null,
                onTap: () => Navigator.of(ctx).pop((folderId: f.id)),
              ),
            ListTile(
              leading: StrokeIcon(AppIcons.plus, color: tokens.brandPrimary),
              title: Text(
                'New folder',
                style: TextStyle(
                  color: tokens.brandPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () async {
                final created = await showCreateFolderDialog(ctx, ref);
                if (created != null && ctx.mounted) {
                  Navigator.of(ctx).pop((folderId: created.id));
                }
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// Rename / colour / delete options for a folder. Returns true if deleted.
Future<bool> showFolderOptionsSheet(
  BuildContext context,
  WidgetRef ref,
  Folder folder,
) async {
  final tokens = context.scanItTokens;
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                FolderGlyph(colorHex: folder.colorHex),
                const SizedBox(width: 12),
                Expanded(child: SectionTitle(folder.name)),
              ],
            ),
          ),
          ListTile(
            leading: StrokeIcon(AppIcons.rename, color: tokens.brandPrimary),
            title: const Text('Rename'),
            onTap: () => Navigator.of(ctx).pop('rename'),
          ),
          ListTile(
            leading: StrokeIcon(AppIcons.palette, color: tokens.brandPrimary),
            title: const Text('Change colour'),
            onTap: () => Navigator.of(ctx).pop('color'),
          ),
          ListTile(
            leading: StrokeIcon(AppIcons.trash, color: tokens.statusDanger),
            title: Text(
              'Delete folder',
              style: TextStyle(color: tokens.statusDanger),
            ),
            subtitle: const Text('Documents stay in your library'),
            onTap: () => Navigator.of(ctx).pop('delete'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted) return false;
  final controller = ref.read(libraryControllerProvider.notifier);
  switch (action) {
    case 'rename':
      final name = await showTextInputDialog(
        context,
        title: 'Rename folder',
        initialValue: folder.name,
      );
      if (name != null) await controller.renameFolder(folder.id, name);
    case 'color':
      await showFolderColorDialog(context, ref, folder);
    case 'delete':
      final ok = await showConfirmDialog(
        context,
        title: 'Delete folder',
        message:
            'Delete "${folder.name}"? Its documents will stay in your library.',
      );
      if (ok) {
        await controller.deleteFolder(folder.id);
        return true;
      }
  }
  return false;
}
