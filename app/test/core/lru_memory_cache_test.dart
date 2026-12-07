import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/utils/lru_memory_cache.dart';
import 'package:scanit/core/utils/perf_tracer.dart';

void main() {
  group('LruMemoryCache', () {
    test('evicts least-recently-used entries when byte budget exceeded', () {
      final cache = LruMemoryCache<String, Uint8List>(
        maxBytes: 10,
        maxEntries: 10,
      );
      cache.put('a', Uint8List(4));
      cache.put('b', Uint8List(4));
      expect(cache.currentBytes, 8);

      // Touch 'a' so 'b' becomes LRU
      expect(cache.get('a'), isNotNull);

      // Insert 4 bytes -> total 12 > 10 -> evicts 'b'
      cache.put('c', Uint8List(4));
      expect(cache.containsKey('b'), isFalse);
      expect(cache.containsKey('a'), isTrue);
      expect(cache.containsKey('c'), isTrue);
      expect(cache.currentBytes, 8);
    });

    test('enforces maxEntries limit', () {
      final cache = LruMemoryCache<int, String>(maxBytes: 1000, maxEntries: 2);
      cache.put(1, 'one');
      cache.put(2, 'two');
      cache.put(3, 'three');
      expect(cache.length, 2);
      expect(cache.containsKey(1), isFalse);
      expect(cache.containsKey(2), isTrue);
      expect(cache.containsKey(3), isTrue);
    });

    test('skips entries larger than maxBytes and supports remove/clear', () {
      final cache = LruMemoryCache<String, Uint8List>(maxBytes: 5);
      cache.put('huge', Uint8List(10));
      expect(cache.isEmpty, isTrue);

      cache.put('small', Uint8List(3));
      expect(cache.remove('small')?.length, 3);
      expect(cache.currentBytes, 0);

      cache.put('x', Uint8List(2));
      cache.clear();
      expect(cache.isEmpty, isTrue);
      expect(cache.currentBytes, 0);
    });
  });

  group('PerfTracer', () {
    test('records sync and async trace durations', () async {
      PerfTracer.clear();
      final syncVal = PerfTracer.traceSync('sync_op', () => 42);
      final asyncVal = await PerfTracer.traceAsync('async_op', () async => 99);

      expect(syncVal, 42);
      expect(asyncVal, 99);
      expect(PerfTracer.samples.length, 2);
      expect(PerfTracer.samples.first.name, 'sync_op');
      expect(PerfTracer.samples.last.name, 'async_op');
    });
  });
}
