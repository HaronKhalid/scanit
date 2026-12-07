import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';

/// Returns `true` if [text] contains any Arabic/Urdu Unicode characters.
bool containsArabicOrUrdu(String text) {
  for (final codeUnit in text.codeUnits) {
    if ((codeUnit >= 0x0600 && codeUnit <= 0x06FF) ||
        (codeUnit >= 0x0750 && codeUnit <= 0x077F) ||
        (codeUnit >= 0x08A0 && codeUnit <= 0x08FF) ||
        (codeUnit >= 0xFB50 && codeUnit <= 0xFDFF) ||
        (codeUnit >= 0xFE70 && codeUnit <= 0xFEFF)) {
      return true;
    }
  }
  return false;
}

/// Determines whether RTL layout and Urdu typography should be applied.
bool shouldUseRtlForOcr({required OcrLanguage language, required String text}) {
  return language == OcrLanguage.urd ||
      language == OcrLanguage.engUrd ||
      containsArabicOrUrdu(text);
}

/// Exception thrown by [OcrService] or [OcrCoordinator] on OCR failures.
class OcrException implements Exception {
  const OcrException({required this.code, required this.message});

  final String code;
  final String message;

  @override
  String toString() => 'OcrException($code): $message';
}

/// Contract for offline on-device OCR engines.
abstract interface class OcrService {
  Future<void> ensureInitialized();

  Future<OcrPageResult> recognizeImage({
    required String imagePath,
    required OcrLanguage language,
  });

  Future<void> dispose();
}

/// Android `MethodChannel` implementation backed by `TesseractOcrChannel.kt`.
class MethodChannelOcrService implements OcrService {
  MethodChannelOcrService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.scanit.app/ocr';

  final MethodChannel _channel;
  bool _initialized = false;
  Future<void>? _initFuture;

  @override
  Future<void> ensureInitialized() {
    if (_initialized) return Future<void>.value();
    return _initFuture ??= _runInit();
  }

  Future<void> _runInit() async {
    try {
      await _channel.invokeMethod<void>('initEngine', <String, Object?>{
        'language': OcrLanguage.eng.tessCode,
      });
      _initialized = true;
    } on PlatformException catch (e) {
      _initFuture = null;
      throw OcrException(
        code: e.code,
        message: e.message ?? 'Failed to initialize OCR engine.',
      );
    } on MissingPluginException catch (e) {
      _initFuture = null;
      throw OcrException(
        code: 'MISSING_PLUGIN',
        message: e.message ?? 'OCR plugin is not registered on this platform.',
      );
    }
  }

