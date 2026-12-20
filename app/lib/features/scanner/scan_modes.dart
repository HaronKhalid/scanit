import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

import '../../core/models/models.dart';

/// Capture modes offered on the camera screen.
enum ScanMode {
  document(
    'Document',
    'Fit the page inside the frame',
    'M14 3H6a1 1 0 0 0-1 1v16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V8zM14 3v5h5',
  ),
  idCard(
    'ID card',
    'Place the FRONT of the card in the frame',
    'M3 6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM7 10a2 2 0 1 0 4 0 2 2 0 1 0-4 0M6 16c.6-1.4 1.7-2.2 3-2.2s2.4.8 3 2.2M15 10h3M15 14h3',
  ),
  book(
    'Book',
    'Capture both open pages – we split them for you',
    'M12 6c-2-1.5-5-2-8-1.5v14c3-.5 6 0 8 1.5 2-1.5 5-2 8-1.5v-14c-3-.5-6 0-8 1.5zM12 6v14',
  ),
  qr(
    'QR code',
    'Point at a QR code',
    'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 18h2v2h-2zM14 19h2M19 14h1',
  ),
  whiteboard(
    'Whiteboard',
    'Capture the whole board – glare and shadows are cleaned up',
    'M3 4h18v12H3zM12 16v4M8 20h8M7 12l3-3 2 2 4-4',
  ),
  passport(
    'Passport photo',
    'Face the camera inside the outline, plain background',
    'M5 3h14v18H5zM9.5 9a2.5 2.5 0 1 0 5 0 2.5 2.5 0 1 0-5 0M8 17c.8-2 2.2-3 4-3s3.2 1 4 3',
  );

  const ScanMode(this.label, this.hint, this.icon);

  final String label;
  final String hint;
  final String icon;

  static ScanMode fromName(String? name) {
    if (name == null) return ScanMode.document;
    final n = name.toLowerCase().replaceAll(RegExp(r'[-_ ]'), '');
    for (final m in values) {
      if (m.name.toLowerCase() == n) return m;
    }
    return switch (n) {
      'id' || 'card' || 'cnic' => ScanMode.idCard,
      'qrcode' || 'barcode' => ScanMode.qr,
      'photo' || 'passportphoto' => ScanMode.passport,
      _ => ScanMode.document,
    };
  }

  /// Aspect ratio (width / height) of the on-screen guide, or null when the
  /// mode uses live edge detection instead.
  double? get guideAspect => switch (this) {
    ScanMode.idCard => 85.6 / 54.0,
    ScanMode.passport => 35 / 45,
    ScanMode.qr => 1,
    _ => null,
  };

  /// Fraction of the preview width the guide occupies.
  double get guideWidthFraction => switch (this) {
    ScanMode.idCard => 0.84,
    ScanMode.passport => 0.62,
    ScanMode.qr => 0.66,
    _ => 1,
  };

  /// Pages of a capture "set" before the batch is finished automatically.
  int? get shotsPerSet => switch (this) {
    ScanMode.idCard => 2,
    ScanMode.passport => 1,
    _ => null,
  };

  FilterPreset get defaultFilter => switch (this) {
    ScanMode.whiteboard => FilterPreset.whiteboard,
    ScanMode.idCard => FilterPreset.color,
    ScanMode.passport => FilterPreset.original,
    _ => FilterPreset.magic,
  };

  bool get usesEdgeDetection =>
      this == ScanMode.document ||
      this == ScanMode.book ||
      this == ScanMode.whiteboard;
}

/// The centred guide rectangle (in pixels) of [aspect] covering
/// [widthFraction] of an image of size [w]×[h], shrunk to fit its height.
({int x, int y, int w, int h}) guideRect(
  int w,
  int h,
  double aspect,
  double widthFraction,
) {
  var gw = w * widthFraction;
  var gh = gw / aspect;
  final maxH = h * 0.9;
  if (gh > maxH) {
    gh = maxH;
    gw = gh * aspect;
  }
  return (
    x: ((w - gw) / 2).round(),
    y: ((h - gh) / 2).round(),
    w: math.max(1, gw.round()),
    h: math.max(1, gh.round()),
  );
}

img.Image _decodeUpright(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('The photo could not be read.');
  }
  return img.bakeOrientation(decoded);
}

img.Image cropToGuide(img.Image src, ScanMode mode) {
  final aspect = mode.guideAspect;
  if (aspect == null) return src;
  final r = guideRect(src.width, src.height, aspect, mode.guideWidthFraction);
  return img.copyCrop(src, x: r.x, y: r.y, width: r.w, height: r.h);
}

