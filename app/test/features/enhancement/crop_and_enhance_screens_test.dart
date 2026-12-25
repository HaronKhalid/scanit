import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:scanit/core/models/models.dart';
import 'package:scanit/core/storage/database_helper.dart';
import 'package:scanit/core/storage/library_repository.dart';
import 'package:scanit/core/storage/vault_storage.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/enhancement/crop_perspective_screen.dart';
import 'package:scanit/features/enhancement/enhance_filter_screen.dart';
import 'package:scanit/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late VaultStorage vault;
  late LibraryRepository repo;
  late Uint8List originalBytes;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('scanit_enhance_widget_');
    dbHelper = DatabaseHelper(
      factory: databaseFactoryFfi,
      dbPathOverride: p.join(tempDir.path, 'enhance_widget.db'),
    );
    vault = VaultStorage(rootDirOverride: tempDir);
    repo = LibraryRepository(dbHelper: dbHelper, vaultStorage: vault);

    final im = img.Image(width: 200, height: 260, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(25, 28, 35));
    img.fillRect(
      im,
      x1: 30,
      y1: 35,
      x2: 170,
      y2: 225,
      color: img.ColorRgb8(240, 240, 240),
    );
    img.fillRect(
      im,
      x1: 50,
      y1: 80,
      x2: 150,
      y2: 92,
      color: img.ColorRgb8(30, 30, 30),
    );
    originalBytes = Uint8List.fromList(img.encodeJpg(im, quality: 92));

    final now = DateTime(2026, 12, 7);
    final origRel = vault.originalPageRelPath('doc1', 'page1');
    final procRel = vault.processedPageRelPath('doc1', 'page1');
    final thumbRel = vault.pageThumbnailRelPath('doc1', 'page1');
    await vault.writeBytesAtomic(origRel, originalBytes);
    await vault.writeBytesAtomic(procRel, originalBytes);
    await vault.writeBytesAtomic(thumbRel, originalBytes);

    final doc = ScanDocument(
      id: 'doc1',
      title: 'Test Scan',
      sourceType: DocumentSourceType.scan,
      pageCount: 1,
      byteSize: originalBytes.length,
      thumbnailRelPath: thumbRel,
      createdAt: now,
      updatedAt: now,
    );
    final page = ScanPage(
      id: 'page1',
      documentId: 'doc1',
      pageIndex: 0,
      originalRelPath: origRel,
      processedRelPath: procRel,
      thumbnailRelPath: thumbRel,
      width: 200,
      height: 260,
      enhancement: const EnhancementParams(
        filter: FilterPreset.original,
        autoDeskew: false,
        shadowRemoval: false,
      ),
    );
    await repo.insertDocumentWithPages(doc, [page]);
  });

  tearDown(() async {
    await dbHelper.close();
    if (tempDir.existsSync()) {
      for (var attempt = 0; attempt < 5; attempt++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    }
  });

  Widget wrap(Widget child) {
    return ProviderScope(
      child: MaterialApp(
        theme: ScanItTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );
  }

  testWidgets(
    'CropPerspectiveScreen displays quad handles, loupe on drag, and applies crop',
    (tester) async {
      ScanPage? appliedPage;

      await tester.pumpWidget(
        wrap(
          CropPerspectiveScreen(
            docId: 'doc1',
            pageId: 'page1',
            libraryRepositoryOverride: repo,
            vaultStorageOverride: vault,
            onCropApplied: (updated) => appliedPage = updated,
            useIsolate: false,
          ),
        ),
      );
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (find
            .bySemanticsLabel('Top-left crop handle')
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }

      expect(find.bySemanticsLabel('Top-left crop handle'), findsOneWidget);
      expect(find.bySemanticsLabel('Top-right crop handle'), findsOneWidget);
      expect(find.bySemanticsLabel('Bottom-right crop handle'), findsOneWidget);
      expect(find.bySemanticsLabel('Bottom-left crop handle'), findsOneWidget);
      expect(find.bySemanticsLabel('Auto Detect'), findsOneWidget);
      expect(find.bySemanticsLabel('Full Frame'), findsOneWidget);
      expect(find.bySemanticsLabel('Rotate 90 degrees'), findsOneWidget);
      expect(find.bySemanticsLabel('Apply Crop'), findsOneWidget);

      // Drag top-left handle and verify the 96dp circular loupe appears.
      final gesture = await tester.startGesture(
        tester.getCenter(find.bySemanticsLabel('Top-left crop handle')),
      );
      await gesture.moveBy(const Offset(25, 25));
      await tester.pump();
      expect(find.byType(ClipOval), findsOneWidget);
      await gesture.up();
      await tester.pump();
      expect(find.byType(ClipOval), findsNothing);

      // Tap Rotate & Apply Crop inside runAsync for real file/isolate I/O.
      await tester.tap(find.bySemanticsLabel('Rotate 90 degrees'));
      await tester.pump();

      await tester.tap(find.bySemanticsLabel('Apply Crop'));
      await tester.pump();
      for (var i = 0; i < 80 && appliedPage == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }

      expect(appliedPage, isNotNull);
      expect(appliedPage!.enhancement.rotationQuarterTurns, 1);
      expect(appliedPage!.enhancement.cropQuad.isFullFrame, isFalse);

      // Original raw file remains immutable.
      final origBytesAfter = await tester.runAsync(() async {
        final origFile = await vault.resolveFile(appliedPage!.originalRelPath);
        return origFile.readAsBytes();
      });
      expect(origBytesAfter, originalBytes);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'EnhanceFilterScreen renders all 5 presets, sliders, toggles, and saves non-destructively',
    (tester) async {
      ScanPage? savedPage;

      await tester.pumpWidget(
        wrap(
          EnhanceFilterScreen(
            docId: 'doc1',
            pageId: 'page1',
            libraryRepositoryOverride: repo,
            vaultStorageOverride: vault,
            onSaved: (updated) => savedPage = updated,
            useIsolate: false,
          ),
        ),
      );
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (find.bySemanticsLabel('Original filter').evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.bySemanticsLabel('Original filter'), findsOneWidget);
      expect(find.bySemanticsLabel('B&W filter'), findsOneWidget);
      expect(find.bySemanticsLabel('Grayscale filter'), findsOneWidget);
      expect(find.bySemanticsLabel('Color filter'), findsOneWidget);
      expect(find.bySemanticsLabel('Magic filter'), findsOneWidget);
      expect(find.bySemanticsLabel('Auto Deskew'), findsOneWidget);
      expect(find.bySemanticsLabel('Shadow Removal'), findsOneWidget);
      expect(find.bySemanticsLabel('Hold to compare original'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('B&W filter'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Shadow Removal'));
      await tester.pump();

      await tester.tap(find.bySemanticsLabel('Save'));
      await tester.pump();
      for (var i = 0; i < 80 && savedPage == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }

      expect(savedPage, isNotNull);
      expect(savedPage!.enhancement.filter, FilterPreset.bw);
      expect(savedPage!.enhancement.shadowRemoval, isTrue);

      final origBytesAfter = await tester.runAsync(() async {
        final origFile = await vault.resolveFile(savedPage!.originalRelPath);
        return origFile.readAsBytes();
      });
      expect(origBytesAfter, originalBytes);

      // Unmount widget and let any active preset-thumb Isolate finish before tearDown.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
    },
  );

  testWidgets('EnhanceFilterScreen previews slider changes instantly', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        EnhanceFilterScreen(
          docId: 'doc1',
          pageId: 'page1',
          libraryRepositoryOverride: repo,
          vaultStorageOverride: vault,
          useIsolate: false,
        ),
      ),
    );
    Future<void> settle([int steps = 80]) async {
      for (var i = 0; i < steps; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
    }

    await settle(60);
    // Let the first exact render finish so later changes are live deltas.
    await tester.tap(find.bySemanticsLabel('Magic filter'));
    await settle();

    final slider = find.byType(Slider).first;
    await tester.drag(slider, const Offset(60, 0));
    await tester.pump();
    // Immediately (before any re-render) the image is adjusted on screen.
    expect(find.byType(ColorFiltered), findsOneWidget);

    // After the exact render lands, the temporary filter goes away.
    await settle(120);
    expect(find.byType(ColorFiltered), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
  });
}
