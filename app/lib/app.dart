import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/routing/app_router.dart';
import 'core/storage/settings_repository.dart';
import 'core/theme/scanit_theme.dart';
import 'core/widgets/orientation_policy.dart';
import 'features/viewer/open_with_service.dart';
import 'features/viewer/viewer_routes.dart';
import 'l10n/app_localizations.dart';

/// Root ScanIt application widget.
class ScanItApp extends ConsumerStatefulWidget {
  const ScanItApp({super.key});

  @override
  ConsumerState<ScanItApp> createState() => _ScanItAppState();
}

class _ScanItAppState extends ConsumerState<ScanItApp>
    with WidgetsBindingObserver {
  final OpenWithService _openWith = OpenWithService();
  StreamSubscription<String>? _openWithSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    OrientationPolicy.apply();
    _openWithSub = _openWith.files.listen(_openFile);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initial = await _openWith.start();
      if (initial != null && mounted) _openFile(initial);
    });
  }

  void _openFile(String path) {
    if (!mounted || path.isEmpty) return;
    unawaited(ref.read(appRouterProvider).push(ViewerRoutes.filePath(path)));
  }

  @override
  void didChangeMetrics() => OrientationPolicy.apply();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_openWithSub?.cancel());
    _openWith.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final router = ref.watch(appRouterProvider);
    final isRtl = settings.isRtl;

    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      themeMode: settings.themeMode.toFlutterThemeMode(),
      theme: ScanItTheme.light(isRtl: isRtl),
      darkTheme: ScanItTheme.dark(isRtl: isRtl),
      locale: settings.locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
    );
  }
}
