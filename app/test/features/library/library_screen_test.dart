import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/library/library_screen.dart';
import 'package:scanit/features/library/starred_documents.dart';

import 'library_test_harness.dart';

void main() {
  final fx = LibraryFixture();

  setUp(fx.setUp);
  tearDown(fx.tearDown);

  testWidgets('empty library shows Files header and empty state', (
    tester,
  ) async {
    usePhoneSize(tester);
    await tester.pumpWidget(fx.app(const LibraryScreen()));
    await pumpIo(tester, until: find.text('No documents yet'));

    expect(find.text('Files'), findsOneWidget);
    expect(find.text('No documents yet'), findsOneWidget);
    expect(find.text('Scan Document'), findsOneWidget);
    expect(find.text('Folders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('folders, filter chips, list view and folder create', (
    tester,
  ) async {
    usePhoneSize(tester);
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(fx.app(const LibraryScreen()));
    await pumpIo(tester, until: find.text('Monthly Utility Bill'));

    expect(find.text('Invoices'), findsOneWidget);
    expect(find.text('1 file'), findsOneWidget);
    expect(find.text('Rental Contract'), findsOneWidget);
    expect(find.text('Passport Photo'), findsOneWidget);
    expect(find.text('JPG'), findsOneWidget);

    // Images filter shows only the imported image.
    await tester.tap(find.byKey(const ValueKey('files-filter-images')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Passport Photo'), findsOneWidget);
    expect(find.text('Rental Contract'), findsNothing);

    // PDF filter shows the scans.
    await tester.tap(find.byKey(const ValueKey('files-filter-pdf')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Passport Photo'), findsNothing);
    expect(find.text('Rental Contract'), findsOneWidget);

    // Starred filter uses the local starred store.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LibraryScreen)),
    );
    await tester.runAsync(
      () => container.read(starredDocumentsProvider.notifier).toggle('d2'),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('files-filter-starred')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('files-filter-starred')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Rental Contract'), findsOneWidget);
    expect(find.text('Monthly Utility Bill'), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('files-filter-all')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('files-filter-all')));
    await tester.pump(const Duration(milliseconds: 100));

    // List view.
    await tester.tap(find.byKey(const Key('files-view-toggle')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('doc-row-d1')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Create folder.
    await tester.tap(find.byKey(const Key('files-new-folder')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Passports',
    );
    await tester.tap(find.text('Save'));
    await pumpIo(tester, untilGone: find.byType(AlertDialog));
    await pumpIo(tester, until: find.text('Passports'));
    expect(find.text('Passports'), findsOneWidget);
  });

  testWidgets('multi-select merges and deletes documents', (tester) async {
    usePhoneSize(tester);
    await tester.runAsync(fx.seed);
    List<ScanDocument>? merged;
    await tester.pumpWidget(
      fx.app(LibraryScreen(onMergeDocuments: (docs) async => merged = docs)),
    );
    await pumpIo(tester, until: find.text('Monthly Utility Bill'));

    await tester.longPress(find.text('Monthly Utility Bill'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.text('Rental Contract'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('Merge'));
    await pumpIo(tester, untilGone: find.text('2 selected'));
    expect(merged?.map((d) => d.id).toSet(), {'d1', 'd2'});

    // Select one, delete with confirmation.
    await tester.longPress(find.text('Passport Photo'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Delete'));
    await pumpIo(tester, steps: 20, until: find.byType(AlertDialog));
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete'),
      ),
    );
    await pumpIo(tester, untilGone: find.text('Passport Photo'));
    expect(find.text('Passport Photo'), findsNothing);
    expect(find.text('Rental Contract'), findsOneWidget);
  });

  testWidgets('360dp phone and tablet widths render without overflow', (
    tester,
  ) async {
    usePhoneSize(tester, const Size(360, 780));
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(fx.app(const LibraryScreen()));
    await pumpIo(tester, until: find.text('Monthly Utility Bill'));
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(900, 800);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Monthly Utility Bill'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
