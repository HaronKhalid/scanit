import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:pdf_graphics/pdf_graphics.dart' as pg;
import 'package:xml/xml.dart';

import '../../core/models/models.dart';

class _DocxBuildPayload {
  const _DocxBuildPayload({
    required this.title,
    required this.pages,
    required this.pageImages,
    required this.ocrResults,
    required this.includeImages,
    required this.includeOcrText,
    this.sourcePdfBytes,
  });

  final String title;
  final List<ScanPage> pages;
  final Map<String, Uint8List> pageImages;
  final Map<String, OcrPageResult> ocrResults;
  final bool includeImages;
  final bool includeOcrText;
  final Uint8List? sourcePdfBytes;
}

/// Pure-Dart OOXML (`.docx`) builder running inside `Isolate.run(...)`.
class DocxExportService {
  const DocxExportService();

  /// Builds a `.docx` archive in memory inside a background `Isolate`.
  ///
  /// When [sourcePdfBytes] is provided (e.g. for `DocumentSourceType.importedPdf`),
  /// page text is extracted via `PdfTextExtractor.extract` inside the worker
  /// isolate and combined with any OCR text/images.
  Future<Uint8List> exportToBytes({
    required ScanDocument document,
    required List<ScanPage> pages,
    Map<String, OcrPageResult> ocrResults = const {},
    Map<String, Uint8List>? pageImages,
    String? vaultRootPath,
    Uint8List? sourcePdfBytes,
    bool includeImages = true,
    bool includeOcrText = true,
    bool useIsolate = true,
  }) async {
    final resolvedImages = <String, Uint8List>{...?pageImages};
    if (includeImages && vaultRootPath != null) {
      for (final page in pages) {
        if (resolvedImages.containsKey(page.id)) continue;
        final rel = page.processedRelPath.isNotEmpty
            ? page.processedRelPath
            : page.originalRelPath;
        if (rel.isEmpty) continue;
        final file = File(_joinPosix(vaultRootPath, rel));
        if (file.existsSync()) {
          resolvedImages[page.id] = await file.readAsBytes();
        }
      }
    }

    Uint8List? pdfBytes = sourcePdfBytes;
    if (pdfBytes == null &&
        document.sourceType == DocumentSourceType.importedPdf &&
        vaultRootPath != null &&
        document.importedPdfRelPath != null &&
        document.importedPdfRelPath!.isNotEmpty) {
      final pdfFile = File(
        _joinPosix(vaultRootPath, document.importedPdfRelPath!),
      );
      if (pdfFile.existsSync()) {
        pdfBytes = await pdfFile.readAsBytes();
      }
    }

    final payload = _DocxBuildPayload(
      title: document.title,
      pages: pages,
      pageImages: resolvedImages,
      ocrResults: ocrResults,
      includeImages: includeImages,
      includeOcrText: includeOcrText,
      sourcePdfBytes: pdfBytes,
    );

    if (!useIsolate) {
      return _buildDocxArchive(payload);
    }
    return Isolate.run(() => _buildDocxArchive(payload));
  }

  /// Builds a `.docx` file and writes it atomically to [outputPath].
  Future<File> exportToFile({
    required ScanDocument document,
    required List<ScanPage> pages,
    required String outputPath,
    Map<String, OcrPageResult> ocrResults = const {},
    Map<String, Uint8List>? pageImages,
    String? vaultRootPath,
    Uint8List? sourcePdfBytes,
    bool includeImages = true,
    bool includeOcrText = true,
    bool useIsolate = true,
  }) async {
    final bytes = await exportToBytes(
      document: document,
      pages: pages,
      ocrResults: ocrResults,
      pageImages: pageImages,
      vaultRootPath: vaultRootPath,
      sourcePdfBytes: sourcePdfBytes,
      includeImages: includeImages,
      includeOcrText: includeOcrText,
      useIsolate: useIsolate,
    );
    return _writeFileAtomic(outputPath, bytes);
  }

