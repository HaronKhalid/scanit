import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Category of an on-device activity entry (drives icon + colours).
enum ActivityKind {
  documentSaved,
  ocrFinished,
  toolOutput,
  exportReady,
  storageTip,
  tip;

  static ActivityKind fromName(String? value) => ActivityKind.values.firstWhere(
    (e) => e.name == value,
    orElse: () => ActivityKind.tip,
  );
}

/// One entry in the local, offline activity feed ("Notifications").
@immutable
class ActivityEntry {
  const ActivityEntry({
    required this.id,
    required this.kind,
    required this.title,
    this.body = '',
    required this.createdAt,
    this.read = false,
    this.documentId,
    this.route,
    this.actionLabel,
  });

  factory ActivityEntry.fromJson(Map<String, dynamic> json) => ActivityEntry(
    id: json['id'] as String,
    kind: ActivityKind.fromName(json['kind'] as String?),
    title: json['title'] as String? ?? '',
    body: json['body'] as String? ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
    read: json['read'] as bool? ?? false,
    documentId: json['documentId'] as String?,
    route: json['route'] as String?,
    actionLabel: json['actionLabel'] as String?,
  );

  final String id;
  final ActivityKind kind;
  final String title;
  final String body;
  final DateTime createdAt;
  final bool read;

  /// Library document this entry refers to (opened by the "Open" action).
  final String? documentId;

  /// Optional in-app route pushed by the entry's action button.
  final String? route;
  final String? actionLabel;

  ActivityEntry copyWith({bool? read}) => ActivityEntry(
    id: id,
    kind: kind,
    title: title,
    body: body,
    createdAt: createdAt,
    read: read ?? this.read,
    documentId: documentId,
    route: route,
    actionLabel: actionLabel,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'body': body,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'read': read,
    'documentId': documentId,
    'route': route,
    'actionLabel': actionLabel,
  };
}

/// Public API for the offline activity feed. Any feature may log events:
/// `ref.read(activityLogProvider.notifier).add(kind: ..., title: ...)`.
/// Entries are newest-first and persisted to SharedPreferences (max 100).
class ActivityLogNotifier extends Notifier<List<ActivityEntry>> {
  static const String prefsKey = 'scanit.activity_log.v1';
  static const int maxEntries = 100;
  static const Uuid _uuid = Uuid();

  bool _hydrated = false;

  @override
  List<ActivityEntry> build() {
    _hydrated = false;
    unawaited(_hydrate());
    return const [];
  }

  Future<void> _hydrate() async {
    var loaded = const <ActivityEntry>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        loaded = [
          for (final item in list)
            if (item is Map<String, dynamic>) ActivityEntry.fromJson(item),
        ];
      }
    } catch (_) {
      loaded = const [];
    }
    if (!ref.mounted) return;
    _hydrated = true;
    if (loaded.isEmpty) return;
    final localIds = state.map((e) => e.id).toSet();
    state = [
      ...state,
      ...loaded.where((e) => !localIds.contains(e.id)),
    ].take(maxEntries).toList(growable: false);
  }

  /// Ensures persisted entries are loaded (useful before reading in tests).
  Future<void> ensureLoaded() async {
    if (!_hydrated) await _hydrate();
  }

  Future<ActivityEntry> add({
    required ActivityKind kind,
    required String title,
    String body = '',
    String? documentId,
    String? route,
    String? actionLabel,
    DateTime? at,
  }) async {
    final entry = ActivityEntry(
      id: _uuid.v4(),
      kind: kind,
      title: title,
      body: body,
      createdAt: at ?? DateTime.now(),
      documentId: documentId,
      route: route,
      actionLabel: actionLabel,
    );
    await _write([entry, ...state].take(maxEntries).toList(growable: false));
    return entry;
  }

  Future<void> markRead(String id) =>
      _write([for (final e in state) e.id == id ? e.copyWith(read: true) : e]);

  Future<void> markAllRead() =>
      _write([for (final e in state) e.read ? e : e.copyWith(read: true)]);

  Future<void> remove(String id) =>
      _write(state.where((e) => e.id != id).toList(growable: false));

  Future<void> clear() => _write(const []);

  Future<void> _write(List<ActivityEntry> next) async {
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode([for (final e in next) e.toJson()]),
      );
    } catch (_) {}
  }
}

final activityLogProvider =
    NotifierProvider<ActivityLogNotifier, List<ActivityEntry>>(
      ActivityLogNotifier.new,
    );

/// Number of unread activity entries (drives the bell badge).
final unreadActivityCountProvider = Provider<int>(
  (ref) => ref.watch(activityLogProvider).where((e) => !e.read).length,
);
