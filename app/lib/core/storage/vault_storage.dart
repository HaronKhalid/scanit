import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Breakdown of disk bytes consumed by each vault category.
class VaultUsageBreakdown {
  const VaultUsageBreakdown({
    required this.originalsBytes,
    required this.processedAndThumbBytes,
    required this.exportsBytes,
    required this.tempBytes,
    required this.signaturesBytes,
  });

  final int originalsBytes;
  final int processedAndThumbBytes;
  final int exportsBytes;
  final int tempBytes;
  final int signaturesBytes;

  int get totalBytes =>
      originalsBytes +
      processedAndThumbBytes +
      exportsBytes +
      tempBytes +
      signaturesBytes;
}

/// Manages app-private file layout under `scanit_vault/` with atomic writes.
class VaultStorage {
  VaultStorage({this._rootDirOverride});

  static const String vaultDirName = 'scanit_vault';
  static int _tmpSeq = 0;
  static final Map<String, Future<void>> _pathLocks = {};

  final Directory? _rootDirOverride;
  Directory? _cachedVaultRoot;

  Future<Directory> getVaultRoot() async {
    if (_cachedVaultRoot != null) return _cachedVaultRoot!;
    final baseDir =
        _rootDirOverride ?? await getApplicationDocumentsDirectory();
    final vault = Directory(p.join(baseDir.path, vaultDirName));
    if (!vault.existsSync()) {
      await vault.create(recursive: true);
    }
    _cachedVaultRoot = vault;
    return vault;
  }

