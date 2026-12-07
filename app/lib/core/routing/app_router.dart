import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../theme/scanit_tokens.dart';
import '../widgets/adaptive_scaffold.dart';
import '../widgets/empty_state_view.dart';

/// Canonical GoRouter path definitions for ScanIt.
abstract final class ScanItRoutes {
  static const String library = '/library';
  static const String scanner = '/scanner';
  static const String crop = '/crop/:docId/:pageId';
  static const String enhance = '/enhance/:docId/:pageId';
  static const String ocr = '/ocr/:docId';
  static const String editor = '/editor/:docId';
  static const String reader = '/reader/:docId';
  static const String settings = '/settings';

  static String cropPath(String docId, String pageId) => '/crop/$docId/$pageId';
  static String enhancePath(String docId, String pageId) =>
      '/enhance/$docId/$pageId';
  static String ocrPath(String docId) => '/ocr/$docId';
  static String editorPath(String docId) => '/editor/$docId';
  static String readerPath(String docId) => '/reader/$docId';
}

/// Extensible builder registry allowing feature milestones to replace
/// placeholder screens cleanly without circular core/feature dependencies.
class RouteBuilderRegistry {
  const RouteBuilderRegistry({
    this.libraryBuilder,
    this.scannerBuilder,
    this.cropBuilder,
    this.enhanceBuilder,
    this.ocrBuilder,
    this.editorBuilder,
    this.readerBuilder,
    this.settingsBuilder,
  });

  final WidgetBuilder? libraryBuilder;
  final WidgetBuilder? scannerBuilder;
  final Widget Function(BuildContext context, String docId, String pageId)?
  cropBuilder;
  final Widget Function(BuildContext context, String docId, String pageId)?
  enhanceBuilder;
  final Widget Function(BuildContext context, String docId)? ocrBuilder;
  final Widget Function(BuildContext context, String docId)? editorBuilder;
  final Widget Function(BuildContext context, String docId)? readerBuilder;
  final WidgetBuilder? settingsBuilder;
}

final routeRegistryProvider = Provider<RouteBuilderRegistry>(
  (ref) => const RouteBuilderRegistry(),
);

final appRouterProvider = Provider<GoRouter>((ref) {
  final registry = ref.watch(routeRegistryProvider);

  return GoRouter(
    initialLocation: ScanItRoutes.library,
    routes: [
      ShellRoute(
        builder: (context, state, child) {
          final l10n = AppLocalizations.of(context);
          final location = state.uri.path;
          final destinations = [
            AdaptiveDestination(
              label: l10n.navLibrary,
              icon: Icons.folder_outlined,
              selectedIcon: Icons.folder,
              route: ScanItRoutes.library,
            ),
            AdaptiveDestination(
              label: l10n.navSettings,
              icon: Icons.settings_outlined,
              selectedIcon: Icons.settings,
              route: ScanItRoutes.settings,
            ),
          ];
          final selectedIndex = location.startsWith(ScanItRoutes.settings)
              ? 1
              : 0;
          return AdaptiveScaffold(
            selectedIndex: selectedIndex,
            destinations: destinations,
            onDestinationSelected: (idx) => context.go(destinations[idx].route),
            floatingActionButton: Semantics(
              label: l10n.actionScanDocument,
              button: true,
              child: FloatingActionButton(
                onPressed: () => context.push(ScanItRoutes.scanner),
                tooltip: l10n.actionScanDocument,
                child: const Icon(Icons.document_scanner_outlined),
              ),
            ),
            body: child,
          );
        },
        routes: [
          GoRoute(
            path: ScanItRoutes.library,
            builder: (context, state) =>
                registry.libraryBuilder?.call(context) ??
                const _LibraryPlaceholderScreen(),
          ),
          GoRoute(
            path: ScanItRoutes.settings,
            builder: (context, state) =>
                registry.settingsBuilder?.call(context) ??
                const _SettingsPlaceholderScreen(),
          ),
        ],
      ),
      GoRoute(
        path: ScanItRoutes.scanner,
        builder: (context, state) {
          final l10n = AppLocalizations.of(context);
          return registry.scannerBuilder?.call(context) ??
              _PlaceholderModuleScreen(title: l10n.navScanner);
        },
      ),
      GoRoute(
        path: ScanItRoutes.crop,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final pageId = state.pathParameters['pageId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.cropBuilder?.call(context, docId, pageId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenCropTitle,
                subtitle: '$docId / $pageId',
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.enhance,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final pageId = state.pathParameters['pageId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.enhanceBuilder?.call(context, docId, pageId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenEnhanceTitle,
                subtitle: '$docId / $pageId',
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.ocr,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.ocrBuilder?.call(context, docId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenOcrTitle,
                subtitle: docId,
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.editor,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.editorBuilder?.call(context, docId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenEditorTitle,
                subtitle: docId,
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.reader,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.readerBuilder?.call(context, docId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenReaderTitle,
                subtitle: docId,
              );
        },
      ),
    ],
  );
});

class _LibraryPlaceholderScreen extends StatelessWidget {
  const _LibraryPlaceholderScreen();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appTitle)),
      body: EmptyStateView(
        title: l10n.emptyLibraryTitle,
        subtitle: l10n.emptyLibrarySubtitle,
        primaryLabel: l10n.actionScanDocument,
        onPrimaryPressed: () => context.push(ScanItRoutes.scanner),
      ),
    );
  }
}

class _SettingsPlaceholderScreen extends StatelessWidget {
  const _SettingsPlaceholderScreen();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: Padding(
        padding: const EdgeInsets.all(ScanItTokens.spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: ScanItTokens.spaceMd,
                vertical: ScanItTokens.spaceSm,
              ),
              decoration: BoxDecoration(
                color: tokens.brandPrimaryContainer,
                borderRadius: BorderRadius.circular(ScanItTokens.radiusFull),
              ),
              child: Text(
                l10n.offlineBadge,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: tokens.onBrandPrimaryContainer),
              ),
            ),
            const SizedBox(height: ScanItTokens.spaceLg),
            Text(l10n.placeholderScreenNotice),
          ],
        ),
      ),
    );
  }
}

class _PlaceholderModuleScreen extends StatelessWidget {
  const _PlaceholderModuleScreen({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: EmptyStateView(
        title: title,
        subtitle: subtitle == null
            ? l10n.placeholderScreenNotice
            : '${l10n.placeholderScreenNotice}\n$subtitle',
      ),
    );
  }
}
