import 'package:go_router/go_router.dart';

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
List<RouteBase> viewerRoutes() => const [];