  /// Resolves a vault-relative POSIX path (`docs/...`) into an absolute [File].
  Future<File> resolveFile(String relPath) async {
    final trimmed = relPath.trim();
    if (trimmed.isEmpty || trimmed.contains(r'\')) {
      throw ArgumentError.value(
        relPath,
        'relPath',
        'Invalid vault relative path',
      );
    }
    final parts = <String>[];
    for (final segment in trimmed.split('/')) {
      if (segment.isEmpty) continue;
      if (segment == '.' || segment == '..') {
        throw ArgumentError.value(
          relPath,
          'relPath',
          'Path traversal segments are not allowed',
        );
      }
      parts.add(segment);
    }
    if (parts.isEmpty) {
      throw ArgumentError.value(
        relPath,
        'relPath',
        'Path cannot be empty or vault root',
      );
    }
    final root = await getVaultRoot();
    final rootNormalized = p.normalize(root.path);
    final resolved = p.normalize(p.joinAll([rootNormalized, ...parts]));
    if (resolved == rootNormalized || !p.isWithin(rootNormalized, resolved)) {
      throw ArgumentError.value(relPath, 'relPath', 'Path escapes vault root');
    }
    return File(resolved);
  }

  String originalPageRelPath(String docId, String pageId) =>
      'docs/$docId/pages/${pageId}_orig.jpg';

  String processedPageRelPath(String docId, String pageId) =>
      'docs/$docId/pages/${pageId}_proc.jpg';

  String pageThumbnailRelPath(String docId, String pageId) =>
      'docs/$docId/pages/${pageId}_thumb.jpg';

  String documentThumbnailRelPath(String docId) => 'docs/$docId/thumb.jpg';

  String importedPdfRelPath(String docId) => 'docs/$docId/source.pdf';

  /// Original office/text file kept for the in-app viewer (`source.docx`).
  String importedFileRelPath(String docId, String extension) =>
      'docs/$docId/source.${extension.toLowerCase().replaceAll('.', '')}';

  String pageOcrJsonRelPath(String docId, String pageId) =>
      'docs/$docId/ocr/$pageId.json';

  String signatureRelPath(String signatureId) => 'signatures/$signatureId.png';

  String exportRelPath(String fileName) => 'exports/$fileName';

  String tempRelPath(String fileName) => 'temp/$fileName';

  Future<T> _withPathLock<T>(
    String targetPath,
    Future<T> Function() action,
  ) async {
    final key = p.canonicalize(targetPath).toLowerCase();
    final prev = _pathLocks[key];
    final current = Completer<void>();
    final tail = current.future;
    _pathLocks[key] = tail;
    if (prev != null) {
      await prev.catchError((_) {});
    }
    try {
      return await action();
    } finally {
      current.complete();
      if (identical(_pathLocks[key], tail)) {
        unawaited(_pathLocks.remove(key));
      }
    }
  }

  static bool _isTransientWindowsLockError(FileSystemException e) {
    final code = e.osError?.errorCode;
    return code == 5 || code == 32;
  }

  Future<File> _replaceFileWithRetry(File tmpFile, File target) async {
    const maxAttempts = 8;
    for (var attempt = 1; ; attempt++) {
      try {
        if (target.existsSync()) {
          await target.delete();
        }
        return await tmpFile.rename(target.path);
      } on FileSystemException catch (e) {
        if (!_isTransientWindowsLockError(e) || attempt >= maxAttempts) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 5 * attempt));
      }
    }
  }

  /// Atomically writes [bytes] to [relPath] via a temp file + rename.
  Future<File> writeBytesAtomic(String relPath, Uint8List bytes) async {
    final target = await resolveFile(relPath);
    return _withPathLock(target.path, () async {
      await target.parent.create(recursive: true);
      final tmpFile = File(
        '${target.path}.tmp.$pid.${_tmpSeq++}.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await tmpFile.writeAsBytes(bytes, flush: true);
        return await _replaceFileWithRetry(tmpFile, target);
      } catch (_) {
        if (tmpFile.existsSync()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
        rethrow;
      }
    });
  }

  /// Atomically writes UTF-8 [content] to [relPath].
  Future<File> writeStringAtomic(String relPath, String content) async {
    final target = await resolveFile(relPath);
    return _withPathLock(target.path, () async {
      await target.parent.create(recursive: true);
      final tmpFile = File(
        '${target.path}.tmp.$pid.${_tmpSeq++}.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await tmpFile.writeAsString(content, flush: true);
        return await _replaceFileWithRetry(tmpFile, target);
      } catch (_) {
        if (tmpFile.existsSync()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
        rethrow;
      }
    });
  }

  /// Copies a source file atomically into the vault at [destRelPath].
  Future<File> copyFileAtomic(String sourcePath, String destRelPath) async {
    final bytes = await File(sourcePath).readAsBytes();
    return writeBytesAtomic(destRelPath, bytes);
  }

  /// Deletes the entire `docs/<docId>/` directory for a removed document.
  Future<void> deleteDocumentDir(String docId) async {
    final root = await getVaultRoot();
    final dir = Directory(p.join(root.path, 'docs', docId));
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }

  /// Deletes a single file inside the vault if it exists.
  Future<void> deleteRelativeFile(String relPath) async {
    final file = await resolveFile(relPath);
    await _withPathLock(file.path, () async {
      const maxAttempts = 8;
      for (var attempt = 1; ; attempt++) {
        if (!file.existsSync()) return;
        try {
          await file.delete();
          return;
        } on FileSystemException catch (e) {
          if (!_isTransientWindowsLockError(e) || attempt >= maxAttempts) {
            rethrow;
          }
          await Future<void>.delayed(Duration(milliseconds: 5 * attempt));
        }
      }
    });
  }

  /// Safely deletes regenerable temporary scratch files (`vault/temp/` and stale `.tmp.*`).
  Future<int> clearTempCache() async {
    final root = await getVaultRoot();
    var reclaimed = 0;
    final tempDir = Directory(p.join(root.path, 'temp'));
    if (tempDir.existsSync()) {
      reclaimed += await _directorySize(tempDir);
      await tempDir.delete(recursive: true);
    }
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File && p.basename(entity.path).contains('.tmp.')) {
        reclaimed += await entity.length();
        await entity.delete();
      }
    }
    return reclaimed;
  }

  /// Computes storage usage breakdown across the vault.
  Future<VaultUsageBreakdown> computeUsage() async {
    final root = await getVaultRoot();
    var originals = 0;
    var processed = 0;
    var exports = 0;
    var temp = 0;
    var signatures = 0;

    if (!root.existsSync()) {
      return const VaultUsageBreakdown(
        originalsBytes: 0,
        processedAndThumbBytes: 0,
        exportsBytes: 0,
        tempBytes: 0,
        signaturesBytes: 0,
      );
    }

    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: root.path);
      final normalized = rel.replaceAll(r'\', '/');
      final len = await entity.length();
      if (normalized.startsWith('temp/') || normalized.contains('.tmp.')) {
        temp += len;
      } else if (normalized.startsWith('exports/')) {
        exports += len;
      } else if (normalized.startsWith('signatures/')) {
        signatures += len;
      } else if (normalized.endsWith('_orig.jpg') ||
          normalized.endsWith('/source.pdf')) {
        originals += len;
      } else {
        processed += len;
      }
    }

    return VaultUsageBreakdown(
      originalsBytes: originals,
      processedAndThumbBytes: processed,
      exportsBytes: exports,
      tempBytes: temp,
      signaturesBytes: signatures,
    );
  }

  Future<int> _directorySize(Directory dir) async {
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }
}

final vaultStorageProvider = Provider<VaultStorage>((ref) => VaultStorage());
