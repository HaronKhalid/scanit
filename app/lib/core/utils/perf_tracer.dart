import 'dart:developer' as developer;

/// Lightweight in-memory performance tracer for R2 latency & budget checks.
class PerfTracer {
  PerfTracer._();

  static final List<PerfSample> _samples = [];
  static const int _maxSamples = 200;

  static List<PerfSample> get samples => List.unmodifiable(_samples);

  static Future<T> traceAsync<T>(
    String name,
    Future<T> Function() action,
  ) async {
    final sw = Stopwatch()..start();
    try {
      return await action();
    } finally {
      sw.stop();
      _record(name, sw.elapsedMilliseconds);
    }
  }

  static T traceSync<T>(String name, T Function() action) {
    final sw = Stopwatch()..start();
    try {
      return action();
    } finally {
      sw.stop();
      _record(name, sw.elapsedMilliseconds);
    }
  }

  static void clear() => _samples.clear();

  static void _record(String name, int durationMs) {
    if (_samples.length >= _maxSamples) {
      _samples.removeAt(0);
    }
    _samples.add(PerfSample(name: name, durationMs: durationMs));
    developer.log('$name completed in ${durationMs}ms', name: 'scanit.perf');
  }
}

class PerfSample {
  const PerfSample({required this.name, required this.durationMs});

  final String name;
  final int durationMs;
}
