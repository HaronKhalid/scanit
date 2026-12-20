import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/storage/settings_repository.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../../l10n/app_localizations.dart';
import '../library/document_actions_sheet.dart';
import '../library/library_controller.dart';
import '../library/library_dialogs.dart';
import '../library/library_ui.dart';
import '../library/starred_documents.dart';
import '../scanner/document_importer.dart';
import '../tools/tools_routes.dart';
import 'activity_log.dart';
import 'home_routes.dart';

/// A quick tool shortcut shown on Home.
@immutable
class HomeQuickTool {
  const HomeQuickTool(this.label, this.iconPath, this.route);

  final String label;
  final String iconPath;
  final String route;
}

const List<HomeQuickTool> phoneQuickTools = [
  HomeQuickTool('ID card', AppIcons.idCard, '/scanner?mode=idCard'),
  HomeQuickTool('Extract text', AppIcons.extractText, ToolsRoutes.extractText),
  HomeQuickTool('Sign', AppIcons.sign, ToolsRoutes.sign),
  HomeQuickTool('Merge PDF', AppIcons.merge, ToolsRoutes.merge),
  HomeQuickTool('Compress', AppIcons.compress, ToolsRoutes.compress),
];

const List<HomeQuickTool> dashboardQuickTools = [
  HomeQuickTool('Merge PDF', AppIcons.merge, ToolsRoutes.merge),
  HomeQuickTool('Split PDF', AppIcons.split, ToolsRoutes.split),
  HomeQuickTool('Compress', AppIcons.compress, ToolsRoutes.compress),
  HomeQuickTool('PDF to Word', AppIcons.word, ToolsRoutes.pdfToWord),
  HomeQuickTool('Sign', AppIcons.sign, ToolsRoutes.sign),
  HomeQuickTool('Extract text', AppIcons.extractText, ToolsRoutes.extractText),
];

/// Home tab (v1.1 Home design; Dashboard design at >=600dp).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _onboardingChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_maybeShowOnboarding());
    });
  }

  /// Shows onboarding once, only for brand-new installs (empty library).
  /// Upgrading users with documents are marked as onboarded silently.
  Future<void> _maybeShowOnboarding() async {
    if (_onboardingChecked) return;
    _onboardingChecked = true;
    try {
      final settings = ref.read(settingsRepositoryProvider);
      if (await settings.hasSeenOnboarding()) return;
      if (!mounted) return;
      final lib = await ref.read(libraryControllerProvider.future);
      if (!mounted) return;
      if (lib.totalDocumentCount > 0) {
        await settings.markOnboardingSeen();
        return;
      }
      await context.push(HomeRoutes.onboarding);
    } catch (_) {
      // Library or preferences unavailable: never block Home.
    }
  }

  void _logNewDocuments(LibraryState? prev, LibraryState next) {
    if (prev == null) return;
    final known = prev.allDocuments.map((d) => d.id).toSet();
    final log = ref.read(activityLogProvider.notifier);
    for (final d in next.allDocuments) {
      if (known.contains(d.id)) continue;
      unawaited(
        log.add(
          kind: ActivityKind.documentSaved,
          title: 'Document saved',
          body: '${d.title} · ${pagesLabel(d.pageCount)}',
          documentId: d.id,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<LibraryState>>(libraryControllerProvider, (p, n) {
      final next = n.asData?.value;
      if (next != null) _logNewDocuments(p?.asData?.value, next);
    });
    final lib = ref.watch(libraryControllerProvider).asData?.value;
    final unread = ref.watch(unreadActivityCountProvider);
    final tokens = context.scanItTokens;
    final wide =
        MediaQuery.sizeOf(context).width >= ScanItTokens.tabletMediumMin;
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () =>
              ref.read(libraryControllerProvider.notifier).refresh(),
          child: wide
              ? _Dashboard(lib: lib, unread: unread, actions: this)
              : _PhoneHome(lib: lib, unread: unread, actions: this),
        ),
      ),
    );
  }

  // ---- actions shared by both layouts ----

  Future<void> startScan() async {
    await context.push('/scanner');
    if (!mounted) return;
    await ref.read(libraryControllerProvider.notifier).refresh();
  }

  Future<void> importFromGallery() async {
    final settings = ref.read(appSettingsProvider);
    try {
      final docs = await ref
          .read(documentImporterProvider)
          .importFromGallery(
            quality: settings.defaultQuality,
            autoDetectQuad: settings.autoEdgeDetect,
          );
      if (!mounted) return;
      await ref.read(libraryControllerProvider.notifier).refresh();
      if (!mounted || docs.isEmpty) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Imported "${docs.first.title}"')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Import failed: $e')));
    }
  }

  void openRoute(String route) => unawaited(context.push(route));

  void openDoc(ScanDocument doc) =>
      unawaited(openAndRefresh(context, ref, doc));

  void showActions(ScanDocument doc) =>
      unawaited(showDocumentActionsSheet(context, ref, doc));

  void goFiles() => context.go('/library');

  void goTools() => context.go('/tools');

  void newFolder() => unawaited(showCreateFolderDialog(context, ref));
}