  /// Returns true when [text] contains any Arabic/Urdu Unicode characters.
  static bool containsArabicOrUrdu(String text) {
    for (final rune in text.runes) {
      if ((rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F) ||
          (rune >= 0x08A0 && rune <= 0x08FF) ||
          (rune >= 0xFB50 && rune <= 0xFDFF) ||
          (rune >= 0xFE70 && rune <= 0xFEFF)) {
        return true;
      }
    }
    return false;
  }
}

class _PageMediaEntry {
  const _PageMediaEntry({
    required this.pageIndex,
    required this.relId,
    required this.fileName,
    required this.bytes,
    required this.widthEmu,
    required this.heightEmu,
  });

  final int pageIndex;
  final String relId;
  final String fileName;
  final Uint8List bytes;
  final int widthEmu;
  final int heightEmu;
}

Uint8List _buildDocxArchive(_DocxBuildPayload payload) {
  const maxWidthEmu = 5734050; // ~6.27 inches (A4 printable width)
  const maxHeightEmu = 8229600; // 9.0 inches

  final pdfDoc = payload.sourcePdfBytes != null
      ? pdoc.PdfDocument.open(payload.sourcePdfBytes!)
      : null;
  final totalPages = payload.pages.isNotEmpty
      ? payload.pages.length
      : (pdfDoc?.pageCount ?? 0);

  final extractedPdfTexts = <int, String>{};
  if (pdfDoc != null && payload.includeOcrText) {
    for (var i = 0; i < pdfDoc.pageCount; i++) {
      final text = pg.PdfTextExtractor.extract(pdfDoc, i).text.trim();
      if (text.isNotEmpty) {
        extractedPdfTexts[i] = text;
      }
    }
  }

  final mediaByPageIndex = <int, _PageMediaEntry>{};
  for (var i = 0; i < payload.pages.length; i++) {
    final page = payload.pages[i];
    if (!payload.includeImages) continue;
    final imgBytes = payload.pageImages[page.id];
    if (imgBytes == null || imgBytes.isEmpty) continue;

    final pxW = page.width > 0 ? page.width : 1200;
    final pxH = page.height > 0 ? page.height : 1600;
    final scale = math.min(
      maxWidthEmu / (pxW * 9525.0),
      maxHeightEmu / (pxH * 9525.0),
    );
    final clampedScale = scale.isFinite && scale > 0 ? scale : 1.0;
    final cx = (pxW * 9525.0 * clampedScale).round().clamp(914400, maxWidthEmu);
    final cy = (pxH * 9525.0 * clampedScale).round().clamp(
      914400,
      maxHeightEmu,
    );

    final pageNum = i + 1;
    mediaByPageIndex[i] = _PageMediaEntry(
      pageIndex: i,
      relId: 'rId${i + 2}', // rId1 reserved for styles.xml
      fileName: 'page_$pageNum.jpg',
      bytes: imgBytes,
      widthEmu: cx,
      heightEmu: cy,
    );
  }

  final archive = Archive();

  void addXmlFile(String path, String xmlContent) {
    final data = utf8.encode(xmlContent);
    archive.addFile(ArchiveFile(path, data.length, data));
  }

  addXmlFile('[Content_Types].xml', _buildContentTypesXml());
  addXmlFile('_rels/.rels', _buildRootRelsXml());
  addXmlFile(
    'word/_rels/document.xml.rels',
    _buildDocumentRelsXml(mediaByPageIndex.values.toList(growable: false)),
  );
  addXmlFile('word/styles.xml', _buildStylesXml());
  addXmlFile(
    'word/document.xml',
    _buildDocumentXml(
      payload: payload,
      totalPages: totalPages,
      mediaByPageIndex: mediaByPageIndex,
      extractedPdfTexts: extractedPdfTexts,
    ),
  );

  for (final media in mediaByPageIndex.values) {
    archive.addFile(
      ArchiveFile(
        'word/media/${media.fileName}',
        media.bytes.length,
        media.bytes,
      ),
    );
  }

  final zipped = ZipEncoder().encode(archive);
  return Uint8List.fromList(zipped);
}

