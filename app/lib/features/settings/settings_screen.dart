import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/storage/settings_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../l10n/app_localizations.dart';
import 'storage_analyzer.dart';

/// Offline privacy, appearance, EN/UR language, scan/OCR defaults, and
/// storage management screen matching Screen 9 specification.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final settingsNotifier = ref.read(appSettingsProvider.notifier);
    final usageAsync = ref.watch(storageAnalyzerProvider);
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(ScanItTokens.spaceLg),
            children: [
              _OfflinePrivacyBanner(
                badgeText: l10n.offlineBadge,
                tokens: tokens,
              ),
              const SizedBox(height: ScanItTokens.spaceXl),
              _SettingsSectionCard(
                children: [
                  Text(l10n.settingsTheme, style: textTheme.titleMedium),
                  const SizedBox(height: ScanItTokens.spaceMd),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<AppThemeMode>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: AppThemeMode.system,
                          label: Text(l10n.settingsThemeSystem),
                        ),
                        ButtonSegment(
                          value: AppThemeMode.light,
                          label: Text(l10n.settingsThemeLight),
                        ),
                        ButtonSegment(
                          value: AppThemeMode.dark,
                          label: Text(l10n.settingsThemeDark),
                        ),
                      ],
                      selected: {settings.themeMode},
                      onSelectionChanged: (selection) {
                        if (selection.isNotEmpty) {
                          unawaited(
                            settingsNotifier.update(
                              settings.copyWith(themeMode: selection.first),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: ScanItTokens.spaceLg),
                  const Divider(),
                  const SizedBox(height: ScanItTokens.spaceLg),
                  Text(l10n.settingsLanguage, style: textTheme.titleMedium),
                  const SizedBox(height: ScanItTokens.spaceMd),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: 'en',
                          label: Text(l10n.settingsLanguageEnglish),
                        ),
                        ButtonSegment(
                          value: 'ur',
                          label: Text(l10n.settingsLanguageUrdu),
                        ),
                      ],
                      selected: {settings.localeCode},
                      onSelectionChanged: (selection) {
                        if (selection.isNotEmpty) {
                          unawaited(
                            settingsNotifier.update(
                              settings.copyWith(localeCode: selection.first),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: ScanItTokens.spaceLg),
              _SettingsSectionCard(
                children: [
                  Text(
                    l10n.settingsDefaultQuality,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: ScanItTokens.spaceSm),
                  DropdownButtonFormField<ScanQuality>(
                    initialValue: settings.defaultQuality,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: ScanItTokens.spaceMd,
                        vertical: ScanItTokens.spaceMd,
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: ScanQuality.low,
                        child: Text(l10n.qualityLow),
                      ),
                      DropdownMenuItem(
                        value: ScanQuality.medium,
                        child: Text(l10n.qualityMedium),
                      ),
                      DropdownMenuItem(
                        value: ScanQuality.high,
                        child: Text(l10n.qualityHigh),
                      ),
                      DropdownMenuItem(
                        value: ScanQuality.original,
                        child: Text(l10n.qualityOriginal),
                      ),
                    ],
                    onChanged: (q) {
                      if (q != null) {
                        unawaited(
                          settingsNotifier.update(
                            settings.copyWith(defaultQuality: q),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: ScanItTokens.spaceLg),
                  Text(
                    l10n.settingsDefaultOcrLanguage,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: ScanItTokens.spaceSm),
                  DropdownButtonFormField<OcrLanguage>(
                    initialValue: settings.defaultOcrLanguage,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: ScanItTokens.spaceMd,
                        vertical: ScanItTokens.spaceMd,
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: OcrLanguage.eng,
                        child: Text(l10n.ocrLanguageEnglish),
                      ),
                      DropdownMenuItem(
                        value: OcrLanguage.urd,
                        child: Text(l10n.ocrLanguageUrdu),
                      ),
                      DropdownMenuItem(
                        value: OcrLanguage.engUrd,
                        child: Text(l10n.ocrLanguageBoth),
                      ),
                    ],
                    onChanged: (lang) {
                      if (lang != null) {
                        unawaited(
                          settingsNotifier.update(
                            settings.copyWith(defaultOcrLanguage: lang),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: ScanItTokens.spaceMd),
                  const Divider(),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.settingsAutoEdgeDetect),
                    value: settings.autoEdgeDetect,
                    onChanged: (enabled) {
                      unawaited(
                        settingsNotifier.update(
                          settings.copyWith(autoEdgeDetect: enabled),
                        ),
                      );
                    },
                  ),
                  const Divider(),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.settingsAutoSaveGallery),
                    value: settings.autoSaveToGallery,
                    onChanged: (enabled) {
                      unawaited(
                        settingsNotifier.update(
                          settings.copyWith(autoSaveToGallery: enabled),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: ScanItTokens.spaceLg),
              _StorageSectionCard(
                usageAsync: usageAsync,
                onClearTempCache: (usage) =>
                    _confirmAndClearCache(context, ref, l10n, usage),
              ),
            ],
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

class _OfflinePrivacyBanner extends StatelessWidget {
  const _OfflinePrivacyBanner({required this.badgeText, required this.tokens});

  final String badgeText;
  final ScanItTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ScanItTokens.spaceLg),
      decoration: BoxDecoration(
        color: tokens.brandPrimaryContainer,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusMd),
      ),
      child: Row(
        children: [
          Icon(
            Icons.verified_user_outlined,
            color: tokens.onBrandPrimaryContainer,
            size: 24,
          ),
          const SizedBox(width: ScanItTokens.spaceMd),
          Expanded(
            child: Text(
              badgeText,
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: tokens.onBrandPrimaryContainer),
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(ScanItTokens.spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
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
