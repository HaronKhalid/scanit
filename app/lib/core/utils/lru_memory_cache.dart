import 'dart:collection';

/// Bounded LRU memory cache enforcing both maximum entry count and byte budget.
class LruMemoryCache<K, V> {
  LruMemoryCache({
    required this.maxBytes,
    this.maxEntries = 128,
    int Function(V value)? sizeOf,
  }) : assert(maxBytes > 0),
       assert(maxEntries > 0),
       _sizeOf = sizeOf ?? _defaultSizeOf;

  final int maxBytes;
  final int maxEntries;
  final int Function(V value) _sizeOf;

  final LinkedHashMap<K, _CacheEntry<V>> _entries = LinkedHashMap();
  int _currentBytes = 0;

  int get currentBytes => _currentBytes;
  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;

  bool containsKey(K key) => _entries.containsKey(key);

  V? get(K key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    // Re-insert at tail (most recently used).
    _entries[key] = entry;
    return entry.value;
  }

  void put(K key, V value) {
    final byteSize = _sizeOf(value).clamp(0, maxBytes);
    final existing = _entries.remove(key);
    if (existing != null) {
      _currentBytes -= existing.byteSize;
    }

    // If a single entry exceeds total budget, do not retain it.
    if (_sizeOf(value) > maxBytes) {
      return;
    }

    _entries[key] = _CacheEntry(value, byteSize);
    _currentBytes += byteSize;
    _evictIfNeeded();
  }

  V? remove(K key) {
    final removed = _entries.remove(key);
    if (removed == null) return null;
    _currentBytes -= removed.byteSize;
    return removed.value;
  }

  void clear() {
    _entries.clear();
    _currentBytes = 0;
  }

  void _evictIfNeeded() {
    while (_entries.length > maxEntries || _currentBytes > maxBytes) {
      if (_entries.isEmpty) break;
      final oldestKey = _entries.keys.first;
      final removed = _entries.remove(oldestKey);
      if (removed != null) {
        _currentBytes -= removed.byteSize;
      }
    }
  }

  static int _defaultSizeOf<V>(V value) {
    if (value is List<int>) return value.length;
    if (value is String) return value.length * 2;
    return 1;
  }
}

class _CacheEntry<V> {
  const _CacheEntry(this.value, this.byteSize);

  final V value;
  final int byteSize;
}