String _buildContentTypesXml() {
  final b = XmlBuilder();
  b.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
  b.element(
    'Types',
    nest: () {
      b.attribute(
        'xmlns',
        'http://schemas.openxmlformats.org/package/2006/content-types',
      );
      b.element(
        'Default',
        nest: () {
          b.attribute('Extension', 'rels');
          b.attribute(
            'ContentType',
            'application/vnd.openxmlformats-package.relationships+xml',
          );
        },
      );
      b.element(
        'Default',
        nest: () {
          b.attribute('Extension', 'xml');
          b.attribute('ContentType', 'application/xml');
        },
      );
      b.element(
        'Default',
        nest: () {
          b.attribute('Extension', 'jpg');
          b.attribute('ContentType', 'image/jpeg');
        },
      );
      b.element(
        'Default',
        nest: () {
          b.attribute('Extension', 'jpeg');
          b.attribute('ContentType', 'image/jpeg');
        },
      );
      b.element(
        'Default',
        nest: () {
          b.attribute('Extension', 'png');
          b.attribute('ContentType', 'image/png');
        },
      );
      b.element(
        'Override',
        nest: () {
          b.attribute('PartName', '/word/document.xml');
          b.attribute(
            'ContentType',
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml',
          );
        },
      );
      b.element(
        'Override',
        nest: () {
          b.attribute('PartName', '/word/styles.xml');
          b.attribute(
            'ContentType',
            'application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml',
          );
        },
      );
    },
  );
  return b.buildDocument().toXmlString(pretty: false);
}

String _buildRootRelsXml() {
  final b = XmlBuilder();
  b.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
  b.element(
    'Relationships',
    nest: () {
      b.attribute(
        'xmlns',
        'http://schemas.openxmlformats.org/package/2006/relationships',
      );
      b.element(
        'Relationship',
        nest: () {
          b.attribute('Id', 'rId1');
          b.attribute(
            'Type',
            'http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument',
          );
          b.attribute('Target', 'word/document.xml');
        },
      );
    },
  );
  return b.buildDocument().toXmlString(pretty: false);
}

String _buildDocumentRelsXml(List<_PageMediaEntry> mediaList) {
  final b = XmlBuilder();
  b.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
  b.element(
    'Relationships',
    nest: () {
      b.attribute(
        'xmlns',
        'http://schemas.openxmlformats.org/package/2006/relationships',
      );
      b.element(
        'Relationship',
        nest: () {
          b.attribute('Id', 'rId1');
          b.attribute(
            'Type',
            'http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles',
          );
          b.attribute('Target', 'styles.xml');
        },
      );
      for (final media in mediaList) {
        b.element(
          'Relationship',
          nest: () {
            b.attribute('Id', media.relId);
            b.attribute(
              'Type',
              'http://schemas.openxmlformats.org/officeDocument/2006/relationships/image',
            );
            b.attribute('Target', 'media/${media.fileName}');
          },
        );
      }
    },
  );
  return b.buildDocument().toXmlString(pretty: false);
}

String _buildStylesXml() {
  final b = XmlBuilder();
  b.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
  b.element(
    'w:styles',
    nest: () {
      b.attribute(
        'xmlns:w',
        'http://schemas.openxmlformats.org/wordprocessingml/2006/main',
      );
      b.element(
        'w:style',
        nest: () {
          b.attribute('w:type', 'paragraph');
          b.attribute('w:default', '1');
          b.attribute('w:styleId', 'Normal');
          b.element(
            'w:name',
            nest: () {
              b.attribute('w:val', 'Normal');
            },
          );
          b.element(
            'w:rPr',
            nest: () {
              b.element(
                'w:rFonts',
                nest: () {
                  b.attribute('w:ascii', 'Inter');
                  b.attribute('w:hAnsi', 'Inter');
                  b.attribute('w:cs', 'Noto Naskh Arabic');
                },
              );
              b.element(
                'w:sz',
                nest: () {
                  b.attribute('w:val', '22');
                },
              );
            },
          );
        },
      );
    },
  );
  return b.buildDocument().toXmlString(pretty: false);
}