  @override
  Future<OcrPageResult> recognizeImage({
    required String imagePath,
    required OcrLanguage language,
  }) async {
    if (imagePath.trim().isEmpty) {
      throw const OcrException(
        code: 'INVALID_ARGS',
        message: 'Image path cannot be empty.',
      );
    }

    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'recognize',
        <String, Object?>{
          'imagePath': imagePath,
          'language': language.tessCode,
        },
      );
      if (raw == null) {
        throw const OcrException(
          code: 'EMPTY_RESPONSE',
          message: 'OCR engine returned no result.',
        );
      }
      _initialized = true;
      return _parseNativeResult(raw, fallbackLanguage: language);
    } on OcrException {
      rethrow;
    } on PlatformException catch (e) {
      throw OcrException(
        code: e.code,
        message: e.message ?? 'OCR recognition failed.',
      );
    } on MissingPluginException catch (e) {
      throw OcrException(
        code: 'MISSING_PLUGIN',
        message: e.message ?? 'OCR plugin is not registered on this platform.',
      );
    }
  }

  @override
  Future<void> dispose() async {
    _initialized = false;
    _initFuture = null;
    try {
      await _channel.invokeMethod<void>('release');
    } on PlatformException {
      // Ignore release errors during teardown.
    } on MissingPluginException {
      // Safe no-op on non-Android host environments.
    }
  }

  OcrPageResult _parseNativeResult(
    Map<Object?, Object?> raw, {
    required OcrLanguage fallbackLanguage,
  }) {
    final langCode = raw['language'] as String?;
    final parsedLanguage = langCode != null && langCode.isNotEmpty
        ? OcrLanguage.fromCode(langCode)
        : fallbackLanguage;
    final fullText = (raw['fullText'] as String? ?? '').trim();
    final durationMs = ((raw['durationMs'] as num?)?.toInt() ?? 0).clamp(
      0,
      1 << 30,
    );

    final rawWords = raw['words'] as List<Object?>? ?? const <Object?>[];
    final words = <OcrWordBox>[];
    for (final item in rawWords) {
      if (item is! Map<Object?, Object?>) continue;
      final text = (item['text'] as String? ?? '').trim();
      if (text.isEmpty) continue;

      final left = ((item['left'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      final top = ((item['top'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      final right = ((item['right'] as num?)?.toDouble() ?? left).clamp(
        left,
        1.0,
      );
      final bottom = ((item['bottom'] as num?)?.toDouble() ?? top).clamp(
        top,
        1.0,
      );
      final confidence = ((item['confidence'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 100.0);
      final isRtl = (item['isRtl'] as bool?) ?? containsArabicOrUrdu(text);

      words.add(
        OcrWordBox(
          text: text,
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          confidence: confidence,
          isRtl: isRtl,
        ),
      );
    }

    return OcrPageResult(
      language: parsedLanguage,
      fullText: fullText,
      words: List<OcrWordBox>.unmodifiable(words),
      durationMs: durationMs,
    );
  }
}

/// Riverpod provider exposing the active [OcrService] implementation.
final ocrServiceProvider = Provider<OcrService>((ref) {
  final service = MethodChannelOcrService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// Combined page + OCR payload returned after persisting recognition/edits.
class OcrCoordinatorOutcome {
  const OcrCoordinatorOutcome({required this.page, required this.result});

  final ScanPage page;
  final OcrPageResult result;
}

/// Coordinates OCR execution, atomic vault JSON storage, and SQLite indexing.
class OcrCoordinator {
  OcrCoordinator({
    required this._ocrService,
    required this._libraryRepository,
    required this._vaultStorage,
  });

  final OcrService _ocrService;
  final LibraryRepository _libraryRepository;
  final VaultStorage _vaultStorage;

  /// Loads cached [OcrPageResult] JSON for [page] if available on disk.
  Future<OcrPageResult?> loadPageOcrResult(ScanPage page) async {
    final relPath = page.ocrJsonRelPath;
    if (relPath == null || relPath.isEmpty) {
      return null;
    }
    final file = await _vaultStorage.resolveFile(relPath);
    if (!file.existsSync()) {
      return null;
    }
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) {
      return null;
    }
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return OcrPageResult.fromJson(decoded);
  }

  /// Resolves the best available raster image file for [page].
  Future<File?> resolvePageImageFile(ScanPage page) async {
    for (final rel in [page.processedRelPath, page.originalRelPath]) {
      if (rel.isEmpty) continue;
      final file = await _vaultStorage.resolveFile(rel);
      if (file.existsSync()) {
        return file;
      }
    }
    return null;
  }

  /// Runs offline OCR on [page], saves JSON atomically, and updates SQLite index.
  Future<OcrCoordinatorOutcome> recognizePage({
    required ScanPage page,
    required OcrLanguage language,
  }) async {
    final imageFile = await resolvePageImageFile(page);
    if (imageFile == null) {
      throw const OcrException(
        code: 'MISSING_IMAGE',
        message: 'No rasterized image is available for this page.',
      );
    }

    final result = await _ocrService.recognizeImage(
      imagePath: imageFile.path,
      language: language,
    );

    final relPath = _vaultStorage.pageOcrJsonRelPath(page.documentId, page.id);
    await _vaultStorage.writeStringAtomic(relPath, jsonEncode(result.toJson()));

    final updatedPage = page.copyWith(
      ocrJsonRelPath: relPath,
      ocrPlainText: result.fullText,
    );
    await _libraryRepository.updatePage(updatedPage);

    return OcrCoordinatorOutcome(page: updatedPage, result: result);
  }

  /// Runs offline OCR sequentially across all pages of [documentId].
  Future<List<OcrCoordinatorOutcome>> recognizeDocument({
    required String documentId,
    required OcrLanguage language,
    void Function(int completed, int total)? onProgress,
  }) async {
    final pages = await _libraryRepository.getPagesForDocument(documentId);
    final outcomes = <OcrCoordinatorOutcome>[];
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final imageFile = await resolvePageImageFile(page);
      if (imageFile != null) {
        final outcome = await recognizePage(page: page, language: language);
        outcomes.add(outcome);
      }
      onProgress?.call(i + 1, pages.length);
    }
    return outcomes;
  }

  /// Persists user-edited OCR text to JSON and SQLite (`ocr_plain_text` + `ocr_text_cache`).
  Future<OcrCoordinatorOutcome> saveEditedText({
    required ScanPage page,
    required String editedText,
    OcrLanguage? language,
  }) async {
    final existing = await loadPageOcrResult(page);
    final updatedResult = OcrPageResult(
      language: language ?? existing?.language ?? OcrLanguage.eng,
      fullText: editedText,
      words: existing?.words ?? const <OcrWordBox>[],
      durationMs: existing?.durationMs ?? 0,
    );

    final relPath = _vaultStorage.pageOcrJsonRelPath(page.documentId, page.id);
    await _vaultStorage.writeStringAtomic(
      relPath,
      jsonEncode(updatedResult.toJson()),
    );

    final updatedPage = page.copyWith(
      ocrJsonRelPath: relPath,
      ocrPlainText: editedText,
    );
    await _libraryRepository.updatePage(updatedPage);

    return OcrCoordinatorOutcome(page: updatedPage, result: updatedResult);
  }
}

final ocrCoordinatorProvider = Provider<OcrCoordinator>((ref) {
  return OcrCoordinator(
    ocrService: ref.watch(ocrServiceProvider),
    libraryRepository: ref.watch(libraryRepositoryProvider),
    vaultStorage: ref.watch(vaultStorageProvider),
  );
});
