# Architectural & Technology Decisions (`DECISIONS.md`)

This document records the core technology, platform, dependency, build-size, and privacy decisions for **ScanIt**, along with evaluated alternatives and rationale.

---

## 1. Application Framework & Target Platforms

### Decision
- **Framework:** Flutter `3.47.9` (stable) with Dart `3.13.7`.
- **Primary Target:** Android (`minSdk = 24` / Android 7.0, `targetSdk = 35`, `compileSdk = 37`).
- **Secondary Readiness:** Portable pure-Dart business logic, storage abstractions, and adaptive UI (`<600dp` phone, `600–839dp` tablet, `>=840dp` large tablet) prepared for future iOS and desktop targets.

### Rationale & Rejected Alternatives
- **Why Flutter + Dart:** Delivers 60 fps Impeller/Skia rendering, first-class `Isolate` concurrency for background image processing and PDF/DOCX generation without blocking the UI thread, and fast host-native unit/widget testing without requiring a physical Android device for core logic verification.
- **Why `minSdk 24` / `targetSdk 35` / `compileSdk 37`:** Android 7.0+ covers >98% of active devices while guaranteeing modern CameraX support, Android's native `android.graphics.pdf.PdfRenderer`, and scoped storage compatibility.
- **Rejected — Native-only Kotlin:** Doubles implementation effort for future cross-platform targets while providing no advantage for UI velocity.
- **Rejected — React Native:** Introduces JavaScript bridge serialization overhead when passing high-resolution image buffers and lacks Dart's zero-copy / isolated worker ergonomics.

---

## 2. State Management & Navigation

### Decision
- **`flutter_riverpod` (`^3.5.0`, MIT)** for dependency injection and reactive state.
- **`go_router` (`^18.1.5`, BSD-3-Clause)** for declarative routing across phone and tablet layouts.

### Rationale
- Compile-safe provider wiring enables clean test seams (`FakeOcrService`, `FakePdfPageRenderer`, in-memory `sqflite_common_ffi` databases) and deterministic disposal of hardware/file handles (`CameraController`, `PdfDocument`).

---

## 3. Image Processing & Edge Detection Pipeline

### Decision
- **Pure-Dart Computer Vision Pipeline** powered by `image` (`^4.13.1`, MIT) and `vector_math` (`^2.4.4`, BSD-3-Clause), executed inside background Dart `Isolate` workers (`Isolate.run` for batch processing; a throttled, drop-if-busy luma worker for live camera edge detection).

### Rationale & Rejected Alternatives
- **Zero Native `.so` Bloat & Zero NDK Dependency:** Bundling OpenCV (`libopencv_java4.so`) adds 15–30 MB per ABI and requires Android NDK/CMake toolchains. Pure-Dart CV keeps binary overhead at 0 KB, compiles cleanly without NDK, and ensures 100% of perspective warp, deskew, shadow removal, and filter presets (`original`, `bw`, `grayscale`, `color`, `magic`) are unit-testable on host CI.
- **Rejected — `cunning_document_scanner` / Google ML Kit Document Scanner:** Relies on proprietary Google Play Services / ML Kit binaries, violating our strict permissive-licensing and offline self-containment requirements.

---

## 4. Offline English & Urdu OCR

### Decision
- **Thin Kotlin `MethodChannel` (`com.scanit.app/ocr` via `TesseractOcrChannel`)** wrapping **`cz.adaptech.tesseract4android:tesseract4android:4.9.0` (Apache-2.0)** with bundled `tessdata_fast` models (`eng.traineddata` + `urd.traineddata`, Apache-2.0).

### Rationale & Rejected Alternatives
- **Accuracy for Urdu & English:** Urdu Nastaliq/Naskh script requires mature LSTM recognition; `tessdata_fast` provides compact, accurate offline recognition for both `eng` (~4.11 MB) and `urd` (~1.34 MB).
- **Prebuilt Native Binaries via JitPack:** `tesseract4android:4.9.0` (standard non-OpenMP build) distributes prebuilt `.so` libraries via JitPack, eliminating the need for an NDK/CMake build step.
- **Background Thread & Lazy Initialization:** `TessBaseAPI` runs on a single-threaded `Dispatchers.IO` dispatcher, and traineddata extraction from APK assets to `filesDir/tessdata/` is deferred until the first OCR request so cold start stays well below 2 seconds.
- **Rejected — `google_mlkit_text_recognition`:** Proprietary Google Play Services dependency and lacks Urdu support.
- **Rejected — `flutter_tesseract_ocr`:** Outdated Android embedding and AGP 8/9 namespace incompatibilities.

---

## 5. PDF Creation, Editing, Rendering & Word (`.docx`) Export

