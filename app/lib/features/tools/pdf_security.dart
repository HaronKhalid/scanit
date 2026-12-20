import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;
import 'package:pdf_cos/pdf_cos.dart';

/// Thrown when a PDF cannot be password-protected.
class PdfProtectException implements Exception {
  const PdfProtectException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Encrypts PDFs with the PDF Standard Security Handler
/// (V4 / R4, AES-128 for strings and streams), fully on device.
///
/// The document is rewritten from scratch: every object reachable from the
/// catalog is copied, renumbered and encrypted with its own per-object key
/// by `pdf_cos`'s [StandardSecurityHandler]. The result opens in any PDF
/// reader after entering [userPassword].
abstract final class PdfSecurity {
  static const List<int> _padding = [
    0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, //
    0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08, //
    0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, //
    0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
  ];

  /// All permissions granted (print, copy, edit) – the password protects
  /// opening the file.
  static const int _permissions = -4;

  /// Returns true when [bytes] is an encrypted PDF.
  static bool isEncrypted(Uint8List bytes) {
    try {
      return CosDocument.open(bytes).isEncrypted;
    } on CosPasswordException {
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Returns an encrypted copy of [pdfBytes].
  static Uint8List encrypt(
    Uint8List pdfBytes, {
    required String userPassword,
    String? ownerPassword,
    math.Random? random,
  }) {
    if (userPassword.isEmpty) {
      throw const PdfProtectException('Enter a password.');
    }
    final CosDocument source;
    try {
      source = CosDocument.open(pdfBytes);
    } on CosPasswordException {
      throw const PdfProtectException(
        'This PDF is already password-protected.',
      );
    } catch (_) {
      throw const PdfProtectException('This PDF could not be read.');
    }
    if (source.isEncrypted) {
      throw const PdfProtectException(
        'This PDF is already password-protected.',
      );
    }
    final rootRef = source.trailer['Root'];
    if (rootRef is! CosReference) {
      throw const PdfProtectException('This PDF has no document catalog.');
    }

    // 1. Copy the reachable object graph with fresh object numbers.
    final copier = _GraphCopier(source);
    final newRoot = copier.copy(rootRef) as CosReference;
    CosReference? newInfo;
    final infoRef = source.trailer['Info'];
    if (infoRef is CosReference && source.resolve(infoRef) is CosDictionary) {
      newInfo = copier.copy(infoRef) as CosReference;
    }
    copier.drain();
    final objects = copier.objects;

    // 2. Build the /Encrypt dictionary.
    final rng = random ?? math.Random.secure();
    final fileId = Uint8List.fromList(
      List<int>.generate(16, (_) => rng.nextInt(256)),
    );
    final owner = (ownerPassword == null || ownerPassword.isEmpty)
        ? userPassword
        : ownerPassword;
    final o = _computeO(owner, userPassword);
    final key = _fileKey(userPassword, o, _permissions, fileId);
    final u = _computeU(key, fileId);
    final encryptDict = CosDictionary({
      'Filter': const CosName('Standard'),
      'V': const CosInteger(4),
      'R': const CosInteger(4),
      'Length': const CosInteger(128),
      'P': const CosInteger(_permissions),
      'O': CosString(o),
      'U': CosString(u),
      'CF': CosDictionary({
        'StdCF': CosDictionary({
          'Type': const CosName('CryptFilter'),
          'CFM': const CosName('AESV2'),
          'AuthEvent': const CosName('DocOpen'),
          'Length': const CosInteger(16),
        }),
      }),
      'StmF': const CosName('StdCF'),
      'StrF': const CosName('StdCF'),
    });

    // 3. Authenticate through pdf_cos to obtain the handler (this also
    //    verifies that O/U were computed correctly).
    CosObject resolveNew(CosObject? value) {
      if (value is CosReference) {
        return objects[value.objectNumber] ?? CosNull.instance;
      }
      return value ?? CosNull.instance;
    }

    final handler = StandardSecurityHandler.fromEncrypt(
      encryptDict,
      fileId,
      userPassword,
      resolveNew,
    );

    // 4. Serialize every object encrypted, then the /Encrypt dictionary.
    final out = BytesBuilder(copy: false);
    out.add(latin1.encode('%PDF-1.7\n'));
    out.add([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
    final offsets = <int, int>{};
    final numbers = objects.keys.toList()..sort();
    for (final n in numbers) {
      final encrypted = handler.encryptObjectGraph(
        objects[n]!,
        n,
        0,
        resolve: resolveNew,
        keepsFileCiphertext: (_) => false,
      );
      offsets[n] = out.length;
      out.add(_serializeIndirect(CosIndirectObject(n, 0, encrypted)));
    }
    final encryptNumber = (numbers.isEmpty ? 0 : numbers.last) + 1;
    offsets[encryptNumber] = out.length;
    out.add(
      _serializeIndirect(CosIndirectObject(encryptNumber, 0, encryptDict)),
    );

    // 5. Classic cross-reference table and trailer.
    final size = encryptNumber + 1;
    final xrefOffset = out.length;
    final xref = StringBuffer('xref\n0 $size\n0000000000 65535 f \n');
    for (var n = 1; n < size; n++) {
      final off = offsets[n];
      xref.write(
        off == null
            ? '0000000000 65535 f \n'
            : '${off.toString().padLeft(10, '0')} 00000 n \n',
      );
    }
    out.add(latin1.encode(xref.toString()));
    final trailer = CosDictionary({
      'Size': CosInteger(size),
      'Root': newRoot,
      'Info': ?newInfo,
      'Encrypt': CosReference(encryptNumber, 0),
      'ID': CosArray([
        CosString(fileId, isHex: true),
        CosString(fileId, isHex: true),
      ]),
    });
    out.add(latin1.encode('trailer\n'));
    out.add(CosSerializer.serialize(trailer));
    out.add(latin1.encode('\nstartxref\n$xrefOffset\n%%EOF\n'));
    return out.toBytes();
  }

  static Uint8List _serializeIndirect(CosIndirectObject object) {
    final builder = BytesBuilder(copy: false);
    CosSerializer(builder).writeIndirectObject(object);
    return builder.toBytes();
  }

  static Uint8List _pad(String password) {
    final bytes = _passwordBytes(password);
    final out = Uint8List(32);
    final n = math.min(bytes.length, 32);
    out.setRange(0, n, bytes);
    out.setRange(n, 32, _padding);
    return out;
  }

  /// Passwords are encoded as Latin-1 (PDFDocEncoding approximation);
  /// characters outside it fall back to their UTF-8 bytes.
  static List<int> _passwordBytes(String password) {
    try {
      return latin1.encode(password);
    } on ArgumentError {
      return utf8.encode(password);
    }
  }

  /// Algorithm 3 (R3/R4): the /O entry.
  static Uint8List _computeO(String ownerPassword, String userPassword) {
    var hash = md5.convert(_pad(ownerPassword)).bytes;
    for (var i = 0; i < 50; i++) {
      hash = md5.convert(hash).bytes;
    }
    final key = hash.sublist(0, 16);
    var data = rc4(key, _pad(userPassword));
    for (var i = 1; i <= 19; i++) {
      data = rc4([for (final b in key) b ^ i], data);
    }
    return data;
  }

  /// Algorithm 2: the file encryption key.
  static Uint8List _fileKey(
    String userPassword,
    Uint8List o,
    int permissions,
    Uint8List fileId,
  ) {
    final p = permissions & 0xFFFFFFFF;
    final input = BytesBuilder()
      ..add(_pad(userPassword))
      ..add(o)
      ..add([p & 0xFF, (p >> 8) & 0xFF, (p >> 16) & 0xFF, (p >> 24) & 0xFF])
      ..add(fileId);
    var hash = md5.convert(input.toBytes()).bytes;
    for (var i = 0; i < 50; i++) {
      hash = md5.convert(hash.sublist(0, 16)).bytes;
    }
    return Uint8List.fromList(hash.sublist(0, 16));
  }

  /// Algorithm 5 (R3/R4): the /U entry.
  static Uint8List _computeU(Uint8List key, Uint8List fileId) {
    final hash = md5.convert([..._padding, ...fileId]).bytes;
    var data = rc4(key, Uint8List.fromList(hash));
    for (var i = 1; i <= 19; i++) {
      data = rc4([for (final b in key) b ^ i], data);
    }
    final out = Uint8List(32);
    out.setRange(0, 16, data);
    // Bytes 16..31 are arbitrary padding.
    out.setRange(16, 32, _padding.sublist(0, 16));
    return out;
  }
}

/// Copies every object reachable from the catalog into a dense, renumbered
/// map (object number → value) without object streams.
class _GraphCopier {
  _GraphCopier(this.source);

  final CosDocument source;
  final Map<String, int> _numbers = {};
  final Map<int, CosObject> objects = {};
  final List<(CosReference, int)> _pending = [];
  int _next = 1;

  CosObject copy(CosObject value) {
    switch (value) {
      case CosReference():
        final key = '${value.objectNumber} ${value.generation}';
        final existing = _numbers[key];
        if (existing != null) return CosReference(existing, 0);
        final n = _next++;
        _numbers[key] = n;
        _pending.add((value, n));
        return CosReference(n, 0);
      case CosArray():
        return CosArray([for (final item in value.items) copy(item)]);
      case CosStream():
        final dict = copy(value.dictionary) as CosDictionary;
        dict.entries['Length'] = CosInteger(value.rawBytes.length);
        return CosStream(dict, value.rawBytes);
      case CosDictionary():
        return CosDictionary({
          for (final e in value.entries.entries) e.key: copy(e.value),
        });
      default:
        return value;
    }
  }

  void drain() {
    while (_pending.isNotEmpty) {
      final (ref, n) = _pending.removeLast();
      final resolved = source.resolve(ref);
      objects[n] = copy(resolved);
    }
  }
}
