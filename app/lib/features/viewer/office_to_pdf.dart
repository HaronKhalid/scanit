import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Converts office/text documents (docx, xlsx, pptx, txt, csv, ...) to PDF
/// fully on-device. Implemented by the viewer feature.
abstract class OfficeToPdfConverter {
  /// Lower-case extensions (without dot) this converter accepts.
  Set<String> get supportedExtensions;

  bool supports(String extension) =>
      supportedExtensions.contains(extension.toLowerCase().replaceAll('.', ''));

  /// Writes a PDF rendition of [inputPath] to [outputPath].
  Future<void> convert({required String inputPath, required String outputPath});
}

class _UnimplementedOfficeToPdfConverter extends OfficeToPdfConverter {
  @override
  Set<String> get supportedExtensions => const {};

  @override
  Future<void> convert({
    required String inputPath,
    required String outputPath,
  }) async {
    throw UnsupportedError('Office to PDF conversion is not available yet.');
  }
}

final officeToPdfConverterProvider = Provider<OfficeToPdfConverter>(
  (ref) => _UnimplementedOfficeToPdfConverter(),
);