### Decision
- **PDF Creation & Manipulation:** `pdf` (`^3.13.1`), `pdf_document` (`^16.4.0`), `pdf_cos` (`^16.4.0`), and `pdf_graphics` (`^16.4.0`) (all Apache-2.0), paired with `bidi` (`^2.0.13`, MIT) and `arabic_reshaper` (`^0.0.1`, MIT) for Urdu shaping.
- **PDF Viewing:** `pdfx` (`^2.11.1`, MIT), which delegates rendering to Android's system `android.graphics.pdf.PdfRenderer`.
- **Word (`.docx`) Export:** Pure-Dart OOXML builder using `archive` (`^4.7.1`, MIT) and `xml` (`>=7.0.0 <7.2.0`, MIT).

### Rationale & Rejected Alternatives
- **Rejected — Syncfusion Flutter PDF / Viewer:** Uses a proprietary/commercial license incompatible with ScanIt's open permissive licensing rule.
- **Rejected — `pdfrx` (`>=3.x`):** Pulls `pdfium_dart` and `native_toolchain_c`, requiring Android NDK/CMake and adding ~4.7 MB of `libpdfium.so` per ABI. `pdfx` uses Android's built-in `PdfRenderer` at 0 KB native binary cost.
- **Urdu Searchable PDF Correctness:** Invisible OCR text (`Tr 3`) embeds `NotoNaskhArabic-Regular.ttf` via `PdfEmbeddedFont.parse` (Type0 Identity-H `/ToUnicode` CMap) using logical Unicode codepoints (`U+0600..U+06FF`) so copy-paste and search work accurately, while visible Urdu annotations/watermarks apply BiDi + glyph shaping wrapped in `/ActualText`.
- **`.docx` RTL Support:** Generates standard OOXML archives with embedded scan JPEG media and `<w:bidi/>` / `<w:rtl/>` paragraph/run properties for Urdu text.

---

## 6. Local Persistence & Pre-`jni` Dependency Pins

### Decision
- **SQLite Metadata:** `sqflite` (`^2.4.6`, BSD-2-Clause) backed by Android's system SQLite (`0 KB` `.so`), tested on host via `sqflite_common_ffi` (`^2.4.7`, BSD-2-Clause).
- **File & Preference Storage:** `path_provider` (`^2.1.6`) and `shared_preferences` (`^2.5.6`), with explicit pins:
  - `path_provider_android: ">=2.2.5 <2.3.0"`
  - `shared_preferences_android: ">=2.3.4 <2.5.0"`
  - `xml: ">=7.0.0 <7.2.0"`

### Rationale & Rejected Alternatives
- **Why Pre-`jni` Pins:** Newer `path_provider_android` (`>=2.3.0`) and `shared_preferences_android` (`>=2.5.0`) pull `jni` / `jni_flutter` and `native_toolchain_c`, which fail builds in NDK-free environments and add unnecessary native build complexity. Pinning pre-`jni` versions keeps builds deterministic and lightweight.
- **Why `xml <7.2.0`:** `xml 7.2.0` requires Dart `>=3.14.0`, whereas our toolchain baseline is Dart `3.13.7`.
- **Rejected — `sqlite3_flutter_libs`:** End-of-life and bundles redundant SQLite `.so` binaries already provided by Android.

---

## 7. APK Size Budget (`< 40 MB`) & Offline Privacy Architecture

### Size Strategy
- **R8 Shrinking & Resource Stripping:** `isMinifyEnabled = true` and `isShrinkResources = true` in release Gradle builds, paired with ProGuard keep rules for Tesseract/Leptonica JNI classes.
- **ABI Filtering:** Release builds restrict native libraries to `arm64-v8a` and `armeabi-v7a`, excluding desktop/emulator `x86` and `x86_64` ABIs. Split APKs (`--split-per-abi`) keep per-device downloads well under 30 MB (~22–25 MB estimated).
- **Lean Bundled Assets:** Static `Inter` (`Regular`, `SemiBold`, `Bold`) + `NotoNaskhArabic-Regular` (< 1 MB total) and compact `tessdata_fast` (`eng` + `urd`, ~5.45 MB raw / ~4.2 MB compressed).

### Offline Privacy Architecture
- **Zero Network Calls:** No HTTP client packages, analytics, crash reporters, or account flows exist anywhere in `app/`.
- **Release Manifest Stripping:** `app/android/app/src/release/AndroidManifest.xml` uses `tools:node="remove"` to strip `INTERNET`, `ACCESS_NETWORK_STATE`, `RECORD_AUDIO`, `WAKE_LOCK`, and `WRITE_EXTERNAL_STORAGE` (including transitive plugin injections such as `camera_android_camerax`'s `RECORD_AUDIO`).
- **Backup Disabled:** `android:allowBackup="false"` prevents Android Auto Backup from uploading private scanned documents to cloud storage.
- **Minimal Runtime Permissions:** Only `CAMERA` (requested when opening the scanner) and `READ_EXTERNAL_STORAGE` (`maxSdkVersion="32"` for legacy gallery access).
