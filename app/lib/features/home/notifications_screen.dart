import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/storage/library_repository.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../library/library_ui.dart';
import '../viewer/open_document.dart';
import 'activity_log.dart';

String _iconFor(ActivityKind kind) => switch (kind) {
  ActivityKind.documentSaved => AppIcons.rename,
  ActivityKind.ocrFinished => AppIcons.ocrDone,
  ActivityKind.toolOutput => ScanItIcons.tools,
  ActivityKind.exportReady => AppIcons.share,
  ActivityKind.storageTip => AppIcons.storage,
  ActivityKind.tip => AppIcons.bulb,
};

String relativeTime(DateTime t, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(t);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24 && current.day == t.day) return '${diff.inHours} h ago';
  return friendlyDate(t, now: current, withTime: false);
}

/// Notifications (design: Notifications): the offline, on-device activity
/// feed grouped into Today / Earlier with mark-all-read and clear.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.scanItTokens;
    final entries = ref.watch(activityLogProvider);
    final unread = entries.where((e) => !e.read).length;
    final now = DateTime.now();
    final today = entries
        .where(
          (e) =>
              e.createdAt.year == now.year &&
              e.createdAt.month == now.month &&
              e.createdAt.day == now.day,
        )
        .toList();
    final earlier = entries.where((e) => !today.contains(e)).toList();
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final notifier = ref.read(activityLogProvider.notifier);

    Widget group(String title, List<ActivityEntry> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
              color: tokens.textSecondary,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++)
                _EntryRow(entry: items[i], divider: i > 0),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
    );

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  HeaderIconButton(
                    iconPath: rtl ? AppIcons.chevronRight : ScanItIcons.back,
                    tooltip: 'Back',
                    onPressed: () => context.pop(),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Notifications',
                      style: TextStyle(
                        fontFamily: rtl ? null : ScanItTheme.fontFamilyDisplay,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: unread == 0
                        ? null
                        : () => unawaited(notifier.markAllRead()),
                    child: const Text('Mark all read'),
                  ),
                  if (entries.isNotEmpty)
                    HeaderIconButton(
                      iconPath: AppIcons.trash,
                      tooltip: 'Clear all',
                      onPressed: () => unawaited(notifier.clear()),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (entries.isEmpty)
              const _EmptyFeed()
            else ...[
              if (today.isNotEmpty) group('Today', today),
              if (earlier.isNotEmpty) group('Earlier', earlier),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  'Activity is recorded only on this device.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: tokens.textMuted),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EntryRow extends ConsumerWidget {
  const _EntryRow({required this.entry, required this.divider});

  final ActivityEntry entry;
  final bool divider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.scanItTokens;
    final warn = entry.kind == ActivityKind.storageTip;
    final neutral = entry.kind == ActivityKind.tip;
    final hasAction = entry.documentId != null || entry.route != null;
    final tileBg = neutral
        ? tokens.bgCanvas
        : (warn
              ? tokens.brandSecondaryContainer
              : tokens.brandPrimaryContainer);
    final ink = neutral
        ? tokens.textSecondary
        : (warn
              ? tokens.onBrandSecondaryContainer
              : tokens.onBrandPrimaryContainer);

    Future<void> act() async {
      unawaited(ref.read(activityLogProvider.notifier).markRead(entry.id));
      if (entry.documentId != null) {
        final doc = await ref
            .read(libraryRepositoryProvider)
            .getDocument(entry.documentId!);
        if (!context.mounted) return;
        if (doc == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('That document was deleted.')),
          );
          return;
        }
        await openDocument(context, doc);
      } else if (entry.route != null) {
        await context.push(entry.route!);
      }
    }

    return InkWell(
      onTap: () => unawaited(
        hasAction
            ? act()
            : ref.read(activityLogProvider.notifier).markRead(entry.id),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: warn
              ? tokens.brandSecondaryContainer.withValues(alpha: 0.35)
              : null,
          border: divider
              ? Border(top: BorderSide(color: tokens.borderSubtle))
              : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: tileBg,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: StrokeIcon(_iconFor(entry.kind), size: 22, color: ink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      fontWeight: entry.read
                          ? FontWeight.w500
                          : FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  if (entry.body.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        entry.body,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    relativeTime(entry.createdAt),
                    style: TextStyle(fontSize: 12, color: tokens.textMuted),
                  ),
                  if (hasAction)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: SizedBox(
                        height: 40,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: warn
                                ? tokens.brandSecondaryContainer
                                : tokens.brandPrimary,
                            foregroundColor: warn
                                ? tokens.onBrandSecondaryContainer
                                : tokens.onBrandPrimary,
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                ScanItTokens.radiusButton,
                              ),
                            ),
                          ),
                          onPressed: () => unawaited(act()),
                          child: Text(entry.actionLabel ?? 'Open'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!entry.read)
              Semantics(
                label: 'Unread',
                child: Container(
                  margin: const EdgeInsets.only(top: 6, left: 8),
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: tokens.brandPrimary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyFeed extends StatelessWidget {
  const _EmptyFeed();

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        border: Border.all(color: tokens.borderStrong),
      ),
      child: Row(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: tokens.brandPrimaryContainer,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: StrokeIcon(
              ScanItIcons.bell,
              size: 34,
              strokeWidth: 2,
              color: tokens.brandPrimary,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "You're all caught up",
                  style: TextStyle(
                    fontFamily: ScanItTheme.fontFamilyDisplay,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "We'll list here when a scan is saved or text extraction "
                  'finishes.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
