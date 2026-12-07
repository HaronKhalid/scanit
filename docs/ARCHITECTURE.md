# ScanIt System Architecture (`ARCHITECTURE.md`)

This document defines the modular architecture, data schemas, storage layout, background isolate pipelines, camera power/lifecycle invariants, native OCR channel contract, and Phase 3 implementation task breakdown for **ScanIt**.

---

## 1. Architectural Principles

1. **Offline-First & Zero-Network Guarantee:** Every feature runs locally using on-device storage, isolates, Android `PdfRenderer`, and `tesseract4android`. No network clients, accounts, ads, or analytics exist.
2. **Non-Blocking Startup (< 2.0 s Cold Start):** `main()` immediately boots `ProviderScope` + `ScanItApp` without synchronously opening SQLite, scanning vault directories, initializing CameraX, or copying `tessdata` assets. Heavy subsystems initialize lazily when first accessed.
3. **UI-Thread Isolation (60 fps / < 150 MB Idle RAM):** Pixel decoding, edge detection, perspective warping, enhancement filters, PDF assembly, PDF manipulation, and `.docx` generation run in background `Isolate` workers; OCR runs on Kotlin `Dispatchers.IO`.
4. **Hardware Power Discipline:** CameraX is instantiated strictly on `/scanner` entry after permission grant, disposed synchronously on lifecycle pause/background or route exit, and auto-released after 90 seconds of inactivity.

---

## 2. Module Layout & Dependency Graph

```text
app/lib/
├── main.dart                  # Immediate runApp(ProviderScope(child: ScanItApp()))
├── app.dart                   # MaterialApp.router, EN/UR l10n, Light/Dark theme
├── l10n/                      # app_en.arb, app_ur.arb + generated AppLocalizations
├── core/
│   ├── theme/                 # ScanItTokens ThemeExtension + Light/Dark ThemeData
│   ├── routing/               # ScanItRoutes + GoRouter adaptive navigation shell
│   ├── models/                # Immutable domain models, enums, JSON codecs
│   ├── storage/               # DatabaseHelper, VaultStorage, LibraryRepository, SettingsRepository
│   ├── utils/                 # LruMemoryCache<K,V>, PerfTracer
│   └── widgets/               # AdaptiveScaffold (<600dp NavigationBar / >=600dp NavigationRail), EmptyStateView
└── features/
    ├── scanner/               # CameraLifecycleController, EdgeDetector, ScannerScreen, BatchReviewStrip
    ├── enhancement/           # Pure-Dart Isolate CV pipeline, CropPerspectiveScreen, EnhanceFilterScreen
    ├── ocr/                   # OcrService interface + MethodChannel impl, OcrScreen, OcrTextSheet
    ├── export/                # PdfExportService, DocxExportService, ExportSheet
    ├── editor/                # PdfManipulationService, DocumentEditorScreen, SignaturePadScreen, AnnotationOverlay
    ├── reader/                # PdfPageRenderer seam, PdfSearchService, DocumentReaderScreen
    ├── library/               # LibraryController, LibraryScreen
    └── settings/              # StorageAnalyzer, SettingsScreen
```

### Dependency Rules
- `core/models` and `core/utils` depend only on Dart/Flutter core (`foundation`, `ui`, `flutter`).
- `core/storage` depends on `core/models`, `sqflite`, `path_provider`, `shared_preferences`.
- `core/theme` and `core/widgets` depend on `flutter/material.dart` and `core/theme/scanit_tokens.dart`.
- `features/*` may depend on `core/*` and on well-defined service interfaces in sibling features (e.g., `export` consumes `OcrPageResult` from `core/models`; `editor` and `reader` depend on `core/storage` and `core/models`), never creating circular imports.
- `core/routing/app_router.dart` acts as the top-level composition router connecting screens cleanly.

---

## 3. Data Model & SQLite Schema (`scanit.db`, Version 1)

