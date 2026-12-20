import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/storage/settings_repository.dart';
import 'package:scanit/features/home/activity_log.dart';
import 'package:scanit/features/home/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../library/library_test_harness.dart';

void main() {
  final fx = LibraryFixture();

  setUp(fx.setUp);
  tearDown(fx.tearDown);

  testWidgets('new user: empty Home and onboarding shown exactly once', (
    tester,
  ) async {
    usePhoneSize(tester);
    await tester.pumpWidget(fx.app(const HomeScreen()));
    await pumpIo(tester, until: find.text('Auto edge detection'));

    // Onboarding pushed on first frame for a brand-new install.
    expect(find.text('Auto edge detection'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await pumpIo(
      tester,
      steps: 20,
      until: find.text('Open PDFs, Word and slides'),
    );
    expect(find.text('Open PDFs, Word and slides'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await pumpIo(tester, until: find.byKey(const Key('home-empty')));

    expect(find.byKey(const Key('home-empty')), findsOneWidget);
    expect(find.text('ScanIt'), findsOneWidget);
    expect(find.text('0 documents on this device'), findsOneWidget);
    expect(find.text('Start scan'), findsOneWidget);
    expect(find.text('Merge PDF'), findsOneWidget);

    final seen = await tester.runAsync(
      () => SettingsRepository().hasSeenOnboarding(),
    );
    expect(seen, isTrue);

    // A fresh app start does not show onboarding again.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(fx.app(const HomeScreen()));
    await pumpIo(tester, steps: 40, until: find.byKey(const Key('home-empty')));
    expect(find.text('Auto edge detection'), findsNothing);
  });

  testWidgets('populated Home lists recent docs, badge and logs new docs', (
    tester,
  ) async {
    usePhoneSize(tester);
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(fx.app(const HomeScreen()));
    await pumpIo(tester, until: find.text('Monthly Utility Bill'));

    expect(find.text('3 documents on this device'), findsOneWidget);
    expect(find.text('Rental Contract'), findsOneWidget);
    expect(find.text('Passport Photo'), findsOneWidget);
    expect(find.text('See all'), findsOneWidget);
    // Existing library -> no onboarding, flagged as seen.
    expect(find.text('Auto edge detection'), findsNothing);
    expect(find.byKey(const ValueKey('header-badge-dot')), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    await tester.runAsync(
      () => container
          .read(activityLogProvider.notifier)
          .add(kind: ActivityKind.ocrFinished, title: 'OCR finished'),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('header-badge-dot')), findsOneWidget);

    // Quick tool opens the tool route.
    await tester.tap(find.text('Compress'));
    await pumpIo(tester, steps: 20, until: find.text('Tool compress'));
    expect(fx.pushed.last, '/tools/compress');
  });

  testWidgets('tablet dashboard renders without overflow', (tester) async {
    usePhoneSize(tester, const Size(1024, 800));
    SharedPreferences.setMockInitialValues({
      SettingsRepository.onboardingKey: true,
    });
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(fx.app(const HomeScreen()));
    await pumpIo(tester, until: find.text('Monthly Utility Bill'));
    expect(find.byKey(const Key('home-dashboard')), findsOneWidget);
    expect(find.text('Your documents'), findsOneWidget);
    expect(find.text('Quick tools'), findsOneWidget);
    expect(find.text('ScanIt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark mode renders Home and Files without errors', (
    tester,
  ) async {
    usePhoneSize(tester, const Size(360, 780));
    SharedPreferences.setMockInitialValues({
      SettingsRepository.onboardingKey: true,
    });
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(
      fx.app(const HomeScreen(), themeMode: ThemeMode.dark),
    );
    await pumpIo(tester, until: find.text('Monthly Utility Bill'));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('See all'));
    await pumpIo(tester, steps: 5);
    expect(tester.takeException(), isNull);
  });
}
