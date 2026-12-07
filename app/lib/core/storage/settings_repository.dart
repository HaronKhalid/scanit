import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';

/// Persists [AppSettings] offline via [SharedPreferences].
class SettingsRepository {
  SettingsRepository({Future<SharedPreferences>? prefsOverride})
    : _prefsFuture = prefsOverride ?? SharedPreferences.getInstance();

  static const String settingsKey = 'scanit.app_settings.v1';

  final Future<SharedPreferences> _prefsFuture;

  Future<AppSettings> load() async {
    final prefs = await _prefsFuture;
    final raw = prefs.getString(settingsKey);
    if (raw == null || raw.isEmpty) {
      return const AppSettings();
    }
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return AppSettings.fromJson(decoded);
    } on FormatException {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await _prefsFuture;
    await prefs.setString(settingsKey, jsonEncode(settings.toJson()));
  }
}

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(),
);

class AppSettingsNotifier extends Notifier<AppSettings> {
  bool _hasLocalUpdate = false;

  @override
  AppSettings build() {
    _hasLocalUpdate = false;
    unawaited(_hydrate());
    return const AppSettings();
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(settingsRepositoryProvider).load();
    if (!ref.mounted || _hasLocalUpdate) return;
    state = loaded;
  }

  Future<void> update(AppSettings next) async {
    _hasLocalUpdate = true;
    state = next;
    await ref.read(settingsRepositoryProvider).save(next);
  }
}

final appSettingsProvider = NotifierProvider<AppSettingsNotifier, AppSettings>(
  AppSettingsNotifier.new,
);