String _countLine(LibraryState? lib) {
  final n = lib?.totalDocumentCount ?? 0;
  return n == 1 ? '1 document on this device' : '$n documents on this device';
}

class _PhoneHome extends ConsumerWidget {
  const _PhoneHome({
    required this.lib,
    required this.unread,
    required this.actions,
  });

  final LibraryState? lib;
  final int unread;
  final _HomeScreenState actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.scanItTokens;
    final l10n = AppLocalizations.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final starred = ref.watch(starredDocumentsProvider);
    final recent = [...?lib?.allDocuments]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return ListView(
      key: const Key('home-scroll'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      l10n.appTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: rtl
                            ? ScanItTheme.fontFamilyUrdu
                            : ScanItTheme.fontFamilyDisplay,
                        fontSize: 16,
                        height: rtl ? 1.2 : 22 / 16,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    Text(
                      _countLine(lib),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 16 / 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              HeaderIconButton(
                key: const Key('home-search'),
                iconPath: ScanItIcons.search,
                tooltip: 'Search documents',
                outlined: true,
                onPressed: () => actions.openRoute(HomeRoutes.search),
              ),
              const SizedBox(width: 10),
              HeaderIconButton(
                key: const Key('home-bell'),
                iconPath: ScanItIcons.bell,
                tooltip: unread > 0
                    ? 'Notifications, $unread new'
                    : 'Notifications',
                outlined: true,
                badge: unread > 0,
                onPressed: () => actions.openRoute(HomeRoutes.notifications),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _ScanCard(
          onScan: () => unawaited(actions.startScan()),
          onImport: () => unawaited(actions.importFromGallery()),
        ),
        const SizedBox(height: 18),
        SectionLabel(
          'Quick tools',
          trailing: GestureDetector(
            onTap: actions.goTools,
            child: Text(
              'All tools',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.brandPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in phoneQuickTools)
              Expanded(
                child: _RoundTool(
                  tool: t,
                  onTap: () => actions.openRoute(t.route),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        SectionTitle(
          'Recent',
          trailing: recent.isEmpty
              ? null
              : LinkButton(label: 'See all', onPressed: actions.goFiles),
        ),
        const SizedBox(height: 10),
        if (lib != null && recent.isEmpty)
          _EmptyHome(actions: actions)
        else
          for (final d in recent.take(5)) ...[
            DocumentRowCard(
              key: ValueKey('home-recent-${d.id}'),
              document: d,
              starred: starred.contains(d.id),
              onTap: () => actions.openDoc(d),
              onMore: () => actions.showActions(d),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }
}

class _ScanCard extends StatelessWidget {
  const _ScanCard({required this.onScan, required this.onImport});

  final VoidCallback onScan;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Semantics(
      container: true,
      label: 'Scan a document',
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: ScanItTokens.cobalt,
          borderRadius: BorderRadius.circular(20),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            PositionedDirectional(
              end: -36,
              top: -40,
              child: Opacity(
                opacity: 0.22,
                child: StrokeIcon(
                  ScanItIcons.scan.replaceAll('M4 12h16', ''),
                  size: 120,
                  strokeWidth: 1.2,
                  color: Colors.white,
                ),
              ),
            ),
            PositionedDirectional(
              end: -36,
              top: 16,
              child: Container(
                width: 104,
                height: 4,
                decoration: BoxDecoration(
                  color: ScanItTokens.scanOrange,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Scan a document',
                  style: TextStyle(
                    fontFamily: rtl ? null : ScanItTheme.fontFamilyDisplay,
                    fontSize: 22,
                    height: 26 / 22,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Auto edge detection, sharp text, saved as PDF',
                  style: TextStyle(
                    fontSize: 13,
                    height: 18 / 13,
                    color: ScanItTokens.cobaltSoft,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 52,
                  child: FilledButton(
                    key: const Key('home-start-scan'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF1A3BB0),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          ScanItTokens.radiusButton,
                        ),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: onScan,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StrokeIcon(
                          ScanItIcons.scan,
                          size: 22,
                          strokeWidth: 1.9,
                          color: ScanItTokens.cobalt,
                        ),
                        SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'Start scan',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF1A3BB0),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          ScanItTokens.radiusButton,
                        ),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: onImport,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StrokeIcon(
                          AppIcons.gallery,
                          size: 20,
                          color: Colors.white,
                        ),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Import from gallery',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundTool extends StatelessWidget {
  const _RoundTool({required this.tool, required this.onTap});

  final HomeQuickTool tool;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Semantics(
      button: true,
      label: tool.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: tokens.bgSurface,
                  shape: BoxShape.circle,
                  border: Border.all(color: tokens.borderSubtle),
                ),
                alignment: Alignment.center,
                child: StrokeIcon(tool.iconPath, color: tokens.brandPrimary),
              ),
              const SizedBox(height: 6),
              Text(
                tool.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  fontSize: 12,
                  height: 14 / 12,
                  fontWeight: FontWeight.w500,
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

class _EmptyHome extends StatelessWidget {
  const _EmptyHome({required this.actions});

  final _HomeScreenState actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    Widget step(String icon, String title, String sub, VoidCallback onTap) =>
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: tokens.brandPrimaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: StrokeIcon(
                    icon,
                    size: 20,
                    color: tokens.onBrandPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      Text(
                        sub,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                StrokeIcon(
                  AppIcons.chevronRight,
                  size: 18,
                  color: tokens.textSecondary,
                ),
              ],
            ),
          ),
        );
    return Container(
      key: const Key('home-empty'),
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        border: Border.all(color: tokens.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'No documents yet',
            style: TextStyle(
              fontFamily: ScanItTheme.fontFamilyDisplay,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Your scans and files stay on this device. Get started:',
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
          const SizedBox(height: 8),
          step(
            ScanItIcons.scan,
            'Scan your first page',
            'Receipts, IDs, notes or whole books',
            () => unawaited(actions.startScan()),
          ),
          step(
            AppIcons.folderOpen,
            'Open a PDF, Word or PowerPoint file',
            'Read documents without other apps',
            () => actions.openRoute(ToolsRoutes.openFile),
          ),
          step(
            AppIcons.gallery,
            'Import photos',
            'Turn gallery images into a PDF',
            () => unawaited(actions.importFromGallery()),
          ),
        ],
      ),
    );
  }
}

/// >=600dp layout per the Web & tablet Dashboard design.
class _Dashboard extends ConsumerWidget {
  const _Dashboard({
    required this.lib,
    required this.unread,
    required this.actions,
  });

  final LibraryState? lib;
  final int unread;
  final _HomeScreenState actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.scanItTokens;
    final l10n = AppLocalizations.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final width = MediaQuery.sizeOf(context).width;
    final recent = [...?lib?.allDocuments]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final folders = lib?.folders ?? const <Folder>[];
    final counts = lib?.folderDocumentCounts ?? const <String, int>{};
    final display = rtl
        ? ScanItTheme.fontFamilyUrdu
        : ScanItTheme.fontFamilyDisplay;
    final toolCols = width >= 1100 ? 6 : 3;

    return ListView(
      key: const Key('home-dashboard'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(28, 16, 28, 40),
      children: [
        Row(
          children: [
            Text(
              l10n.appTitle,
              style: TextStyle(
                fontFamily: display,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: tokens.brandPrimary,
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: ScanItSearchField(
                hint: 'Search documents and text inside scans',
                readOnly: true,
                onTap: () => actions.openRoute(HomeRoutes.search),
              ),
            ),
            const SizedBox(width: 12),
            HeaderIconButton(
              key: const Key('home-bell'),
              iconPath: ScanItIcons.bell,
              tooltip: 'Notifications',
              outlined: true,
              badge: unread > 0,
              onPressed: () => actions.openRoute(HomeRoutes.notifications),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: () => unawaited(actions.importFromGallery()),
              child: const Text('Import'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => unawaited(actions.startScan()),
              child: const Text('New scan'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text(
          'Your documents',
          style: TextStyle(
            fontFamily: display,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            color: tokens.textPrimary,
          ),
        ),
        Text(
          '${lib?.totalDocumentCount ?? 0} documents · ${folders.length} folders · '
          '${formatBytes(lib?.totalBytes ?? 0)} on this device',
          style: TextStyle(fontSize: 14, color: tokens.textSecondary),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
            border: Border.all(color: tokens.borderStrong),
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: tokens.brandPrimaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: StrokeIcon(
                  AppIcons.upload,
                  color: tokens.onBrandPrimaryContainer,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Open PDFs, Word, PowerPoint or images',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Files are read on this device — no other apps or '
                      'internet needed.',
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.tonal(
                onPressed: () => actions.openRoute(ToolsRoutes.openFile),
                child: const Text('Browse files'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SectionTitle(
          'Quick tools',
          trailing: LinkButton(
            label: 'See all tools',
            onPressed: actions.goTools,
          ),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: toolCols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: toolCols == 6 ? 1.1 : 1.6,
          children: [
            for (final t in dashboardQuickTools)
              ToolTile(
                label: t.label,
                iconPath: t.iconPath,
                tint: ScanItTokens.toolConvertTint,
                ink: ScanItTokens.toolConvertInk,
                onTap: () => actions.openRoute(t.route),
              ),
          ],
        ),
        const SizedBox(height: 24),
        SectionTitle(
          'Folders',
          trailing: LinkButton(
            label: 'New folder',
            iconPath: AppIcons.plus,
            onPressed: actions.newFolder,
          ),
        ),
        const SizedBox(height: 10),
        if (folders.isEmpty)
          Text('No folders yet.', style: TextStyle(color: tokens.textSecondary))
        else
          GridView.count(
            crossAxisCount: width >= 1000 ? 4 : 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 3.4,
            children: [
              for (final f in folders)
                FolderTile(
                  folder: f,
                  subtitle: '${counts[f.id] ?? 0} files',
                  onTap: () => actions.openRoute(HomeRoutes.folderPath(f.id)),
                ),
            ],
          ),
        const SizedBox(height: 24),
        SectionTitle(
          'Recent documents',
          trailing: recent.isEmpty
              ? null
              : LinkButton(label: 'View all', onPressed: actions.goFiles),
        ),
        const SizedBox(height: 10),
        if (lib != null && recent.isEmpty)
          _EmptyHome(actions: actions)
        else
          _RecentTable(
            docs: recent.take(8).toList(),
            lib: lib,
            actions: actions,
          ),
      ],
    );
  }
}

class _RecentTable extends StatelessWidget {
  const _RecentTable({
    required this.docs,
    required this.lib,
    required this.actions,
  });

  final List<ScanDocument> docs;
  final LibraryState? lib;
  final _HomeScreenState actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final head = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.6,
      color: tokens.textSecondary,
    );
    final cell = TextStyle(fontSize: 14, color: tokens.textSecondary);
    return Container(
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        border: Border.all(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(flex: 5, child: Text('NAME', style: head)),
                Expanded(child: Text('PAGES', style: head)),
                Expanded(flex: 2, child: Text('FOLDER', style: head)),
                Expanded(flex: 2, child: Text('MODIFIED', style: head)),
                Expanded(child: Text('SIZE', style: head)),
                const SizedBox(width: 48),
              ],
            ),
          ),
          for (final d in docs)
            InkWell(
              onTap: () => actions.openDoc(d),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: tokens.borderSubtle)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Row(
                        children: [
                          DocThumbnail(document: d, width: 30, height: 38),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              d.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: Text('${d.pageCount}', style: cell)),
                    Expanded(
                      flex: 2,
                      child: Text(
                        lib?.folderById(d.folderId)?.name ?? 'Unsorted',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: cell,
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        friendlyDate(d.updatedAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: cell,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        formatBytes(d.byteSize),
                        maxLines: 1,
                        style: cell,
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      child: IconButton(
                        tooltip: 'More options for ${d.title}',
                        onPressed: () => actions.showActions(d),
                        icon: StrokeIcon(
                          AppIcons.dotsVertical,
                          size: 20,
                          strokeWidth: 3.6,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
