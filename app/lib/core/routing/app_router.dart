import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_document/pdf_document.dart' as pdoc;
import 'package:uuid/uuid.dart';

import '../../features/editor/document_editor_screen.dart';
import '../../features/editor/pdf_manipulation_service.dart';
import '../../features/enhancement/crop_perspective_screen.dart';
import '../../features/enhancement/enhance_filter_screen.dart';
import '../../features/export/export_sheet.dart';
import '../../features/export/pdf_export_service.dart';
import '../../features/home/home_routes.dart';
import '../../features/home/home_screen.dart';
import '../../features/library/library_controller.dart';
import '../../features/library/library_screen.dart';
import '../../features/ocr/ocr_screen.dart';
import '../../features/reader/document_reader_screen.dart';
import '../../features/scanner/document_importer.dart';
import '../../features/scanner/scanner_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/tools/tools_routes.dart';
import '../../features/tools/tools_screen.dart';
import '../../features/viewer/viewer_routes.dart';
import '../../l10n/app_localizations.dart';
import '../models/models.dart';
import '../storage/library_repository.dart';
import '../storage/settings_repository.dart';
import '../storage/vault_storage.dart';
import '../theme/scanit_tokens.dart';
import '../widgets/adaptive_scaffold.dart';
import '../widgets/scanit_ui.dart';
import '../widgets/empty_state_view.dart';

/// Canonical GoRouter path definitions for ScanIt.
abstract final class ScanItRoutes {
  static const String home = '/home';
  static const String tools = '/tools';
  static const String library = '/library';
  static const String scanner = '/scanner';
  static const String crop = '/crop/:docId/:pageId';
  static const String enhance = '/enhance/:docId/:pageId';
  static const String ocr = '/ocr/:docId';
  static const String editor = '/editor/:docId';
  static const String reader = '/reader/:docId';
  static const String settings = '/settings';

  static String cropPath(String docId, String pageId) => '/crop/$docId/$pageId';
  static String enhancePath(String docId, String pageId) =>
      '/enhance/$docId/$pageId';
  static String ocrPath(String docId) => '/ocr/$docId';
  static String editorPath(String docId) => '/editor/$docId';
  static String readerPath(String docId) => '/reader/$docId';
}

/// Extensible builder registry allowing feature milestones to replace
/// placeholder screens cleanly without circular core/feature dependencies.
class RouteBuilderRegistry {
  const RouteBuilderRegistry({
    this.libraryBuilder,
    this.scannerBuilder,
    this.scannerTargetBuilder,
    this.cropBuilder,
    this.enhanceBuilder,
    this.ocrBuilder,
    this.editorBuilder,
    this.readerBuilder,
    this.settingsBuilder,
  });

  final WidgetBuilder? libraryBuilder;
  final WidgetBuilder? scannerBuilder;
  final Widget Function(BuildContext context, String? targetDocumentId)?
  scannerTargetBuilder;
  final Widget Function(BuildContext context, String docId, String pageId)?
  cropBuilder;
  final Widget Function(BuildContext context, String docId, String pageId)?
  enhanceBuilder;
  final Widget Function(BuildContext context, String docId)? ocrBuilder;
  final Widget Function(BuildContext context, String docId)? editorBuilder;
  final Widget Function(BuildContext context, String docId)? readerBuilder;
  final WidgetBuilder? settingsBuilder;
}