String _buildDocumentXml({
  required _DocxBuildPayload payload,
  required int totalPages,
  required Map<int, _PageMediaEntry> mediaByPageIndex,
  required Map<int, String> extractedPdfTexts,
}) {
  final b = XmlBuilder();
  b.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
  b.element(
    'w:document',
    nest: () {
      b.attribute(
        'xmlns:w',
        'http://schemas.openxmlformats.org/wordprocessingml/2006/main',
      );
      b.attribute(
        'xmlns:r',
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
      );
      b.attribute(
        'xmlns:wp',
        'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing',
      );
      b.attribute(
        'xmlns:a',
        'http://schemas.openxmlformats.org/drawingml/2006/main',
      );
      b.attribute(
        'xmlns:pic',
        'http://schemas.openxmlformats.org/drawingml/2006/picture',
      );

      b.element(
        'w:body',
        nest: () {
          for (var i = 0; i < totalPages; i++) {
            final page = i < payload.pages.length ? payload.pages[i] : null;
            final media = mediaByPageIndex[i];
            if (media != null) {
              _writeImageParagraph(b, media);
            }

            if (payload.includeOcrText) {
              final ocr = page != null ? payload.ocrResults[page.id] : null;
              final ocrText = (ocr?.fullText.trim().isNotEmpty ?? false)
                  ? ocr!.fullText.trim()
                  : (page?.ocrPlainText.trim() ?? '');
              final pdfPageIndex = page?.pageIndex ?? i;
              final pdfText = extractedPdfTexts[pdfPageIndex] ?? '';
              final rawText = ocrText.isNotEmpty ? ocrText : pdfText;

              if (rawText.isNotEmpty) {
                final lines = rawText.split(RegExp(r'\r?\n'));
                for (final line in lines) {
                  final trimmed = line.trim();
                  if (trimmed.isEmpty) continue;
                  final isRtl =
                      DocxExportService.containsArabicOrUrdu(trimmed) ||
                      (ocr?.language == OcrLanguage.urd &&
                          !RegExp(r'^[A-Za-z0-9\s.,;:!?-]+$')
                              .hasMatch(trimmed));
                  _writeTextParagraph(b, trimmed, isRtl: isRtl);
                }
              }
            }

            if (i < totalPages - 1) {
              b.element(
                'w:p',
                nest: () {
                  b.element(
                    'w:r',
                    nest: () {
                      b.element(
                        'w:br',
                        nest: () {
                          b.attribute('w:type', 'page');
                        },
                      );
                    },
                  );
                },
              );
            }
          }

          b.element(
            'w:sectPr',
            nest: () {
              b.element(
                'w:pgSz',
                nest: () {
                  b.attribute('w:w', '11906');
                  b.attribute('w:h', '16838');
                },
              );
              b.element(
                'w:pgMar',
                nest: () {
                  b.attribute('w:top', '1440');
                  b.attribute('w:right', '1440');
                  b.attribute('w:bottom', '1440');
                  b.attribute('w:left', '1440');
                },
              );
            },
          );
        },
      );
    },
  );
  return b.buildDocument().toXmlString(pretty: false);
}