### 3.1 Core Domain Models (`app/lib/core/models/`)
- **`ScanQuality`**: `low(1200, 70)`, `medium(1800, 82)`, `high(2480, 92)`, `original(0, 95)`.
- **`FilterPreset`**: `original`, `bw`, `grayscale`, `color`, `magic`.
- **`OcrLanguage`**: `eng('eng')`, `urd('urd')`, `engUrd('eng+urd')`.
- **`QuadPoints`**: 4 normalized `[0.0, 1.0]` corners (`topLeft`, `topRight`, `bottomRight`, `bottomLeft`), defaulting to `QuadPoints.fullFrame`.
- **`EnhancementParams`**: `filter`, `brightness (-1..+1)`, `contrast (0.5..2.0)`, `rotationQuarterTurns (0..3)`, `fineSkewDegrees (-15..+15)`, `autoDeskew`, `shadowRemoval`, `cropQuad`.
- **`Folder`**: `id`, `name`, `parentId`, `colorHex`, `createdAt`, `updatedAt`.
- **`ScanDocument`**: `id`, `title`, `folderId`, `sourceType` (`scan`, `importedPdf`, `importedImage`), `importedPdfRelPath`, `pageCount`, `byteSize`, `thumbnailRelPath`, `ocrTextCache`, `createdAt`, `updatedAt`.
- **`ScanPage`**: `id`, `documentId`, `pageIndex`, `originalRelPath`, `processedRelPath`, `thumbnailRelPath`, `width`, `height`, `enhancement`, `ocrJsonRelPath`, `ocrPlainText`, `annotationsJson`.
- **`OcrWordBox`** & **`OcrPageResult`**: Normalized `[0..1]` word coordinates, confidence, `isRtl` flag, full text, language, duration.
- **`PageAnnotation` (sealed hierarchy)**: `HighlightAnnotation`, `InkAnnotation`, `TextAnnotation`, `ShapeAnnotation`, `SignatureAnnotation` with polymorphic `type` JSON serialization.
- **`WatermarkConfig`**: `enabled`, `text`, `opacity`, `angleDegrees`, `fontSize`, `tiled`, `colorHex`.
- **`SignatureAsset`**: `id`, `name`, `imageRelPath`, `createdAt`.
- **`AppSettings`**: `themeMode`, `localeCode` (`en`/`ur`), `defaultQuality`, `defaultOcrLanguage`, `autoEdgeDetect`, `autoSaveToGallery` (default `false`).

### 3.2 SQLite Schema
```sql
CREATE TABLE folders (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  parent_id TEXT,
  color_hex INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE documents (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  folder_id TEXT,
  source_type TEXT NOT NULL,
  imported_pdf_rel_path TEXT,
  page_count INTEGER NOT NULL,
  byte_size INTEGER NOT NULL,
  thumbnail_rel_path TEXT,
  ocr_text_cache TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  FOREIGN KEY(folder_id) REFERENCES folders(id) ON DELETE SET NULL
);

CREATE TABLE pages (
  id TEXT PRIMARY KEY,
  document_id TEXT NOT NULL,
  page_index INTEGER NOT NULL,
  original_rel_path TEXT NOT NULL,
  processed_rel_path TEXT NOT NULL,
  thumbnail_rel_path TEXT NOT NULL,
  width INTEGER NOT NULL,
  height INTEGER NOT NULL,
  enhancement_json TEXT NOT NULL,
  ocr_json_rel_path TEXT,
  ocr_plain_text TEXT NOT NULL DEFAULT '',
  annotations_json TEXT NOT NULL DEFAULT '[]',
  FOREIGN KEY(document_id) REFERENCES documents(id) ON DELETE CASCADE
);

CREATE TABLE signatures (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  image_rel_path TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE INDEX idx_documents_folder ON documents(folder_id);
CREATE INDEX idx_documents_updated ON documents(updated_at DESC);
CREATE INDEX idx_pages_doc_order ON pages(document_id, page_index);
```

### 3.3 Transactional & Lazy PDF Invariants
- Multi-row mutations (creating a document + pages, reordering/deleting pages, deleting a folder or document) run inside `db.transaction(...)`.
- **`importedPdf` Lazy Page Invariant:** Importing an existing PDF stores the PDF inside `vault/docs/<docId>/source.pdf` (`importedPdfRelPath`) and generates only page 0's thumbnail lazily. `pages` rows initially store empty `originalRelPath`/`processedRelPath` and are rasterized only if a user invokes enhancement or OCR on a page.
- **Non-Destructive Editing:** `originalRelPath` is immutable; changing crop, skew, shadow removal, or filters always re-renders `processedRelPath` atomically from `originalRelPath`.