final routeRegistryProvider = Provider<RouteBuilderRegistry>((ref) {
  Widget buildScanner(BuildContext context, String? targetDocId) {
    return ScannerScreen(
      targetDocumentId: targetDocId,
      onScanComplete: (doc, pages) {
        unawaited(ref.read(libraryControllerProvider.notifier).refresh());
        if (targetDocId != null) {
          if (context.canPop()) {
            context.pop(doc);
          } else {
            context.go(ScanItRoutes.editorPath(targetDocId));
          }
          return;
        }
        if (doc.sourceType != DocumentSourceType.importedPdf &&
            pages.isNotEmpty) {
          context.pushReplacement(
            ScanItRoutes.cropPath(doc.id, pages.first.id),
          );
        } else {
          context.pushReplacement(ScanItRoutes.readerPath(doc.id));
        }
      },
    );
  }

  return RouteBuilderRegistry(
    libraryBuilder: (context) => LibraryScreen(
      onImportDocument: (_) async {
        final settings = ref.read(appSettingsProvider);
        final importer = ref.read(documentImporterProvider);
        await importer.importFromFiles(
          quality: settings.defaultQuality,
          autoDetectQuad: settings.autoEdgeDetect,
        );
        await ref.read(libraryControllerProvider.notifier).refresh();
      },
      onExportDocument: (doc, {format}) async {
        if (!context.mounted) return;
        await ExportSheet.show(
          context,
          documentId: doc.id,
          initialFormat: format == 'docx'
              ? ExportFormat.docx
              : ExportFormat.pdf,
        );
      },
      onMergeDocuments: (docs) async {
        if (docs.length < 2) return;
        await _mergeSelectedDocuments(context, ref, docs);
      },
    ),
    scannerBuilder: (context) => buildScanner(context, null),
    scannerTargetBuilder: buildScanner,
    cropBuilder: (context, docId, pageId) => CropPerspectiveScreen(
      docId: docId,
      pageId: pageId,
      onCropApplied: (updatedPage) {
        unawaited(ref.read(libraryControllerProvider.notifier).refresh());
        context.pushReplacement(
          ScanItRoutes.enhancePath(docId, updatedPage.id),
        );
      },
    ),
    enhanceBuilder: (context, docId, pageId) => EnhanceFilterScreen(
      docId: docId,
      pageId: pageId,
      onSaved: (_) {
        unawaited(ref.read(libraryControllerProvider.notifier).refresh());
        context.pushReplacement(ScanItRoutes.readerPath(docId));
      },
    ),
    ocrBuilder: (context, docId) => OcrScreen(
      documentId: docId,
      onExportPdf: (doc, _) => ExportSheet.show(
        context,
        documentId: doc.id,
        initialFormat: ExportFormat.pdf,
      ),
      onExportDocx: (doc, _) => ExportSheet.show(
        context,
        documentId: doc.id,
        initialFormat: ExportFormat.docx,
      ),
    ),
    editorBuilder: (context, docId) => DocumentEditorScreen(
      documentId: docId,
      onExportRequested: (doc, watermark) => ExportSheet.show(
        context,
        documentId: doc.id,
        initialWatermark: watermark,
      ),
      onAddPageRequested: () async {
        await context.push('${ScanItRoutes.scanner}?docId=$docId');
      },
    ),
    readerBuilder: (context, docId) => DocumentReaderScreen(
      documentId: docId,
      onExportDocument: (doc) => ExportSheet.show(context, documentId: doc.id),
    ),
    settingsBuilder: (_) => const SettingsScreen(),
  );
});

