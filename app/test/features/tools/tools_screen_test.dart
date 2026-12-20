import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/tools/tool_screens.dart';
import 'package:scanit/features/tools/tools_routes.dart';
import 'package:scanit/features/tools/tools_screen.dart';

Widget _app(List<String> pushed, {ThemeData? theme}) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const ToolsScreen()),
      ...toolsRoutes(),
      GoRoute(
        path: '/scanner',
        builder: (_, s) {
          pushed.add(s.uri.toString());
          return const Scaffold(body: Text('Scanner'));
        },
      ),
    ],
  );
  return ProviderScope(
    child: MaterialApp.router(
      theme: theme ?? ScanItTheme.light(),
      routerConfig: router,
    ),
  );
}

void main() {
  testWidgets('shows every section and filters with search', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app([]));
    await tester.pumpAndSettle();

    for (final s in ['SCAN', 'CONVERT', 'EDIT PDF', 'READ']) {
      expect(find.text(s), findsOneWidget);
    }
    expect(find.text('ID card'), findsOneWidget);
    expect(find.text('Merge'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'password');
    await tester.pumpAndSettle();
    expect(find.text('Protect'), findsOneWidget);
    expect(find.text('Merge'), findsNothing);
    expect(find.text('SCAN'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();
    expect(find.textContaining('No tools match'), findsOneWidget);
  });

  testWidgets('every catalog route resolves to a screen', (tester) async {
    final pushed = <String>[];
    final routes = {
      for (final s in kToolSections)
        for (final t in s.tools) t.route,
    };
    for (final route in routes) {
      final router = GoRouter(
        initialLocation: route,
        routes: [
          ...toolsRoutes(),
          GoRoute(
            path: '/scanner',
            builder: (_, s) {
              pushed.add(s.uri.toString());
              return const Scaffold(body: Text('Scanner'));
            },
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(route),
          child: MaterialApp.router(
            theme: ScanItTheme.light(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: route);
      expect(
        find.textContaining('Page Not Found'),
        findsNothing,
        reason: route,
      );
    }
    expect(pushed, contains('/scanner?mode=idCard'));
  });

  testWidgets('tiles open tools and scan modes', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pushed = <String>[];
    await tester.pumpWidget(_app(pushed));
    await tester.pumpAndSettle();

    await tester.tap(find.text('ID card'));
    await tester.pumpAndSettle();
    expect(pushed, ['/scanner?mode=idCard']);
    GoRouter.of(tester.element(find.text('Scanner'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Merge'));
    await tester.pumpAndSettle();
    expect(find.byType(MergeToolScreen), findsOneWidget);
    expect(find.text('Merge PDFs'), findsOneWidget);
  });

  testWidgets('fits a 360dp phone in dark mode', (tester) async {
    tester.view.physicalSize = const Size(1080, 2220);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app([], theme: ScanItTheme.dark()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(ToolsRoutes.officeToPdfOf('word'), '/tools/office-to-pdf?kind=word');
  });
}