---

## 4. `VaultStorage` Directory Layout & Atomic Writes

All binary artifacts live inside `getApplicationDocumentsDirectory()/scanit_vault/` and are referenced in SQLite by vault-relative POSIX paths (preventing breakage across app container relocations):

```text
<app_documents>/scanit_vault/
├── docs/
│   └── <docId>/
│       ├── source.pdf                  # Optional imported PDF
│       ├── thumb.jpg                   # Document cover thumbnail (300px wide)
│       ├── pages/
│       │   ├── <pageId>_orig.jpg       # Immutable raw capture/import
│       │   ├── <pageId>_proc.jpg       # Enhanced/cropped output
│       │   └── <pageId>_thumb.jpg      # Page thumbnail
│       └── ocr/
│           └── <pageId>.json           # Serialized OcrPageResult (words + boxes)
├── signatures/
│   └── <sigId>.png                     # Transparent signature PNG
├── exports/                            # Generated PDF / DOCX output staging
└── temp/                               # Regenerable scratch files (safe to purge)
```

### Atomic Write & Cleanup Rules
- Every write goes to `<target>.tmp.<pid>` and is promoted via `File.rename()` so partial writes never corrupt stored documents.
- Deleting a document removes its SQLite row (cascading `pages`) and recursively removes `vault/docs/<docId>/`.
- `clearTempCache()` safely deletes only `vault/temp/` (plus orphaned temp files) without touching originals, processed pages, OCR data, or signatures.

---

## 5. Isolate & Native Subsystem Contracts

### 5.1 Background Image Pipeline (`features/enhancement/image_pipeline.dart`)
- **`detectDocumentQuad(Uint8List bytes, {width, height, rowStride, format})`:** Accepts `encoded`, `rgba8888`, or CameraX `lumaY8` (`planes[0].bytes` + `bytesPerRow`). Downscales to max 360 px, applies blur + Sobel gradients + adaptive threshold + contour/convex hull + Douglas-Peucker 4-point fit, validating area `>= 12%` and interior angles `35°..145°`.
- **`processPageInIsolate(ProcessPageRequest)`:** Executes inside `Isolate.run(...)`:
  1. Decode & apply `rotationQuarterTurns`.
  2. Apply 8-DOF perspective homography warp (`vector_math`) when `cropQuad != fullFrame`.
  3. Estimate/apply deskew (`autoDeskew` projection variance over `[-10°, +10°]` or `fineSkewDegrees`).
  4. Apply local illumination normalization (`shadowRemoval`).
  5. Apply `FilterPreset` (`original`, `grayscale`, `color`, `magic`, `bw` Sauvola adaptive threshold).
  6. Apply user `brightness` and `contrast`.
  7. Downscale per `ScanQuality.maxDim`, write processed JPEG and 300 px thumbnail atomically.

### 5.2 CameraX Lifecycle & Power Contract (`features/scanner/camera_lifecycle_controller.dart`)
- State machine: `uninitialized -> initializing -> active -> paused/disposed`.
- `CameraController` is created only when `/scanner` is active and `Permission.camera` is granted.
- `WidgetsBindingObserver.didChangeAppLifecycleState` (`inactive`, `paused`, `hidden`, `detached`) and route exit immediately call `disposeCamera()` to release hardware resources.
- **90-second inactivity watchdog:** Releases camera hardware and displays a lightweight `"Tap to resume camera"` overlay.
- Live edge-detection stream reads only `planes[0]` Y-luma bytes, throttled to `<= 4 fps` (`>= 250 ms` interval) with drop-if-busy backpressure (`_isDetecting` guard). Flash defaults to `FlashMode.off`; zero wake locks are used.

