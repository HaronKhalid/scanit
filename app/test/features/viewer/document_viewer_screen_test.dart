import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/viewer/document_viewer_screen.dart';
import 'package:scanit/features/viewer/office_model.dart';
import 'package:scanit/features/viewer/office_parser.dart';
import 'package:scanit/features/viewer/office_render.dart';

import 'office_fixtures.dart';

Widget _host(Widget child, {Size size = const Size(400, 800)}) {
  return ProviderScope(
    child: MediaQuery(
      data: MediaQueryData(size: size),
      child: MaterialApp(theme: ScanItTheme.light(), home: child),
    ),
  );
}

void main() {
  testWidgets('DOCX renders paged paper with a page counter and search', (
    tester,
  ) async {
    final doc = OfficeParser.parse(buildDocx(), OfficeFormat.docx);
    await tester.pumpWidget(
      _host(DocumentViewerScreen(preloaded: doc, preloadedTitle: 'Report')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Report'), findsOneWidget);
    expect(find.textContaining('DOCX'), findsOneWidget);
    expect(find.byType(PaperPage), findsWidgets);
    expect(find.text('Page 1 of 2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('viewer-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('viewer-search-field')),
      'item',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2'), findsOneWidget);

    await tester.tap(find.byTooltip('Next match'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('viewer-search-field')),
      'zzz-nothing',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('0 results'), findsOneWidget);
  });

  testWidgets('PPTX shows slides and opens presentation mode', (tester) async {
    final doc = OfficeParser.parse(buildPptx(), OfficeFormat.pptx);
    await tester.pumpWidget(
      _host(DocumentViewerScreen(preloaded: doc, preloadedTitle: 'Deck')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SlideView), findsWidgets);
    expect(find.text('Slide 1 of 2'), findsOneWidget);

    await tester.tap(find.text('Present'));
    await tester.pumpAndSettle();
    expect(find.byType(SlidePresentation), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('XLSX shows a grid with sheet tabs', (tester) async {
    final doc = OfficeParser.parse(buildXlsx(), OfficeFormat.xlsx);
    await tester.pumpWidget(
      _host(DocumentViewerScreen(preloaded: doc, preloadedTitle: 'Budget')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SheetGrid), findsOneWidget);
    expect(find.text('Rent (May)'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Notes'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Notes'));
    await tester.pumpAndSettle();
    expect(find.text('Second sheet'), findsOneWidget);

    // Searching jumps to the sheet that contains the match.
    await tester.tap(find.byKey(const ValueKey('viewer-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('viewer-search-field')),
      'rent',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.byType(SheetGrid), findsOneWidget);
  });

  testWidgets('opens a real .docx file from disk', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('viewer_file'),
    );
    addTearDown(() => dir!.deleteSync(recursive: true));
    final file = File('${dir!.path}/Quarterly.docx')
      ..writeAsBytesSync(buildDocx());
    await tester.pumpWidget(_host(DocumentViewerScreen(filePath: file.path)));
    for (var i = 0; i < 100 && find.byType(PaperPage).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(find.byType(PaperPage), findsWidgets);
    expect(find.text('Quarterly'), findsOneWidget);
    expect(find.textContaining('DOCX'), findsOneWidget);
  });

  testWidgets('missing files show a friendly error state', (tester) async {
    await tester.pumpWidget(
      _host(const DocumentViewerScreen(filePath: '/no/such/file.docx')),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('viewer-error')), findsOneWidget);
    expect(find.text("Can't open this file"), findsOneWidget);
  });

  testWidgets('fits a 360dp wide phone without overflow', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 740 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final doc = OfficeParser.parse(buildDocx(), OfficeFormat.docx);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ScanItTheme.dark(),
          home: DocumentViewerScreen(
            preloaded: doc,
            preloadedTitle: 'A very long document title that must ellipsize',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
