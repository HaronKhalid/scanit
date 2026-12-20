import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import 'office_model.dart';
import 'viewer_routes.dart';

/// Whether [doc] is an office/text file shown by the in-app viewer.
bool isOfficeDocument(ScanDocument doc) {
  if (doc.sourceType == DocumentSourceType.importedOffice) return true;
  final rel = doc.importedPdfRelPath;
  if (rel == null || rel.isEmpty) return false;
  final format = OfficeFormat.fromPath(rel);
  return format != OfficeFormat.pdf && format != OfficeFormat.unknown;
}

/// Single entry point for opening a library document in the right screen.
/// All features should call this instead of pushing reader routes directly.
Future<void> openDocument(BuildContext context, ScanDocument doc) async {
  if (isOfficeDocument(doc)) {
    await context.push(ViewerRoutes.documentPath(doc.id));
    return;
  }
  await context.push('/reader/${doc.id}');
}