Future<void> _mergeSelectedDocuments(
  BuildContext context,
  Ref ref,
  List<ScanDocument> docs,
) async {
  if (docs.length < 2) return;
  final repo = ref.read(libraryRepositoryProvider);
  final vault = ref.read(vaultStorageProvider);
  final vaultRoot = await vault.getVaultRoot();
  final pdfManip = ref.read(pdfManipulationServiceProvider);
  final pdfExport = ref.read(pdfExportServiceProvider);

  final tempFiles = <File>[];
  final pdfPaths = <String>[];
  PdfExportFontBundle? cachedFonts;

  try {
    for (final doc in docs) {
      if (doc.sourceType == DocumentSourceType.importedPdf &&
          doc.importedPdfRelPath != null &&
          doc.importedPdfRelPath!.isNotEmpty) {
        final pdfFile = await vault.resolveFile(doc.importedPdfRelPath!);
        if (pdfFile.existsSync()) {
          pdfPaths.add(pdfFile.path);
          continue;
        }
      }

      final pages = await repo.getPagesForDocument(doc.id);
      if (pages.isEmpty) continue;
      cachedFonts ??= await PdfExportFontBundle.loadFromAssets();
      final tempFile = await vault.resolveFile(
        vault.tempRelPath(
          'merge_${doc.id}_${DateTime.now().microsecondsSinceEpoch}.pdf',
        ),
      );
      await pdfExport.exportToFile(
        document: doc,
        pages: pages,
        fonts: cachedFonts,
        outputPath: tempFile.path,
        vaultRootPath: vaultRoot.path,
      );
      tempFiles.add(tempFile);
      pdfPaths.add(tempFile.path);
    }

    if (pdfPaths.length < 2) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Select at least 2 documents with pages to merge.'),
          ),
        );
      }
      return;
    }

    final newId = const Uuid().v4();
    final outRel = vault.importedPdfRelPath(newId);
    final outFile = await vault.resolveFile(outRel);
    await pdfManip.mergePdfs(pdfPaths, outFile.path);

    final bytes = await outFile.readAsBytes();
    final parsed = pdoc.PdfDocument.open(bytes);
    final pageCount = parsed.pageCount;

    String? thumbRel;
    final firstThumbBytes = await const DefaultPdfImportInspector()
        .renderFirstPageThumbnail(outFile.path);
    if (firstThumbBytes != null && firstThumbBytes.isNotEmpty) {
      thumbRel = vault.documentThumbnailRelPath(newId);
      await vault.writeBytesAtomic(thumbRel, firstThumbBytes);
    }

    final now = DateTime.now();
    final mergedDoc = ScanDocument(
      id: newId,
      title: '${docs.first.title} (Merged)',
      folderId: docs.first.folderId,
      sourceType: DocumentSourceType.importedPdf,
      importedPdfRelPath: outRel,
      pageCount: pageCount,
      byteSize: bytes.length,
      thumbnailRelPath: thumbRel,
      createdAt: now,
      updatedAt: now,
    );
    await repo.insertDocumentWithPages(mergedDoc, const []);
    await ref.read(libraryControllerProvider.notifier).refresh();

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Merged $pageCount pages into "${mergedDoc.title}"'),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Merge failed: $e')));
    }
  } finally {
    for (final tmp in tempFiles) {
      if (tmp.existsSync()) {
        await tmp.delete();
      }
    }
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final registry = ref.watch(routeRegistryProvider);

  FutureOr<bool> refreshLibraryOnExit(
    BuildContext context,
    GoRouterState state,
  ) {
    if (registry.libraryBuilder != null && ref.mounted) {
      Future<void>.microtask(() {
        if (ref.mounted) {
          unawaited(ref.read(libraryControllerProvider.notifier).refresh());
        }
      });
    }
    return true;
  }

  return GoRouter(
    initialLocation: ScanItRoutes.home,
    // Files opened from other apps arrive through OpenWithService. If the
    // platform ever forwards a raw content:// or file:// URI as a route,
    // open it in the viewer instead of showing "Page Not Found".
    redirect: (context, state) {
      final uri = state.uri;
      if (uri.scheme == 'content' || uri.scheme == 'file') {
        return uri.scheme == 'file'
            ? ViewerRoutes.filePath(uri.toFilePath())
            : ScanItRoutes.home;
      }
      return null;
    },
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          final l10n = AppLocalizations.of(context);
          final destinations = [
            AdaptiveDestination(
              label: l10n.navHome,
              iconPath: ScanItIcons.home,
              route: ScanItRoutes.home,
            ),
            AdaptiveDestination(
              label: l10n.navFiles,
              iconPath: ScanItIcons.files,
              route: ScanItRoutes.library,
            ),
            AdaptiveDestination(
              label: l10n.navTools,
              iconPath: ScanItIcons.tools,
              route: ScanItRoutes.tools,
            ),
            AdaptiveDestination(
              label: l10n.navMe,
              iconPath: ScanItIcons.me,
              route: ScanItRoutes.settings,
            ),
          ];
          return AdaptiveScaffold(
            selectedIndex: navigationShell.currentIndex,
            destinations: destinations,
            onDestinationSelected: (idx) => navigationShell.goBranch(
              idx,
              initialLocation: idx == navigationShell.currentIndex,
            ),
            scanLabel: l10n.navScanner,
            onScanPressed: () async {
              await context.push(ScanItRoutes.scanner);
              if (registry.libraryBuilder != null && ref.mounted) {
                await ref.read(libraryControllerProvider.notifier).refresh();
              }
            },
            body: navigationShell,
          );
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: ScanItRoutes.home,
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: ScanItRoutes.library,
                builder: (context, state) =>
                    registry.libraryBuilder?.call(context) ??
                    const _LibraryPlaceholderScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: ScanItRoutes.tools,
                builder: (context, state) => const ToolsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: ScanItRoutes.settings,
                builder: (context, state) =>
                    registry.settingsBuilder?.call(context) ??
                    const _SettingsPlaceholderScreen(),
              ),
            ],
          ),
        ],
      ),
      ...homeRoutes(),
      ...toolsRoutes(),
      ...viewerRoutes(),
      GoRoute(
        path: ScanItRoutes.scanner,
        onExit: refreshLibraryOnExit,
        builder: (context, state) {
          final l10n = AppLocalizations.of(context);
          final rawDocId = state.uri.queryParameters['docId'];
          final targetDocId = (rawDocId != null && rawDocId.trim().isNotEmpty)
              ? rawDocId.trim()
              : null;
          return registry.scannerTargetBuilder?.call(context, targetDocId) ??
              registry.scannerBuilder?.call(context) ??
              _PlaceholderModuleScreen(title: l10n.navScanner);
        },
      ),
      GoRoute(
        path: ScanItRoutes.crop,
        onExit: refreshLibraryOnExit,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final pageId = state.pathParameters['pageId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.cropBuilder?.call(context, docId, pageId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenCropTitle,
                subtitle: '$docId / $pageId',
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.enhance,
        onExit: refreshLibraryOnExit,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final pageId = state.pathParameters['pageId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.enhanceBuilder?.call(context, docId, pageId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenEnhanceTitle,
                subtitle: '$docId / $pageId',
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.ocr,
        onExit: refreshLibraryOnExit,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.ocrBuilder?.call(context, docId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenOcrTitle,
                subtitle: docId,
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.editor,
        onExit: refreshLibraryOnExit,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.editorBuilder?.call(context, docId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenEditorTitle,
                subtitle: docId,
              );
        },
      ),
      GoRoute(
        path: ScanItRoutes.reader,
        onExit: refreshLibraryOnExit,
        builder: (context, state) {
          final docId = state.pathParameters['docId'] ?? '';
          final l10n = AppLocalizations.of(context);
          return registry.readerBuilder?.call(context, docId) ??
              _PlaceholderModuleScreen(
                title: l10n.screenReaderTitle,
                subtitle: docId,
              );
        },
      ),
    ],
  );
});