/// 300 dpi A4 page with the front and back of an ID card at real size
/// (85.6 × 54 mm), one above the other.
Uint8List composeIdCard(Uint8List frontJpeg, Uint8List backJpeg) {
  const pageW = 2480;
  const pageH = 3508;
  const cardW = 1011; // 85.6 mm @ 300 dpi
  const cardH = 638; // 54 mm
  final page = img.Image(width: pageW, height: pageH, numChannels: 3);
  img.fill(page, color: img.ColorRgb8(255, 255, 255));
  final sides = [frontJpeg, backJpeg];
  for (var i = 0; i < sides.length; i++) {
    final card = img.copyResize(
      cropToGuide(_decodeUpright(sides[i]), ScanMode.idCard),
      width: cardW,
      height: cardH,
      interpolation: img.Interpolation.average,
    );
    const x = (pageW - cardW) ~/ 2;
    final y = 420 + i * (cardH + 260);
    img.compositeImage(page, card, dstX: x, dstY: y);
    img.drawRect(
      page,
      x1: x - 1,
      y1: y - 1,
      x2: x + cardW,
      y2: y + cardH,
      color: img.ColorRgb8(210, 214, 222),
    );
  }
  return Uint8List.fromList(img.encodeJpg(page, quality: 92));
}

/// Finds the gutter (darkest column band) of a two-page book spread in the
/// middle 30% of the image; falls back to the centre.
int findBookGutter(img.Image src) {
  final w = src.width;
  final h = src.height;
  final start = (w * 0.35).round();
  final end = (w * 0.65).round();
  if (end - start < 3) return w ~/ 2;
  final step = math.max(1, h ~/ 200);
  final means = <double>[];
  for (var x = start; x < end; x++) {
    var sum = 0.0;
    var n = 0;
    for (var y = 0; y < h; y += step) {
      final p = src.getPixel(x, y);
      sum += 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      n++;
    }
    means.add(sum / n);
  }
  // Smooth to ignore single dark text columns.
  const k = 4;
  var best = means.length ~/ 2;
  var bestVal = double.infinity;
  for (var i = 0; i < means.length; i++) {
    var s = 0.0;
    var n = 0;
    for (
      var j = math.max(0, i - k);
      j <= math.min(means.length - 1, i + k);
      j++
    ) {
      s += means[j];
      n++;
    }
    final v = s / n;
    if (v < bestVal) {
      bestVal = v;
      best = i;
    }
  }
  final overall = means.reduce((a, b) => a + b) / means.length;
  // Only trust a clearly darker band; otherwise split in the middle.
  return bestVal < overall - 12 ? start + best : w ~/ 2;
}

/// Splits a two-page spread into left and right page JPEGs.
List<Uint8List> splitBookSpread(Uint8List jpeg) {
  final src = _decodeUpright(jpeg);
  if (src.height > src.width * 1.15) {
    // Portrait photo of a single page: keep as is.
    return [Uint8List.fromList(img.encodeJpg(src, quality: 92))];
  }
  final gutter = findBookGutter(src);
  final left = img.copyCrop(src, x: 0, y: 0, width: gutter, height: src.height);
  final right = img.copyCrop(
    src,
    x: gutter,
    y: 0,
    width: src.width - gutter,
    height: src.height,
  );
  return [
    Uint8List.fromList(img.encodeJpg(left, quality: 92)),
    Uint8List.fromList(img.encodeJpg(right, quality: 92)),
  ];
}

/// 4×6 inch (300 dpi) print sheet with six 35×45 mm passport photos and
/// cut lines.
Uint8List composePassportSheet(Uint8List photoJpeg) {
  const sheetW = 1800;
  const sheetH = 1200;
  const photoW = 413; // 35 mm
  const photoH = 531; // 45 mm
  final photo = img.copyResize(
    cropToGuide(_decodeUpright(photoJpeg), ScanMode.passport),
    width: photoW,
    height: photoH,
    interpolation: img.Interpolation.average,
  );
  final sheet = img.Image(width: sheetW, height: sheetH, numChannels: 3);
  img.fill(sheet, color: img.ColorRgb8(255, 255, 255));
  const cols = 3;
  const rows = 2;
  const gapX = (sheetW - cols * photoW) ~/ (cols + 1);
  const gapY = (sheetH - rows * photoH) ~/ (rows + 1);
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      final x = gapX + c * (photoW + gapX);
      final y = gapY + r * (photoH + gapY);
      img.compositeImage(sheet, photo, dstX: x, dstY: y);
      img.drawRect(
        sheet,
        x1: x - 2,
        y1: y - 2,
        x2: x + photoW + 1,
        y2: y + photoH + 1,
        color: img.ColorRgb8(190, 196, 206),
      );
    }
  }
  return Uint8List.fromList(img.encodeJpg(sheet, quality: 94));
}

