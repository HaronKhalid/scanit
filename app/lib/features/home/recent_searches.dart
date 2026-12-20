import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Locally persisted recent search queries (newest first, max 8).
class RecentSearchesNotifier extends Notifier<List<String>> {
  static const String prefsKey = 'scanit.recent_searches.v1';
  static const int maxItems = 8;

  bool _local = false;

  @override
  List<String> build() {
    _local = false;
    unawaited(_hydrate());
    return const [];
  }

  Future<void> _hydrate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(prefsKey) ?? const <String>[];
      if (!ref.mounted || _local) return;
      state = stored;
    } catch (_) {}
  }

  Future<void> add(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final next = [
      q,
      ...state.where((e) => e.toLowerCase() != q.toLowerCase()),
    ].take(maxItems).toList(growable: false);
    await _write(next);
  }

  Future<void> remove(String query) =>
      _write(state.where((e) => e != query).toList(growable: false));

  Future<void> clear() => _write(const []);

  Future<void> _write(List<String> next) async {
    _local = true;
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, next);
    } catch (_) {}
  }
}

final recentSearchesProvider =
    NotifierProvider<RecentSearchesNotifier, List<String>>(
      RecentSearchesNotifier.new,
    );
