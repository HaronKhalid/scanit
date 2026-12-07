import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';

/// Immediate non-blocking entrypoint; SQLite, Vault, CameraX, and OCR
/// initialize lazily on first use to keep cold start under 2 seconds.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: ScanItApp()));
}
