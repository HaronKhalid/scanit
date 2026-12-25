import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/storage/settings_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../../l10n/app_localizations.dart';
import '../home/activity_log.dart';
import '../home/home_routes.dart';
import '../library/library_controller.dart';
import '../library/library_ui.dart';
import 'storage_analyzer.dart';

/// App version shown in About (kept in sync with pubspec `version`).
const String kScanItVersion = '1.1.4';

/// Me & settings (v1.1 design): on-device profile card, scanning and
/// document defaults, theme, EN/UR language, storage analyzer, privacy and
/// about. No accounts: everything lives on this device.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final usageAsync = ref.watch(storageAnalyzerProvider);
    final unread = ref.watch(unreadActivityCountProvider);
    final lib = ref.watch(libraryControllerProvider).asData?.value;
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;

    void save(AppSettings next) => unawaited(notifier.update(next));

    String qualityLabel(ScanQuality q) => switch (q) {
      ScanQuality.low => l10n.qualityLow,
      ScanQuality.medium => l10n.qualityMedium,
      ScanQuality.high => l10n.qualityHigh,
      ScanQuality.original => l10n.qualityOriginal,
    };
    String ocrLabel(OcrLanguage o) => switch (o) {
      OcrLanguage.eng => l10n.ocrLanguageEnglish,
      OcrLanguage.urd => l10n.ocrLanguageUrdu,
      OcrLanguage.engUrd => l10n.ocrLanguageBoth,
    };
    String themeLabel(AppThemeMode m) => switch (m) {
      AppThemeMode.system => l10n.settingsThemeSystem,
      AppThemeMode.light => l10n.settingsThemeLight,
      AppThemeMode.dark => l10n.settingsThemeDark,
    };
    String languageLabel(String code) =>
        code == 'ur' ? l10n.settingsLanguageUrdu : l10n.settingsLanguageEnglish;

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              key: const Key('settings-list'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            l10n.navMe,
                            style: TextStyle(
                              fontFamily: rtl
                                  ? ScanItTheme.fontFamilyUrdu
                                  : ScanItTheme.fontFamilyDisplay,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                      ),
                      HeaderIconButton(
                        iconPath: ScanItIcons.bell,
                        tooltip: 'Notifications',
                        outlined: true,
                        badge: unread > 0,
                        onPressed: () =>
                            unawaited(context.push(HomeRoutes.notifications)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _DeviceProfileCard(
                  documentCount: lib?.totalDocumentCount ?? 0,
                  folderCount: lib?.folders.length ?? 0,
                  usedBytes: usageAsync.asData?.value.totalBytes,
                  badgeText: l10n.offlineBadge,
                ),
                const SizedBox(height: 16),
                _Group(
                  title: 'Scanning',
                  rows: [
                    _NavRow(
                      iconPath: AppIcons.wand,
                      label: l10n.settingsDefaultQuality,
                      value: qualityLabel(settings.defaultQuality),
                      onTap: () async {
                        final q = await _pickOption<ScanQuality>(
                          context,
                          title: l10n.settingsDefaultQuality,
                          current: settings.defaultQuality,
                          options: [
                            for (final q in ScanQuality.values)
                              (q, qualityLabel(q)),
                          ],
                        );
                        if (q != null) {
                          save(settings.copyWith(defaultQuality: q));
                        }
                      },
                    ),
                    _ToggleRow(
                      iconPath: AppIcons.autoCrop,
                      label: l10n.settingsAutoEdgeDetect,
                      subtitle: 'Detect page edges automatically',
                      value: settings.autoEdgeDetect,
                      onChanged: (v) =>
                          save(settings.copyWith(autoEdgeDetect: v)),
                    ),
                    _ToggleRow(
                      iconPath: AppIcons.photo,
                      label: l10n.settingsAutoSaveGallery,
                      subtitle: 'Also keep a copy in your photo gallery',
                      value: settings.autoSaveToGallery,
                      onChanged: (v) =>
                          save(settings.copyWith(autoSaveToGallery: v)),
                    ),
                  ],
                ),
                _Group(
                  title: 'Documents',
                  rows: [
                    _NavRow(
                      iconPath: AppIcons.globe,
                      label: l10n.settingsDefaultOcrLanguage,
                      value: ocrLabel(settings.defaultOcrLanguage),
                      onTap: () async {
                        final o = await _pickOption<OcrLanguage>(
                          context,
                          title: l10n.settingsDefaultOcrLanguage,
                          current: settings.defaultOcrLanguage,
                          options: [
                            for (final o in OcrLanguage.values)
                              (o, ocrLabel(o)),
                          ],
                        );
                        if (o != null) {
                          save(settings.copyWith(defaultOcrLanguage: o));
                        }
                      },
                    ),
                  ],
                ),
                _Group(
                  title: 'App',
                  rows: [
                    _NavRow(
                      iconPath: AppIcons.theme,
                      label: l10n.settingsTheme,
                      value: themeLabel(settings.themeMode),
                      onTap: () async {
                        final m = await _pickOption<AppThemeMode>(
                          context,
                          title: l10n.settingsTheme,
                          current: settings.themeMode,
                          options: [
                            for (final m in AppThemeMode.values)
                              (m, themeLabel(m)),
                          ],
                        );
                        if (m != null) save(settings.copyWith(themeMode: m));
                      },
                    ),
                    _NavRow(
                      iconPath: AppIcons.globe,
                      label: l10n.settingsLanguage,
                      value: languageLabel(settings.localeCode),
                      onTap: () async {
                        final c = await _pickOption<String>(
                          context,
                          title: l10n.settingsLanguage,
                          current: settings.localeCode,
                          options: [
                            ('en', languageLabel('en')),
                            ('ur', languageLabel('ur')),
                          ],
                        );
                        if (c != null) save(settings.copyWith(localeCode: c));
                      },
                    ),
                    _NavRow(
                      iconPath: ScanItIcons.bell,
                      label: 'Notifications',
                      value: unread > 0 ? '$unread new' : 'On device',
                      onTap: () =>
                          unawaited(context.push(HomeRoutes.notifications)),
                    ),
                  ],
                ),
                _StorageSectionCard(
                  usageAsync: usageAsync,
                  onClearTempCache: (usage) =>
                      _confirmAndClearCache(context, ref, l10n, usage),
                ),
                const SizedBox(height: 16),
                const _Group(
                  title: 'Privacy',
                  rows: [
                    _InfoRow(
                      iconPath: AppIcons.shield,
                      label: 'Everything stays on your device',
                      subtitle:
                          'No internet access, no account, no ads or trackers. '
                          'Scans, text and signatures never leave this phone.',
                    ),
                  ],
                ),
                _Group(
                  title: 'About',
                  rows: [
                    _NavRow(
                      iconPath: AppIcons.info,
                      label: 'About ScanIt',
                      value: 'v$kScanItVersion',
                      onTap: () => showAboutDialog(
                        context: context,
                        applicationName: l10n.appTitle,
                        applicationVersion: kScanItVersion,
                        applicationLegalese:
                            'Offline document scanner and reader. '
                            'Your files never leave your device.',
                      ),
                    ),
                    _NavRow(
                      iconPath: ScanItIcons.document,
                      label: 'Open-source licences',
                      value: '',
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: l10n.appTitle,
                        applicationVersion: kScanItVersion,
                      ),
                    ),
                    _NavRow(
                      iconPath: AppIcons.help,
                      label: 'Show the welcome tour',
                      value: '',
                      onTap: () =>
                          unawaited(context.push(HomeRoutes.onboarding)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndClearCache(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    VaultUsageBreakdown usage,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.settingsClearCache),
        content: Text(
          '${l10n.settingsClearCache} (${formatStorageBytes(usage.tempBytes)})?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.settingsClearCache),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final reclaimed = await ref
        .read(storageAnalyzerProvider.notifier)
        .clearTempCache();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${l10n.settingsClearCache}: ${formatStorageBytes(reclaimed)}',
        ),
      ),
    );
  }
}

/// Bottom-sheet single choice picker.
Future<T?> _pickOption<T>(
  BuildContext context, {
  required String title,
  required T current,
  required List<(T, String)> options,
}) {
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final tokens = ctx.scanItTokens;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: SectionTitle(title),
            ),
            for (final (value, label) in options)
              ListTile(
                title: Text(label),
                trailing: value == current
                    ? StrokeIcon(AppIcons.check, color: tokens.brandPrimary)
                    : null,
                onTap: () => Navigator.of(ctx).pop(value),
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

class _DeviceProfileCard extends StatelessWidget {
  const _DeviceProfileCard({
    required this.documentCount,
    required this.folderCount,
    required this.usedBytes,
    required this.badgeText,
  });

  final int documentCount;
  final int folderCount;
  final int? usedBytes;
  final String badgeText;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(
                  color: ScanItTokens.cobalt,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const StrokeIcon(
                  ScanItIcons.me,
                  size: 26,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your library on this device',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$documentCount documents · $folderCount folders'
                      '${usedBytes == null ? '' : ' · ${formatStorageBytes(usedBytes!)}'}',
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
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: tokens.brandPrimaryContainer,
              borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
            ),
            child: Row(
              children: [
                StrokeIcon(
                  AppIcons.shield,
                  size: 18,
                  color: tokens.onBrandPrimaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.onBrandPrimaryContainer,
                    ),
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

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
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
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: tokens.borderSubtle,
                    ),
                  rows[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IconWell extends StatelessWidget {
  const _IconWell(this.iconPath);

  final String iconPath;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: tokens.brandPrimaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: StrokeIcon(
        iconPath,
        size: 20,
        color: tokens.onBrandPrimaryContainer,
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.iconPath,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String iconPath;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              _IconWell(iconPath),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 15, color: tokens.textPrimary),
                ),
              ),
              if (value.isNotEmpty)
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: 14, color: tokens.textSecondary),
                  ),
                ),
              const SizedBox(width: 4),
              StrokeIcon(
                rtl ? AppIcons.chevronLeft : AppIcons.chevronRight,
                size: 18,
                color: tokens.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.iconPath,
    required this.label,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String iconPath;
  final String label;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
        child: Row(
          children: [
            _IconWell(iconPath),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 15, color: tokens.textPrimary),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.iconPath,
    required this.label,
    required this.subtitle,
  });

  final String iconPath;
  final String label;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IconWell(iconPath),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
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

class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ScanItTokens.spaceLg),
      decoration: BoxDecoration(
        color: context.scanItTokens.bgSurface,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _StorageSectionCard extends StatelessWidget {
  const _StorageSectionCard({
    required this.usageAsync,
    required this.onClearTempCache,
  });

  final AsyncValue<VaultUsageBreakdown> usageAsync;
  final ValueChanged<VaultUsageBreakdown> onClearTempCache;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final textTheme = Theme.of(context).textTheme;
    final isUrdu = Localizations.localeOf(context).languageCode == 'ur';

    return _SettingsSectionCard(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.settingsStorageManagement,
                style: textTheme.titleMedium,
              ),
            ),
            if (usageAsync.asData != null)
              Text(
                formatStorageBytes(usageAsync.asData!.value.totalBytes),
                style: textTheme.labelLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        const SizedBox(height: ScanItTokens.spaceMd),
        usageAsync.when(
          loading: () => const Center(
            child: Padding(
              padding: EdgeInsets.all(ScanItTokens.spaceLg),
              child: CircularProgressIndicator(),
            ),
          ),
          error: (err, _) => Text(err.toString(), style: textTheme.bodySmall),
          data: (usage) {
            final segments = [
              _StorageSegment(
                label: isUrdu ? 'اسکینز' : 'Scans',
                bytes: usage.originalsBytes,
                color: tokens.brandPrimary,
              ),
              _StorageSegment(
                label: isUrdu ? 'کیش' : 'Processed Cache',
                bytes: usage.processedAndThumbBytes,
                color: tokens.brandSecondary,
              ),
              _StorageSegment(
                label: isUrdu ? 'برآمدات' : 'Exports',
                bytes: usage.exportsBytes,
                color: tokens.statusInfo,
              ),
              _StorageSegment(
                label: isUrdu ? 'دستخط' : 'Signatures',
                bytes: usage.signaturesBytes,
                color: tokens.statusSuccess,
              ),
              _StorageSegment(
                label: isUrdu ? 'عارضی' : 'Temp',
                bytes: usage.tempBytes,
                color: tokens.statusWarning,
              ),
            ];

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SegmentedStorageBar(
                  segments: segments,
                  totalBytes: usage.totalBytes,
                  emptyColor: tokens.bgSurfaceElevated,
                ),
                const SizedBox(height: ScanItTokens.spaceMd),
                Wrap(
                  spacing: ScanItTokens.spaceMd,
                  runSpacing: ScanItTokens.spaceSm,
                  children: [
                    for (final seg in segments)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: seg.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${seg.label}: ${formatStorageBytes(seg.bytes)}',
                            style: textTheme.bodySmall?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: ScanItTokens.spaceLg),
                OutlinedButton.icon(
                  onPressed: () => onClearTempCache(usage),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.statusDanger,
                    side: BorderSide(color: tokens.statusDanger),
                  ),
                  icon: const Icon(Icons.cleaning_services_outlined),
                  label: Text(
                    '${l10n.settingsClearCache} (${formatStorageBytes(usage.tempBytes)})',
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _StorageSegment {
  const _StorageSegment({
    required this.label,
    required this.bytes,
    required this.color,
  });

  final String label;
  final int bytes;
  final Color color;
}

class _SegmentedStorageBar extends StatelessWidget {
  const _SegmentedStorageBar({
    required this.segments,
    required this.totalBytes,
    required this.emptyColor,
  });

  final List<_StorageSegment> segments;
  final int totalBytes;
  final Color emptyColor;

  @override
  Widget build(BuildContext context) {
    final nonZero = segments.where((s) => s.bytes > 0).toList(growable: false);

    return ClipRRect(
      borderRadius: BorderRadius.circular(ScanItTokens.radiusFull),
      child: SizedBox(
        height: 12,
        child: totalBytes <= 0 || nonZero.isEmpty
            ? ColoredBox(color: emptyColor)
            : Row(
                children: [
                  for (final seg in nonZero)
                    Expanded(
                      flex: seg.bytes,
                      child: ColoredBox(color: seg.color),
                    ),
                ],
              ),
      ),
    );
  }
}
