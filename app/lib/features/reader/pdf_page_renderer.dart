import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfx/pdfx.dart' as pdfx;

/// Dimensions of a PDF page in points/pixels at 1.0x scale.
@immutable
class RenderedPageSize {
  const RenderedPageSize({required this.width, required this.height});

  final double width;
  final double height;

  double get aspectRatio => height <= 0 ? (1 / 1.414) : width / height;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RenderedPageSize &&
          width == other.width &&
          height == other.height;

  @override
  int get hashCode => Object.hash(width, height);
}

/// Abstract PDF page rasterizer seam so production uses Android's
/// `PdfRenderer` via `pdfx` while host/CI tests inject `FakePdfPageRenderer`.
abstract interface class PdfPageRenderer {
  Future<void> open(String path);

  int get pageCount;

  Future<RenderedPageSize> getPageSize(int pageIndex);

  Future<Uint8List> renderPage(
    int pageIndex, {
    required int width,
    required int height,
  });

  Future<void> dispose();
}

/// Production [PdfPageRenderer] backed by `pdfx` (Android `PdfRenderer`).
///
/// Serializes native page open/render/close calls because Android's
/// `PdfRenderer` permits only one open page at a time per document.
class PdfxPageRenderer implements PdfPageRenderer {
  pdfx.PdfDocument? _document;
  final Map<int, RenderedPageSize> _sizeCache = {};
  Future<void> _serialLock = Future<void>.value();
  bool _disposed = false;

  @override
  int get pageCount => _document?.pagesCount ?? 0;

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialLock = _serialLock.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  Future<void> open(String path) {
    return _synchronized(() async {
      if (_disposed) {
        throw StateError('PdfxPageRenderer has already been disposed');
      }
      await _document?.close();
      _sizeCache.clear();
      _document = await pdfx.PdfDocument.openFile(path);
    });
  }

  @override
  Future<RenderedPageSize> getPageSize(int pageIndex) {
    final cached = _sizeCache[pageIndex];
    if (cached != null) return SynchronousFuture(cached);

    return _synchronized(() async {
      final doc = _requireOpenDoc(pageIndex);
      final page = await doc.getPage(pageIndex + 1);
      try {
        final size = RenderedPageSize(
          width: page.width > 0 ? page.width : 595.0,
          height: page.height > 0 ? page.height : 842.0,
        );
        _sizeCache[pageIndex] = size;
        return size;
      } finally {
        await page.close();
      }
    });
  }

  @override
  Future<Uint8List> renderPage(
    int pageIndex, {
    required int width,
    required int height,
  }) {
    return _synchronized(() async {
      final doc = _requireOpenDoc(pageIndex);
      final page = await doc.getPage(pageIndex + 1);
      try {
        _sizeCache.putIfAbsent(
          pageIndex,
          () => RenderedPageSize(
            width: page.width > 0 ? page.width : 595.0,
            height: page.height > 0 ? page.height : 842.0,
          ),
        );
        final rendered = await page.render(
          width: width.toDouble(),
          height: height.toDouble(),
          format: pdfx.PdfPageImageFormat.png,
          backgroundColor: '#FFFFFF',
        );
        if (rendered == null) {
          throw StateError('Failed to render PDF page $pageIndex');
        }
        return rendered.bytes;
      } finally {
        await page.close();
      }
    });
  }

  pdfx.PdfDocument _requireOpenDoc(int pageIndex) {
    if (_disposed) {
      throw StateError('PdfxPageRenderer has been disposed');
    }
    final doc = _document;
    if (doc == null) {
      throw StateError('PdfxPageRenderer.open() must be called first');
    }
    if (pageIndex < 0 || pageIndex >= doc.pagesCount) {
      throw RangeError.range(pageIndex, 0, doc.pagesCount - 1, 'pageIndex');
    }
    return doc;
  }

  @override
  Future<void> dispose() {
    return _synchronized(() async {
      if (_disposed) return;
      _disposed = true;
      _sizeCache.clear();
      await _document?.close();
      _document = null;
    });
  }
}

/// Riverpod factory provider for [PdfPageRenderer] so widget tests can
/// override it with a `FakePdfPageRenderer`.
final pdfPageRendererProvider = Provider.autoDispose<PdfPageRenderer>((ref) {
  final renderer = PdfxPageRenderer();
  ref.onDispose(renderer.dispose);
  return renderer;
});
