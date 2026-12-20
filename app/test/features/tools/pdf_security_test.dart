import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:scanit/features/tools/pdf_security.dart';

Future<Uint8List> _samplePdf(int pages) async {
  final doc = pw.Document(title: 'Secret plans');
  for (var i = 0; i < pages; i++) {
    doc.addPage(pw.Page(build: (_) => pw.Text('Confidential page ${i + 1}')));
  }
  return doc.save();
}

void main() {
  test('encrypts with AES-128 and opens only with the password', () async {
    final plain = await _samplePdf(3);
    expect(PdfSecurity.isEncrypted(plain), isFalse);

    final locked = PdfSecurity.encrypt(plain, userPassword: 'open-sesame');
    expect(PdfSecurity.isEncrypted(locked), isTrue);

    // Wrong / missing password is refused.
    expect(
      () => CosDocument.open(locked, password: 'wrong'),
      throwsA(isA<CosPasswordException>()),
    );
    expect(
      () => CosDocument.open(locked),
      throwsA(isA<CosPasswordException>()),
    );

    // Right password opens it with all pages intact.
    final opened = pdoc.PdfDocument.open(locked, password: 'open-sesame');
    expect(opened.pageCount, 3);
    final cos = CosDocument.open(locked, password: 'open-sesame');
    expect(cos.isEncrypted, isTrue);

    // The plain text no longer appears in the file.
    expect(String.fromCharCodes(locked).contains('Secret plans'), isFalse);
  });

  test('owner password also opens the file', () async {
    final locked = PdfSecurity.encrypt(
      await _samplePdf(1),
      userPassword: 'user1',
      ownerPassword: 'owner1',
    );
    expect(CosDocument.open(locked, password: 'owner1').isEncrypted, isTrue);
  });

  test('refuses already-protected or invalid input', () async {
    final locked = PdfSecurity.encrypt(await _samplePdf(1), userPassword: 'a');
    expect(
      () => PdfSecurity.encrypt(locked, userPassword: 'b'),
      throwsA(isA<PdfProtectException>()),
    );
    expect(
      () =>
          PdfSecurity.encrypt(Uint8List.fromList([1, 2, 3]), userPassword: 'b'),
      throwsA(isA<PdfProtectException>()),
    );
    expect(
      () => PdfSecurity.encrypt(locked, userPassword: ''),
      throwsA(isA<PdfProtectException>()),
    );
  });
}
