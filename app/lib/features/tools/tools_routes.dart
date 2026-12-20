import 'package:go_router/go_router.dart';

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
}

/// Top-level (full-screen) routes owned by the Tools feature.
List<RouteBase> toolsRoutes() => const [];
