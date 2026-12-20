import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/app.dart';
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/routing/app_router.dart';
import 'package:scanit/core/storage/settings_repository.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/core/theme/scanit_tokens.dart';
import 'package:scanit/core/widgets/adaptive_scaffold.dart';
import 'package:scanit/core/widgets/scanit_ui.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ScanItTheme & ScanItTokens', () {
    test('light and dark tokens match design-system specification', () {
      expect(ScanItTokens.light.bgCanvas, const Color(0xFFF4F6FA));
      expect(ScanItTokens.light.brandPrimary, const Color(0xFF2350E6));
      expect(ScanItTokens.dark.bgCanvas, const Color(0xFF0A0E17));
      expect(ScanItTokens.dark.brandPrimary, const Color(0xFF7C9BFF));

      final lightTheme = ScanItTheme.light();
      final darkTheme = ScanItTheme.dark();
      expect(lightTheme.brightness, Brightness.light);
      expect(darkTheme.brightness, Brightness.dark);
      expect(lightTheme.extension<ScanItTokens>(), ScanItTokens.light);
      expect(darkTheme.extension<ScanItTokens>(), ScanItTokens.dark);

      final rtlTheme = ScanItTheme.light(isRtl: true);
      expect(
        rtlTheme.textTheme.bodyLarge?.fontFamily,
        ScanItTheme.fontFamilyUrdu,
      );
    });
  });

  group('Localization, RTL & AdaptiveScaffold', () {
    testWidgets('renders English LTR and Urdu RTL cleanly', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeRegistryProvider.overrideWithValue(
              const RouteBuilderRegistry(),
            ),
          ],
          child: const ScanItApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ScanIt'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Tools'), findsOneWidget);

      final element = tester.element(find.byType(Scaffold).first);
      expect(Directionality.of(element), TextDirection.ltr);

      // Switch to Urdu RTL via Riverpod notifier
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ScanItApp)),
      );
      await container
          .read(appSettingsProvider.notifier)
          .update(
            const AppSettings(localeCode: 'ur', themeMode: AppThemeMode.dark),
          );
      await tester.pumpAndSettle();

      final urElement = tester.element(find.byType(Scaffold).first);
      expect(Directionality.of(urElement), TextDirection.rtl);
      expect(AppLocalizations.of(urElement).localeName, 'ur');
      expect(find.text('اسکین اِٹ'), findsOneWidget);
      expect(find.text('ہوم'), findsOneWidget);
    });

    testWidgets(
      'AdaptiveScaffold uses ScanItBottomBar on phone and NavigationRail on tablet',
      (tester) async {
        const destinations = [
          AdaptiveDestination(
            label: 'Home',
            iconPath: ScanItIcons.home,
            route: '/home',
          ),
          AdaptiveDestination(
            label: 'Files',
            iconPath: ScanItIcons.files,
            route: '/library',
          ),
          AdaptiveDestination(
            label: 'Tools',
            iconPath: ScanItIcons.tools,
            route: '/tools',
          ),
          AdaptiveDestination(
            label: 'Me',
            iconPath: ScanItIcons.me,
            route: '/settings',
          ),
        ];

        // Phone width (400dp < 600dp)
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: AdaptiveScaffold(
              selectedIndex: 0,
              destinations: destinations,
              onDestinationSelected: (_) {},
              onScanPressed: () {},
              body: const SizedBox.shrink(),
            ),
          ),
        );
        expect(find.byType(ScanItBottomBar), findsOneWidget);
        expect(
          find.byKey(const ValueKey('scanit-scan-button')),
          findsOneWidget,
        );
        for (final label in ['Home', 'Files', 'Tools', 'Me']) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.byType(NavigationRail), findsNothing);

        // Tablet width (800dp >= 600dp)
        tester.view.physicalSize = const Size(800, 1000);
        await tester.pumpWidget(
          MaterialApp(
            home: AdaptiveScaffold(
              selectedIndex: 0,
              destinations: destinations,
              onDestinationSelected: (_) {},
              body: const SizedBox.shrink(),
            ),
          ),
        );
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.byType(ScanItBottomBar), findsNothing);
      },
    );
  });
}
