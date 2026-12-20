import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/tools/pdf_security.dart';
import 'package:scanit/features/tools/tool_output_service.dart';
import 'package:scanit/features/tools/tool_screens.dart';

import '../library/library_test_harness.dart';

void main() {
  final fx = LibraryFixture();
  setUp(fx.setUp);
  tearDown(fx.tearDown);

  Future<ScanDocument> seedPdf(int pages) async {
    final doc = pw.Document();
    for (var i = 0; i < pages; i++) {
      doc.addPage(pw.Page(build: (_) => pw.Text('Page ${i + 1}')));
    }
    final bytes = await doc.save();
    final rel = fx.vault.importedPdfRelPath('pdf1');
    await fx.vault.writeBytesAtomic(rel, bytes);
    final now = DateTime.now();
    final scan = ScanDocument(
      id: 'pdf1',
      title: 'Contract',
      sourceType: DocumentSourceType.importedPdf,
      importedPdfRelPath: rel,
      pageCount: pages,
      byteSize: bytes.length,
      createdAt: now,
      updatedAt: now,
    );
    await fx.repo.insertDocumentWithPages(scan, const []);
    return scan;
  }

  Widget host(Widget child) => ProviderScope(
    overrides: fx.overrides,
    child: MaterialApp(theme: ScanItTheme.light(), home: child),
  );

  testWidgets('Split extracts the chosen pages into a new library PDF', (
    tester,
  ) async {
    usePhoneSize(tester);
    await tester.runAsync(() => seedPdf(5));
    await tester.pumpWidget(host(const SplitToolScreen(docId: 'pdf1')));
    await pumpIo(tester, until: find.text('Contract'));
    expect(find.text('Contract'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('split-pages')), '2-3, 5');
    await tester.tap(find.byKey(const ValueKey('tool-action')));
    await pumpIo(tester, steps: 300, until: find.text('Pages extracted'));
    expect(find.text('Pages extracted'), findsOneWidget);

    final docs = await tester.runAsync(() => fx.repo.listDocuments());
    final created = docs!.firstWhere((d) => d.id != 'pdf1');
    expect(created.title, 'Contract (pages 2-3,5)');
    expect(created.pageCount, 3);
  });

  testWidgets('Split rejects out-of-range pages with a message', (
    tester,
  ) async {
    usePhoneSize(tester);
    await tester.runAsync(() => seedPdf(2));
    await tester.pumpWidget(host(const SplitToolScreen(docId: 'pdf1')));
    await pumpIo(tester, until: find.text('Contract'));
    await tester.enterText(find.byKey(const ValueKey('split-pages')), '4');
    await tester.tap(find.byKey(const ValueKey('tool-action')));
    await pumpIo(tester, until: find.byType(SnackBar));
    expect(find.textContaining('outside this document'), findsOneWidget);
  });

  testWidgets('Protect writes an AES-encrypted copy', (tester) async {
    usePhoneSize(tester);
    await tester.runAsync(() => seedPdf(2));
    await tester.pumpWidget(host(const ProtectToolScreen(docId: 'pdf1')));
    await pumpIo(tester, until: find.text('Contract'));

    await tester.enterText(
      find.byKey(const ValueKey('protect-password')),
      'Secret#2026',
    );
    await tester.enterText(
      find.byKey(const ValueKey('protect-confirm')),
      'Secret#2026',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tool-action')));
    await pumpIo(tester, steps: 300, until: find.text('PDF protected'));
    expect(find.text('PDF protected'), findsOneWidget);

    final locked = fx.tempDir
        .listSync(recursive: true)
        .whereType<File>()
        .firstWhere((f) => f.path.endsWith('(protected).pdf'));
    final bytes = locked.readAsBytesSync();
    expect(PdfSecurity.isEncrypted(bytes), isTrue);
    expect(() => CosDocument.open(bytes), throwsA(isA<CosPasswordException>()));
    expect(pdoc.PdfDocument.open(bytes, password: 'Secret#2026').pageCount, 2);
  });

  testWidgets('Protect requires matching passwords', (tester) async {
    usePhoneSize(tester);
    await tester.runAsync(() => seedPdf(1));
    await tester.pumpWidget(host(const ProtectToolScreen(docId: 'pdf1')));
    await pumpIo(tester, until: find.text('Contract'));
    await tester.enterText(
      find.byKey(const ValueKey('protect-password')),
      'abcd1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('protect-confirm')),
      'abcd2',
    );
    await tester.pump();
    expect(find.text('Passwords do not match'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tool-action')));
    await pumpIo(tester, until: find.byType(SnackBar));
    expect(find.text('The passwords do not match.'), findsOneWidget);
  });

  test('safeFileName is used for temp outputs', () {
    expect(safeFileName('Q1/Q2 report'), 'Q1_Q2 report');
  });
}
