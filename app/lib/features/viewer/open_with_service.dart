import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Receives files shared to ScanIt from other apps ("Open with ScanIt" /
/// "Share to ScanIt"). The Android side copies the incoming content URI into
/// the app cache and hands over its absolute path.
class OpenWithService {
  OpenWithService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.scanit.app/open_with';

  final MethodChannel _channel;
  final StreamController<String> _files = StreamController.broadcast();
  bool _started = false;

  /// Paths of files opened while the app is running.
  Stream<String> get files => _files.stream;

  /// Starts listening and returns the file that launched the app, if any.
  Future<String?> start() async {
    if (!_started) {
      _started = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'openFile' && call.arguments is String) {
          _files.add(call.arguments as String);
        }
        return null;
      });
    }
    try {
      return await _channel.invokeMethod<String>('getInitialFile');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('OpenWithService: ${e.message}');
      return null;
    }
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_files.close());
  }
}