class _LibraryPlaceholderScreen extends StatelessWidget {
  const _LibraryPlaceholderScreen();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appTitle)),
      body: EmptyStateView(
        title: l10n.emptyLibraryTitle,
        subtitle: l10n.emptyLibrarySubtitle,
        primaryLabel: l10n.actionScanDocument,
        onPrimaryPressed: () => context.push(ScanItRoutes.scanner),
      ),
    );
  }
}

class _SettingsPlaceholderScreen extends StatelessWidget {
  const _SettingsPlaceholderScreen();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: Padding(
        padding: const EdgeInsets.all(ScanItTokens.spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: ScanItTokens.spaceMd,
                vertical: ScanItTokens.spaceSm,
              ),
              decoration: BoxDecoration(
                color: tokens.brandPrimaryContainer,
                borderRadius: BorderRadius.circular(ScanItTokens.radiusFull),
              ),
              child: Text(
                l10n.offlineBadge,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: tokens.onBrandPrimaryContainer),
              ),
            ),
            const SizedBox(height: ScanItTokens.spaceLg),
            Text(l10n.placeholderScreenNotice),
          ],
        ),
      ),
    );
  }
}

class _PlaceholderModuleScreen extends StatelessWidget {
  const _PlaceholderModuleScreen({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: EmptyStateView(
        title: title,
        subtitle: subtitle == null
            ? l10n.placeholderScreenNotice
            : '${l10n.placeholderScreenNotice}\n$subtitle',
      ),
    );
  }
}