// ---------------------------------------------------------------------------
// QR decoding (pure Dart, zxing2)
// ---------------------------------------------------------------------------

/// Grayscale buffer as a zxing luminance source.
class _LumaSource extends LuminanceSource {
  _LumaSource(this._data, int width, int height) : super(width, height);

  final Uint8List _data;

  @override
  Int8List getRow(int y, Int8List? row) {
    final out = (row == null || row.length < width) ? Int8List(width) : row;
    for (var x = 0; x < width; x++) {
      out[x] = _data[y * width + x].toSigned(8);
    }
    return out;
  }

  @override
  Int8List getMatrix() => Int8List.view(
    Uint8List.fromList(_data.sublist(0, width * height)).buffer,
  );
}

String? _decode(LuminanceSource source) {
  final reader = QRCodeReader();
  for (final binarizer in [
    HybridBinarizer(source),
    GlobalHistogramBinarizer(source),
  ]) {
    try {
      return reader.decode(BinaryBitmap(binarizer)).text;
    } on ReaderException {
      continue;
    } catch (_) {
      continue;
    }
  }
  return null;
}

/// Decodes a QR code from a grayscale (Y plane) camera frame.
String? decodeQrFromLuma(
  Uint8List luma,
  int width,
  int height, {
  int? rowStride,
}) {
  final stride = rowStride ?? width;
  Uint8List data = luma;
  if (stride != width) {
    data = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      data.setRange(y * width, y * width + width, luma, y * stride);
    }
  }
  if (data.length < width * height) return null;
  return _decode(_LumaSource(data, width, height));
}

/// Decodes a QR code from an encoded image (JPEG/PNG...).
String? decodeQrFromImageBytes(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var image = img.bakeOrientation(decoded);
  if (math.max(image.width, image.height) > 1600) {
    image = image.width >= image.height
        ? img.copyResize(image, width: 1600)
        : img.copyResize(image, height: 1600);
  }
  final pixels = Int32List(image.width * image.height);
  var i = 0;
  for (final p in image) {
    pixels[i++] =
        0xFF000000 | (p.r.toInt() << 16) | (p.g.toInt() << 8) | p.b.toInt();
  }
  return _decode(RGBLuminanceSource(image.width, image.height, pixels));
}

/// Isolate helpers (top-level so closures capture only their arguments).
Future<String?> decodeQrFileInBackground(String path) =>
    Isolate.run(() => decodeQrFromImageBytes(File(path).readAsBytesSync()));

Future<String?> decodeQrLumaInBackground(
  Uint8List luma,
  int width,
  int height,
  int rowStride,
) => Isolate.run(
  () => decodeQrFromLuma(luma, width, height, rowStride: rowStride),
);

/// Writes [bytes] next to [basePath] with [suffix] and returns the path.
String _sibling(String basePath, String suffix) {
  final dot = basePath.lastIndexOf('.');
  final stem = dot < 0 ? basePath : basePath.substring(0, dot);
  return '${stem}_$suffix.jpg';
}

Future<String> composeIdCardFiles(String front, String back) => Isolate.run(() {
  final out = _sibling(front, 'idcard');
  File(out).writeAsBytesSync(
    composeIdCard(File(front).readAsBytesSync(), File(back).readAsBytesSync()),
  );
  return out;
});

Future<String> composePassportFile(String photo) => Isolate.run(() {
  final out = _sibling(photo, 'passport');
  File(out)
      .writeAsBytesSync(composePassportSheet(File(photo).readAsBytesSync()));
  return out;
});

Future<List<String>> splitBookFile(String spread) => Isolate.run(() {
  final parts = splitBookSpread(File(spread).readAsBytesSync());
  final out = <String>[];
  for (var i = 0; i < parts.length; i++) {
    final path = parts.length == 1
        ? spread
        : _sibling(spread, i == 0 ? 'left' : 'right');
    if (parts.length > 1) File(path).writeAsBytesSync(parts[i]);
    out.add(path);
  }
  return out;
});

/// Whether [text] looks like a web link.
bool isWebLink(String text) => RegExp(
  r'^(https?://|www\.)\S+$',
  caseSensitive: false,
).hasMatch(text.trim());
