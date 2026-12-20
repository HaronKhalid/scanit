import 'package:go_router/go_router.dart';

import '../library/folder_screen.dart';
import 'notifications_screen.dart';
import 'onboarding_screen.dart';
import 'search_screen.dart';

/// Path constants for full-screen routes owned by Home/Files.
abstract final class HomeRoutes {
  static const String search = '/search';
  static const String folder = '/folder/:folderId';
  static const String notifications = '/notifications';
  static const String onboarding = '/onboarding';

  static String folderPath(String folderId) => '/folder/$folderId';
  static String searchPath(String query) =>
      Uri(path: search, queryParameters: {'q': query}).toString();
}

/// Top-level (full-screen) routes owned by the Home/Files feature.
List<RouteBase> homeRoutes() => [
  GoRoute(
    path: HomeRoutes.search,
    builder: (context, state) =>
        SearchScreen(initialQuery: state.uri.queryParameters['q'] ?? ''),
  ),
  GoRoute(
    path: HomeRoutes.folder,
    builder: (context, state) =>
        FolderScreen(folderId: state.pathParameters['folderId'] ?? ''),
  ),
  GoRoute(
    path: HomeRoutes.notifications,
    builder: (context, state) => const NotificationsScreen(),
  ),
  GoRoute(
    path: HomeRoutes.onboarding,
    builder: (context, state) => const OnboardingScreen(),
  ),
];
