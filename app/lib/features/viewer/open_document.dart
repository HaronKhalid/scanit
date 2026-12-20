import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';

/// Single entry point for opening a library document in the right screen.
/// All features should call this instead of pushing reader routes directly.
Future<void> openDocument(BuildContext context, ScanDocument doc) async {
  await context.push('/reader/${doc.id}');
}