### 5.3 Offline OCR Channel Contract (`TesseractOcrChannel` & `OcrService`)
- **Dart Seam:** `OcrService` (`ensureInitialized()`, `recognizeImage(imagePath, language)`, `dispose()`) injected via Riverpod (`ocrServiceProvider`), enabling `FakeOcrService` in host tests.
- **MethodChannel (`com.scanit.app/ocr`):**
  - `initEngine(tessdataDir, language)`: Lazily copies `assets/tessdata/eng.traineddata` and `urd.traineddata` to `context.filesDir/tessdata/` on first OCR call (version-stamped).
  - `recognize(imagePath, language)`: Executes on a single-threaded Kotlin `Dispatchers.IO` executor, downscales bitmaps `> 3000 px` to cap memory, extracts UTF-8 text and `ResultIterator` word-level normalized bounding boxes `[0..1]` + confidence, recycles the `Bitmap`, and returns structured map data.
  - `release()`: Recycles `TessBaseAPI` when released/under memory pressure.

### 5.4 Export, Editor & Reader Contracts
- **`PdfExportService` (`Isolate.run`):** Creates searchable PDFs using `pdf` (`pw.Document`) or embeds invisible `Tr 3` OCR layers into existing PDFs using `pdf_document` (`PdfEmbeddedFont.parse` with `NotoNaskhArabic-Regular.ttf` and logical `U+0600..U+06FF` Unicode codepoints). Visible Urdu annotations/watermarks apply `bidi` + `arabic_reshaper` wrapped in `/ActualText`.
- **`DocxExportService` (`Isolate.run`):** Pure-Dart OOXML `.docx` generator (`xml` + `archive`) embedding JPEG scans and editable OCR paragraphs with `<w:bidi/>` and `<w:rtl/>` XML tags for Urdu.
- **`PdfManipulationService` (`Isolate.run`):** Merge, split by 1-based page ranges, reorder/rotate/delete pages, and flatten annotations, signatures, and watermarks via `pdf_document`.
- **`PdfPageRenderer` & `PdfSearchService`:** Abstract `PdfPageRenderer` (`PdfxPageRenderer` on Android via `PdfRenderer`; `FakePdfPageRenderer` in host tests) paired with `PdfPageText.extract` coordinate mapping (`/CropBox`, Y-flip, `/Rotate`) and BiDi/NFKC normalization for English/Urdu search.

---

## 6. Phase 3 Development Task Breakdown (M3 – M6)

| Milestone | Branch | Owned Scope | Key Deliverables |
|---|---|---|---|
| **M3** | `feature/scanner-enhancement` | `app/lib/features/scanner/**`, `app/lib/features/enhancement/**`, `app/test/features/scanner/**`, `app/test/features/enhancement/**` | CameraX lifecycle controller + 90s watchdog, batch capture strip, gallery/SAF import, Isolate quad edge detector, perspective homography warp, deskew, shadow removal, 5 filter presets (`original`, `bw`, `grayscale`, `color`, `magic`), loupe crop & enhance UI, unit/widget tests. |
| **M4** | `feature/ocr-engine` | `app/android/.../TesseractOcrChannel.kt`, `app/lib/features/ocr/**`, `app/test/features/ocr/**` (+ `MainActivity.kt` channel hook on merge) | `TesseractOcrChannel.kt` (`tesseract4android:4.9.0` + lazy `tessdata_fast` copy + `ResultIterator` word boxes), `OcrService` Riverpod provider, EN/UR/EN+UR OCR editor & bounding-box overlay, unit/widget/channel tests. |
| **M5** | `feature/export-editor` | `app/lib/features/export/**`, `app/lib/features/editor/**`, `app/test/features/export/**`, `app/test/features/editor/**` | Searchable PDF exporter (invisible `Tr 3` EN+UR OCR layer), pure-Dart OOXML `.docx` exporter (`<w:bidi/>`), PDF merge/split/reorder/rotate/delete, highlight/ink/text/shape annotations, saved signature pad, tiled/angled watermarks, unit/widget tests. |
| **M6** | `feature/library-reader-settings` | `app/lib/features/library/**`, `app/lib/features/reader/**`, `app/lib/features/settings/**`, `app/test/features/library/**`, `app/test/features/reader/**`, `app/test/features/settings/**` | Library (folders, rename, full-text OCR search, sort, share, delete), Reader (`PdfPageRenderer` + scan viewer, BiDi search highlight, pinch/button zoom, scrubber), Settings (theme, EN/UR language, quality/OCR defaults, storage analyzer & cache cleanup), responsive tablet polish, tests. |
