import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/vault_storage.dart';

/// Formats a byte count into a concise human-readable string.
String formatStorageBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Riverpod notifier wrapping [VaultStorage.computeUsage] and
/// [VaultStorage.clearTempCache].
class StorageAnalyzerNotifier extends AsyncNotifier<VaultUsageBreakdown> {
  @override
  FutureOr<VaultUsageBreakdown> build() {
    return ref.watch(vaultStorageProvider).computeUsage();
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final usage = await ref.read(vaultStorageProvider).computeUsage();
    if (!ref.mounted) return;
    state = AsyncData(usage);
  }

  Future<int> clearTempCache() async {
    if (!ref.mounted) return 0;
    final vault = ref.read(vaultStorageProvider);
    final reclaimed = await vault.clearTempCache();
    if (!ref.mounted) return reclaimed;
    final updated = await vault.computeUsage();
    if (!ref.mounted) return reclaimed;
    state = AsyncData(updated);
    return reclaimed;
  }
}

final storageAnalyzerProvider =
    AsyncNotifierProvider<StorageAnalyzerNotifier, VaultUsageBreakdown>(
      StorageAnalyzerNotifier.new,
    );
