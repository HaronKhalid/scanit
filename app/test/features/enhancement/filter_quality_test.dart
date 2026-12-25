import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanit/core/models/enhancement_params.dart';
import 'package:scanit/features/enhancement/image_pipeline.dart';

/// A page with a lighting gradient, dark text, faint pencil-grey text and a
/// large mid-grey photo block.
img.Image page() {
  const w = 400, h = 520;
  final im = img.Image(width: w, height: h, numChannels: 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      // Paper 235 on the left fading to 165 on the right (shadow).
      final v = (235 - 70 * x / w).round();
      im.setPixelRgb(x, y, v, v, v - 4);
    }
  }
  int at(int x) => (235 - 70 * x / w).round();
  // Dark text lines.
  for (var row = 0; row < 6; row++) {
    img.fillRect(
      im,
      x1: 30,
      y1: 40 + row * 22,
      x2: 370,
      y2: 46 + row * 22,
      color: img.ColorRgb8(35, 35, 40),
    );
  }
  // Faint pencil text: only ~35 levels darker than the local paper.
  for (var x = 30; x < 370; x++) {
    for (var y = 200; y < 206; y++) {
      final v = at(x) - 35;
      im.setPixelRgb(x, y, v, v, v);
    }
  }
  // Large photo block (mid grey with a blue tint).
  img.fillRect(
    im,
    x1: 60,
    y1: 260,
    x2: 340,
    y2: 480,
    color: img.ColorRgb8(110, 120, 150),
  );
  return im;
}

Future<img.Image> run(FilterPreset filter) async {
  final dir = await Directory.systemTemp.createTemp('filters');
  addTearDown(() => dir.delete(recursive: true));
  final src = '${dir.path}/src.png';
  File(src).writeAsBytesSync(img.encodePng(page()));
  await processPageInIsolate(
    ProcessPageRequest(
      sourcePath: src,
      outputPath: '${dir.path}/out.jpg',
      thumbPath: '${dir.path}/thumb.jpg',
      params: EnhancementParams(filter: filter, autoDeskew: false),
      maxOutputDim: 0,
      jpegQuality: 95,
    ),
    useIsolate: false,
  );
  return img.decodeJpg(File('${dir.path}/out.jpg').readAsBytesSync())!;
}

double lumAt(img.Image im, int x, int y) {
  final p = im.getPixel(x, y);
  return 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
}

void main() {
  for (final filter in [FilterPreset.magic, FilterPreset.color]) {
    test(
      '${filter.name}: evens lighting, keeps faint text and photos',
      () async {
        final out = await run(filter);
        // Paper is white on both the bright and the shadowed side.
        expect(lumAt(out, 15, 15), greaterThan(225));
        expect(lumAt(out, 385, 15), greaterThan(220));
        // Dark text stays dark.
        expect(lumAt(out, 200, 43), lessThan(80));
        // Faint pencil text stays visible on both sides (not washed to white).
        expect(lumAt(out, 50, 203), lessThan(lumAt(out, 50, 215) - 18));
        expect(lumAt(out, 350, 203), lessThan(lumAt(out, 350, 215) - 18));
        // The photo is not bleached to paper white and keeps its tint.
        final photo = out.getPixel(200, 370);
        expect(lumAt(out, 200, 370), lessThan(185));
        expect(photo.b, greaterThan(photo.r + 10));
      },
    );
  }

  test('bw: crisp text, clean background', () async {
    final out = await run(FilterPreset.bw);
    expect(lumAt(out, 15, 15), greaterThan(220));
    expect(lumAt(out, 385, 15), greaterThan(220));
    expect(lumAt(out, 200, 43), lessThan(60));
  });

  test('magic lifts a sharp grey shadow cast across the page', () async {
    const w = 400, h = 520;
    final im = img.Image(width: w, height: h, numChannels: 3);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        // Diagonal hard-edged shadow (like a phone held over the page).
        final shadow = y > 120 && x > 40 + (y - 120) * 0.6 && y < 360;
        final v = shadow ? 128 : 232;
        im.setPixelRgb(x, y, v, v, v + 3);
      }
    }
    for (var row = 0; row < 10; row++) {
      img.fillRect(
        im,
        x1: 30,
        y1: 60 + row * 40,
        x2: 370,
        y2: 66 + row * 40,
        color: img.ColorRgb8(30, 30, 35),
      );
    }
    final dir = await Directory.systemTemp.createTemp('shadow');
    addTearDown(() => dir.delete(recursive: true));
    final src = '${dir.path}/src.png';
    File(src).writeAsBytesSync(img.encodePng(im));
    await processPageInIsolate(
      ProcessPageRequest(
        sourcePath: src,
        outputPath: '${dir.path}/out.jpg',
        thumbPath: '${dir.path}/thumb.jpg',
        params: const EnhancementParams(autoDeskew: false),
        maxOutputDim: 0,
        jpegQuality: 95,
      ),
      useIsolate: false,
    );
    final out = img.decodeJpg(File('${dir.path}/out.jpg').readAsBytesSync())!;
    // Paper inside and outside the shadow both end up near white.
    expect(lumAt(out, 20, 300), greaterThan(215)); // unshadowed paper
    expect(lumAt(out, 330, 250), greaterThan(205)); // deep in the shadow
    // Text inside the shadow stays dark and readable.
    expect(lumAt(out, 340, 223), lessThan(110));
  });
}
