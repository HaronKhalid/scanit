import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/library/document_actions_sheet.dart';
import 'package:scanit/features/library/library_controller.dart';
import 'package:scanit/features/library/library_screen.dart';
import 'package:scanit/features/library/library_ui.dart';

import 'library_test_harness.dart';

void main() {
  final fx = LibraryFixture();

  setUp(fx.setUp);
  tearDown(fx.tearDown);

  Future<void> openSheetFor(WidgetTester tester, String title) async {
    await tester.tap(find.byTooltip('More options for $title'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const Key('document_actions_sheet')), findsOneWidget);
  }

  testWidgets('sheet lists actions and renames a document', (tester) async {
    usePhoneSize(tester, const Size(400, 1000));
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(fx.app(const LibraryScreen()));
    await pumpIo(tester, until: find.text('Rental Contract'));

    await openSheetFor(tester, 'Rental Contract');
    for (final label in [
      'Rename',
      'Move',
      'Duplicate',
      'Star',
      'Open',
      'Share or export',
      'Sign',
      'Extract text',
      'Compress',
      'Add password',
      'Details',
      'Delete',
    ]) {
      expect(
        find.descendant(
          of: find.byKey(const Key('document_actions_sheet')),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: label,
      );
    }
    expect(find.text('2 pages · 800.0 KB · PDF'), findsOneWidget);

    await tester.tap(find.text('Rename'));
    await pumpIo(tester, steps: 20, until: find.byType(AlertDialog));
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Lease 2026',
    );
    await tester.tap(find.text('Save'));
    await pumpIo(tester, untilGone: find.byType(AlertDialog));
    await pumpIo(tester, until: find.text('Lease 2026'));
    expect(find.text('Lease 2026'), findsOneWidget);
  });

  testWidgets('duplicate creates a copy; delete removes it', (tester) async {
    usePhoneSize(tester, const Size(400, 1000));
    await tester.runAsync(fx.seed);
    await tester.pumpWidget(fx.app(const LibraryScreen()));
    await pumpIo(tester, until: find.text('Rental Contract'));

    await openSheetFor(tester, 'Rental Contract');
    await tester.tap(find.text('Duplicate'));
    await pumpIo(tester, until: find.text('Rental Contract (copy)'));
    expect(find.text('Rental Contract (copy)'), findsOneWidget);

    await openSheetFor(tester, 'Rental Contract (copy)');
    await tester.ensureVisible(find.text('Delete').last);
    await tester.tap(find.text('Delete').last);
    await pumpIo(tester, steps: 20, until: find.byType(AlertDialog));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete'),
      ),
    );
    await pumpIo(tester, untilGone: find.text('Rental Contract (copy)'));
    expect(find.text('Rental Contract (copy)'), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LibraryScreen)),
    );
    expect(
      container.read(libraryControllerProvider).requireValue.totalDocumentCount,
      3,
    );
  });

  testWidgets('office documents get Convert to PDF instead of PDF tools', (
    tester,
  ) async {
    final now = DateTime(2026, 12, 1);
    final doc = ScanDocument(
      id: 'o1',
      title: 'Slides',
      sourceType: DocumentSourceType.importedPdf,
      importedPdfRelPath: 'docs/o1/source.pptx',
      pageCount: 4,
      byteSize: 2048,
      createdAt: now,
      updatedAt: now,
    );
    expect(docKindOf(doc), DocKind.office);
    expect(docTypeLabel(doc), 'PPTX');
    final selected = <DocumentAction>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DocumentActionsPanel(document: doc, onSelected: selected.add),
        ),
      ),
    );
    expect(find.text('Convert to PDF'), findsOneWidget);
    expect(find.text('Compress'), findsNothing);
    await tester.tap(find.text('Details'));
    expect(selected, [DocumentAction.details]);
  });
}
