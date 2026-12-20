import 'package:go_router/go_router.dart';

import 'document_viewer_screen.dart';

/// Path constants for the office/document viewer feature.
abstract final class ViewerRoutes {
  /// View a library document that was imported from an office/text file.
  static const String document = '/viewer/doc/:docId';

  /// View any local file by absolute path (`?path=...`), e.g. files opened
  /// via "Open with ScanIt" or picked from the Tools tab.
  static const String file = '/viewer/file';

  static String documentPath(String docId) => '/viewer/doc/$docId';
  static String filePath(String absolutePath) =>
      Uri(path: file, queryParameters: {'path': absolutePath}).toString();
}

/// Top-level routes owned by the office/document viewer feature.
List<RouteBase> viewerRoutes() => [
  GoRoute(
    path: ViewerRoutes.document,
    builder: (context, state) =>
        DocumentViewerScreen(documentId: state.pathParameters['docId']),
  ),
  GoRoute(
    path: ViewerRoutes.file,
    builder: (context, state) =>
        DocumentViewerScreen(filePath: state.uri.queryParameters['path']),
  ),
];