void _writeImageParagraph(XmlBuilder b, _PageMediaEntry media) {
  final docPrId = '${media.pageIndex + 1}';
  final cx = '${media.widthEmu}';
  final cy = '${media.heightEmu}';

  b.element(
    'w:p',
    nest: () {
      b.element(
        'w:r',
        nest: () {
          b.element(
            'w:drawing',
            nest: () {
              b.element(
                'wp:inline',
                nest: () {
                  b.attribute('distT', '0');
                  b.attribute('distB', '0');
                  b.attribute('distL', '0');
                  b.attribute('distR', '0');
                  b.element(
                    'wp:extent',
                    nest: () {
                      b.attribute('cx', cx);
                      b.attribute('cy', cy);
                    },
                  );
                  b.element(
                    'wp:effectExtent',
                    nest: () {
                      b.attribute('l', '0');
                      b.attribute('t', '0');
                      b.attribute('r', '0');
                      b.attribute('b', '0');
                    },
                  );
                  b.element(
                    'wp:docPr',
                    nest: () {
                      b.attribute('id', docPrId);
                      b.attribute('name', 'Page $docPrId');
                    },
                  );
                  b.element(
                    'wp:cNvGraphicFramePr',
                    nest: () {
                      b.element(
                        'a:graphicFrameLocks',
                        nest: () {
                          b.attribute('noChangeAspect', '1');
                        },
                      );
                    },
                  );
                  b.element(
                    'a:graphic',
                    nest: () {
                      b.element(
                        'a:graphicData',
                        nest: () {
                          b.attribute(
                            'uri',
                            'http://schemas.openxmlformats.org/drawingml/2006/picture',
                          );
                          b.element(
                            'pic:pic',
                            nest: () {
                              b.element(
                                'pic:nvPicPr',
                                nest: () {
                                  b.element(
                                    'pic:cNvPr',
                                    nest: () {
                                      b.attribute('id', docPrId);
                                      b.attribute('name', media.fileName);
                                    },
                                  );
                                  b.element('pic:cNvPicPr');
                                },
                              );
                              b.element(
                                'pic:blipFill',
                                nest: () {
                                  b.element(
                                    'a:blip',
                                    nest: () {
                                      b.attribute('r:embed', media.relId);
                                    },
                                  );
                                  b.element(
                                    'a:stretch',
                                    nest: () {
                                      b.element('a:fillRect');
                                    },
                                  );
                                },
                              );
                              b.element(
                                'pic:spPr',
                                nest: () {
                                  b.element(
                                    'a:xfrm',
                                    nest: () {
                                      b.element(
                                        'a:off',
                                        nest: () {
                                          b.attribute('x', '0');
                                          b.attribute('y', '0');
                                        },
                                      );
                                      b.element(
                                        'a:ext',
                                        nest: () {
                                          b.attribute('cx', cx);
                                          b.attribute('cy', cy);
                                        },
                                      );
                                    },
                                  );
                                  b.element(
                                    'a:prstGeom',
                                    nest: () {
                                      b.attribute('prst', 'rect');
                                      b.element('a:avLst');
                                    },
                                  );
                                },
                              );
                            },
                          );
                        },
                      );
                    },
                  );
                },
              );
            },
          );
        },
      );
    },
  );
}

void _writeTextParagraph(XmlBuilder b, String text, {required bool isRtl}) {
  b.element(
    'w:p',
    nest: () {
      if (isRtl) {
        b.element(
          'w:pPr',
          nest: () {
            b.element('w:bidi');
          },
        );
      }
      b.element(
        'w:r',
        nest: () {
          if (isRtl) {
            b.element(
              'w:rPr',
              nest: () {
                b.element('w:rtl');
              },
            );
          }
          b.element(
            'w:t',
            nest: () {
              b.attribute('xml:space', 'preserve');
              b.text(text);
            },
          );
        },
      );
    },
  );
}

int _docxTmpSeq = 0;

Future<File> _writeFileAtomic(String outputPath, Uint8List bytes) async {
  final target = File(outputPath);
  await target.parent.create(recursive: true);
  final tmp = File(
    '${target.path}.tmp.$pid.${_docxTmpSeq++}.${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    const maxAttempts = 8;
    for (var attempt = 1; ; attempt++) {
      try {
        if (target.existsSync()) {
          await target.delete();
        }
        return await tmp.rename(target.path);
      } on FileSystemException catch (e) {
        final code = e.osError?.errorCode;
        if ((code != 5 && code != 32) || attempt >= maxAttempts) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 5 * attempt));
      }
    }
  } catch (_) {
    if (tmp.existsSync()) {
      try {
        await tmp.delete();
      } catch (_) {}
    }
    rethrow;
  }
}

String _joinPosix(String rootPath, String relPath) {
  final parts = relPath.split('/').where((s) => s.isNotEmpty).toList();
  return p.joinAll([rootPath, ...parts]);
}

final docxExportServiceProvider = Provider<DocxExportService>(
  (ref) => const DocxExportService(),
);
