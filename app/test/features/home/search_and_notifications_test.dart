import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/home/activity_log.dart';
import 'package:scanit/features/home/notifications_screen.dart';
import 'package:scanit/features/home/recent_searches.dart';
import 'package:scanit/features/home/search_screen.dart';
import 'package:scanit/features/library/folder_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../library/library_test_harness.dart';

void main() {
  final fx = LibraryFixture();

  setUp(fx.setUp);
  tearDown(fx.tearDown);

  test('searchDocuments ranks title hits before text hits with snippet', () {
    final now = DateTime(2026, 12, 1);
    ScanDocument doc(String id, String title, String text) => ScanDocument(
      id: id,
      title: title,
      sourceType: DocumentSourceType.scan,
      pageCount: 1,
      byteSize: 1,
      ocrTextCache: text,
      createdAt: now,
      updatedAt: now,
    );
    final hits = searchDocuments([
      doc('a', 'Rental agreement', 'the monthly invoice total is due'),
      doc('b', 'Invoice #4821', ''),
      doc('c', 'Notes', 'nothing here'),
    ], 'invoice');
    expect(hits.map((h) => h.document.id), ['b', 'a']);
    expect(hits[0].titleMatch, isTrue);
    expect(hits[1].snippetMatch, 'invoice');
    expect(hits[1].snippetBefore, 'the monthly ');
  });

  testWidgets('search finds titles and OCR text, saves recent searches', (
    tester,
  ) async {
    usePhoneSize(tester);
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(
      fx.app(const SearchScreen(initialQuery: 'Passport')),
    );
    await pumpIo(
      tester,
      until: find.textContaining('1 result', findRichText: true),
    );

    await tester.enterText(
      find.byKey(const Key('search-field')),
      'electricity',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('1 result', findRichText: true), findsOneWidget);
    expect(find.text('Monthly Utility Bill'), findsOneWidget);
    expect(find.textContaining('Found in page text'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('search-field')), 'rental');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('1 result', findRichText: true), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpIo(tester, steps: 10);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchScreen)),
    );
    expect(container.read(recentSearchesProvider), ['rental']);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs?.getStringList(RecentSearchesNotifier.prefsKey), ['rental']);
    expect(find.text('RECENT SEARCHES'), findsOneWidget);
  });

  testWidgets('notifications: list, mark all read, clear', (tester) async {
    usePhoneSize(tester);
    await tester.pumpWidget(fx.app(const NotificationsScreen()));
    await pumpIo(tester, steps: 10);
    expect(find.text("You're all caught up"), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(NotificationsScreen)),
    );
    final log = container.read(activityLogProvider.notifier);
    await tester.runAsync(() async {
      await log.add(
        kind: ActivityKind.documentSaved,
        title: 'Scan saved',
        body: 'Rental agreement · 3 pages',
        documentId: 'missing',
      );
      await log.add(
        kind: ActivityKind.tip,
        title: 'Tip: Batch mode',
        body: 'Scan a whole book in one go.',
        at: DateTime.now().subtract(const Duration(days: 3)),
      );
    });
    await tester.pump();
    expect(find.text('Scan saved'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('EARLIER'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(container.read(unreadActivityCountProvider), 2);

    await tester.tap(find.text('Mark all read'));
    await pumpIo(tester, steps: 5);
    expect(container.read(unreadActivityCountProvider), 0);

    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(
      prefs?.getString(ActivityLogNotifier.prefsKey),
      contains('Scan saved'),
    );

    await tester.tap(find.byTooltip('Clear all'));
    await pumpIo(tester, steps: 5);
    expect(find.text("You're all caught up"), findsOneWidget);
  });

  testWidgets('folder screen lists its documents with search', (tester) async {
    usePhoneSize(tester);
    await tester.runAsync(fx.seed);
    await tester.runAsync(() => fx.repo.moveDocumentToFolder('d2', 'f1'));
    await tester.pumpWidget(fx.app(const FolderScreen(folderId: 'f1')));
    await pumpIo(tester, until: find.text('Rental Contract'));

    expect(find.text('Invoices'), findsOneWidget);
    expect(find.textContaining('2 documents'), findsOneWidget);
    expect(find.text('Monthly Utility Bill'), findsOneWidget);
    expect(find.text('Passport Photo'), findsNothing);
    expect(find.text('Scan into this folder'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'rental');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Monthly Utility Bill'), findsNothing);
    expect(find.text('Rental Contract'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
