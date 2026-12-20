import 'package:go_router/go_router.dart';

import 'tool_screens.dart';

/// Path constants for the Tools feature. Every tool is a full-screen route.
abstract final class ToolsRoutes {
  static const String merge = '/tools/merge';
  static const String split = '/tools/split';
  static const String compress = '/tools/compress';
  static const String protect = '/tools/protect';
  static const String reorder = '/tools/reorder';
  static const String watermark = '/tools/watermark';
  static const String sign = '/tools/sign';
  static const String extractText = '/tools/extract-text';
  static const String pdfToImage = '/tools/pdf-to-image';
  static const String imageToPdf = '/tools/image-to-pdf';
  static const String pdfToWord = '/tools/pdf-to-word';
  static const String officeToPdf = '/tools/office-to-pdf';
  static const String openFile = '/tools/open-file';

  /// Office to PDF filtered to one family: `word`, `excel` or `powerpoint`.
  static String officeToPdfOf(String kind) => '$officeToPdf?kind=$kind';
}

String? _docId(GoRouterState state) => state.uri.queryParameters['docId'];

/// Top-level (full-screen) routes owned by the Tools feature.
List<RouteBase> toolsRoutes() => [
  GoRoute(
    path: ToolsRoutes.merge,
    builder: (_, s) => MergeToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.split,
    builder: (_, s) => SplitToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.compress,
    builder: (_, s) => CompressToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.protect,
    builder: (_, s) => ProtectToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.reorder,
    builder: (_, s) => ReorderToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.watermark,
    builder: (_, s) => WatermarkToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.sign,
    builder: (_, s) =>
        DocumentLauncherScreen(target: LauncherTarget.sign, docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.extractText,
    builder: (_, s) => DocumentLauncherScreen(
      target: LauncherTarget.extractText,
      docId: _docId(s),
    ),
  ),
  GoRoute(
    path: ToolsRoutes.pdfToImage,
    builder: (_, s) => PdfToImageToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.imageToPdf,
    builder: (_, _) => const ImageToPdfToolScreen(),
  ),
  GoRoute(
    path: ToolsRoutes.pdfToWord,
    builder: (_, s) => PdfToWordToolScreen(docId: _docId(s)),
  ),
  GoRoute(
    path: ToolsRoutes.officeToPdf,
    builder: (_, s) => OfficeToPdfToolScreen(
      kind: s.uri.queryParameters['kind'],
      docId: _docId(s),
    ),
  ),
  GoRoute(
    path: ToolsRoutes.openFile,
    builder: (_, _) => const OpenFileToolScreen(),
  ),
];
