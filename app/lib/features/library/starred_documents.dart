import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Locally persisted set of starred (favourite) document ids.
class StarredDocumentsNotifier extends Notifier<Set<String>> {
  static const String prefsKey = 'scanit.starred_documents.v1';

  bool _localChange = false;

  @override
  Set<String> build() {
    _localChange = false;
    unawaited(_hydrate());
    return const <String>{};
  }

  Future<void> _hydrate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(prefsKey) ?? const <String>[];
      if (!ref.mounted) return;
      state = _localChange ? {...stored, ...state} : stored.toSet();
    } catch (_) {
      // Preferences unavailable (e.g. tests without mocks): keep in-memory.
    }
  }

  bool isStarred(String documentId) => state.contains(documentId);

  Future<void> toggle(String documentId) async {
    final next = Set<String>.from(state);
    if (!next.add(documentId)) next.remove(documentId);
    await _write(next);
  }

  Future<void> remove(String documentId) async {
    if (!state.contains(documentId)) return;
    await _write(Set<String>.from(state)..remove(documentId));
  }

  Future<void> _write(Set<String> next) async {
    _localChange = true;
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, next.toList(growable: false));
    } catch (_) {}
  }
}

final starredDocumentsProvider =
    NotifierProvider<StarredDocumentsNotifier, Set<String>>(
      StarredDocumentsNotifier.new,
    );
