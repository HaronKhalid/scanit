import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/routing/app_router.dart';
import 'core/storage/settings_repository.dart';
import 'core/theme/scanit_theme.dart';
import 'l10n/app_localizations.dart';

/// Root ScanIt application widget.
class ScanItApp extends ConsumerWidget {
  const ScanItApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
