# ScanIt Verification & Test Report (`TEST_REPORT.md`)

**Verification Date:** 2026-12-08  
**Application Version:** `1.0.2+3`  
**Toolchain:** Flutter `3.47.9` (stable) · Dart `3.13.7` · Windows 11 host (`flutter-tester` + `sqflite_common_ffi`)

---

## 1. Executive Summary

| Verification Gate | Command / Scope | Result | Key Metrics |
|---|---|---|---|
| **Runtime Dependency Tree** | `flutter pub deps --no-dev` | **PASS** | `0` occurrences of `jni`, `jni_flutter`, or `native_toolchain_c` |
| **Code Formatting** | `dart format --output=none --set-exit-if-changed lib test integration_test` | **PASS** | `76` files checked, `0` changed (`2.21 s`) |
| **Static Analysis** | `flutter analyze --no-pub --fatal-infos` | **PASS** | `0` errors, `0` warnings, `0` infos (`15.2 s`) |
| **Unit & Widget Suite** | `flutter test --no-pub -j 1 -r compact` | **PASS** | `122` passed, `0` failed, `0` skipped (`6m03s`) |
| **Code Coverage** | `app/coverage/lcov.info` | **RECORDED** | `7,910 / 10,408` lines (`76.00%`) across `49` source files (baseline) |
| **Integration & Benchmarks** | `flutter test --no-pub -d flutter-tester integration_test/app_e2e_test.dart -r expanded` | **PASS** | `6` passed, `0` failed, `0` skipped (`51 s`) |
| **Offline Privacy Audit** | `tests/scripts/check_privacy_audit.ps1` | **PASS** | Clean static scan across `67` files; `allowBackup="false"` verified |
| **Android Release APK Build** | Local host SDK check (`C:\Android\sdk\ndk\28.2.13676358`) | **BLOCKED (Host)** | Missing NDK `28.2.13676358` / `dl.google.com` network stall; CI configured in `.github/workflows/ci.yml` |
| **Android Device Benchmarks** | Attached `adb` device/emulator runtime checks | **NOT RUN** | No attached Android device/emulator in local environment |

---

## 2. Dependency, Formatting & Static Analysis

### 2.1 Runtime Dependency Verification
Executed `flutter pub deps --no-dev` in `app/` (Dart `3.13.7`, Flutter `3.47.9`):
- Exit code: `0`
- Pre-`jni` Android pins active: `path_provider_android 2.2.23`, `shared_preferences_android 2.4.28`
- Confirmed `0` occurrences of `jni`, `jni_flutter`, or `native_toolchain_c` in the runtime dependency graph.

### 2.2 Formatting & Lints
- `dart format --output=none --set-exit-if-changed lib test integration_test`: **PASS** — `Formatted 76 files (0 changed) in 2.21 seconds.`
- `flutter analyze --no-pub --fatal-infos`: **PASS** — `No issues found! (ran in 15.2s)`

---

## 3. Unit & Widget Test Suite (`122 / 122` Passed)

Executed `flutter test --no-pub -j 1 -r compact` in `app/`:
- **Passed:** `122`
- **Failed:** `0`
- **Skipped:** `0`
- **Total Duration:** `6m03s`

### 3.1 Suite Coverage Breakdown by Test File

| Test File | Scope Verified |
|---|---|
| `test/core/models_test.dart` | Domain models, enums (`ScanQuality`, `FilterPreset`, `OcrLanguage`), `QuadPoints`, `EnhancementParams`, polymorphic `PageAnnotation`, `OcrPageResult`, `WatermarkConfig`, `AppSettings` JSON codecs |
| `test/core/lru_memory_cache_test.dart` | Bounded `LruMemoryCache` byte/entry eviction, oversized item rejection, `PerfTracer` sync/async timing |
| `test/core/storage_test.dart` | `VaultStorage` atomic writes, path-traversal prevention, temp-cache cleanup, `DatabaseHelper` & `LibraryRepository` CRUD/transactions, `SettingsRepository` persistence |
| `test/core/theme_and_l10n_test.dart` | `ScanItTokens` light/dark theme parity, English LTR & Urdu RTL localization, `AdaptiveScaffold` phone/tablet switching |
| `test/features/scanner/camera_lifecycle_controller_test.dart` | Lazy camera initialization, permission denial handling, `FlashMode.off`, immediate disposal on lifecycle pause/background, 90 s inactivity watchdog, `<= 4 fps` `lumaY8` backpressure, sensor-to-display quarter-turn quad mapping |
| `test/features/scanner/edge_detector_test.dart` | False-positive rejection (flat, gradient, textured desk, clutter), consecutive-frame hysteresis, light/lined/skewed page corner accuracy |
| `test/features/scanner/document_importer_test.dart` | Batch scan persistence, gallery import, SAF file import, `importedPdf` lazy page-0 thumbnail invariant, page append |
| `test/features/scanner/scanner_screen_test.dart` | Scanner screen controls, multi-page capture flow, 90 s idle pause overlay |
| `test/features/enhancement/image_pipeline_test.dart` | Isolate `detectDocumentQuad` (`encoded`, `lumaY8` with stride, `rgba8888`, blank rejection), `processPageInIsolate` perspective warp, deskew, shadow removal, all 5 filter presets |
| `test/features/enhancement/crop_and_enhance_screens_test.dart` | Interactive quad handles & loupe drag on `CropPerspectiveScreen`, filter presets/sliders/non-destructive save on `EnhanceFilterScreen` |
| `test/features/ocr/ocr_service_test.dart` | `MethodChannelOcrService` init caching, English LTR & Urdu RTL word box clamping, error mapping, disposal, Arabic/Urdu script helpers |
| `test/features/ocr/ocr_coordinator_test.dart` | Page & multi-page document OCR execution, JSON & SQLite index updates |
| `test/features/ocr/ocr_screen_test.dart` | EN/UR OCR editing (`NotoNaskhArabic`), phone word-box overlay selection, tablet split-pane layout |
| `test/features/export/pdf_export_service_test.dart` | Searchable PDF generation with logical EN/UR text, `Tr 3` invisible OCR layer injection onto rotated PDFs, Arabic-Indic digit preservation, Lam-Alef shaping |
| `test/features/export/docx_export_service_test.dart` | Pure-Dart OOXML `.docx` ZIP generation, `<w:bidi/>` / `<w:rtl/>` Urdu tags, imported PDF text fallback |
| `test/features/export/export_sheet_test.dart` | PDF & `.docx` export sheet flows, watermark configuration, vault export & share invocation |
| `test/features/editor/pdf_manipulation_service_test.dart` | `Isolate.run` PDF split, merge, reorder/rotate/delete, flattened annotations, signature PNGs, and Urdu/English watermarks (`PdfEmbeddedFont` + `/ActualText`) |
| `test/features/editor/editor_screens_test.dart` | `SignaturePadScreen` stroke/undo/save/delete, `DocumentEditorScreen` undo/redo, annotations, watermarks, `importedPdf` editing |
| `test/features/reader/pdf_search_service_test.dart` | BiDi control stripping, Arabic Presentation Forms NFKC normalization, `/CropBox` + `/Rotate` (`0°/90°/180°/270°`) coordinate mapping, scan & PDF search |
| `test/features/reader/document_reader_screen_test.dart` | `PdfPageRenderer` rendering, BiDi search highlights, zoom stepper, page scrubber, Urdu scan word highlights, post-editor cache invalidation |
| `test/features/library/library_controller_test.dart` | Folder CRUD, rename, move, sorting, multi-select delete, BiDi/Presentation-Form search normalization |
| `test/features/library/library_screen_test.dart` | Empty state, phone card/badge/search/folder views, tablet Quick Inspector side pane |
| `test/features/settings/settings_screen_test.dart` | Theme & Urdu RTL switching, quality/OCR defaults, storage breakdown, safe temp-cache purge |
| `test/challenger/challenger_regression_test.dart` | Edge-case regressions: `1x1`/`16x16` CV inputs, blank/faint page brightness preservation, `rowStride=0`, Lam-Alef shaping, `/Rotate` OCR injection, XML escaping, concurrent atomic vault writes & traversal guards |

### 3.2 Line Coverage Summary (`app/coverage/lcov.info`)

Overall host line coverage: **`7,910 / 10,408` lines (`76.00%`)** across `49` instrumented files in `app/lib/`.

| Module | Files | Lines Hit / Found | Line Coverage |
|---|---:|---:|---:|
| `core/widgets` | 2 | `62 / 62` | `100.00%` |
| `core/utils` | 2 | `54 / 56` | `96.43%` |
| `features/settings` | 2 | `234 / 244` | `95.90%` |
| `core/storage` | 4 | `406 / 429` | `94.64%` |
| `features/enhancement` | 3 | `1,431 / 1,545` | `92.62%` |
| `features/ocr` | 3 | `544 / 632` | `86.08%` |
| `features/export` | 3 | `995 / 1,211` | `82.16%` |
| `core/theme` | 2 | `204 / 250` | `81.60%` |
| `core/models` | 9 | `535 / 674` | `79.38%` |
| `features/reader` | 3 | `518 / 693` | `74.75%` |
| `app/root` | 4 | `123 / 172` | `71.51%` |
| `features/scanner` | 5 | `640 / 935` | `68.45%` |
| `features/editor` | 4 | `1,586 / 2,413` | `65.73%` |
| `features/library` | 2 | `533 / 848` | `62.85%` |
| `core/routing` | 1 | `45 / 244` | `18.44%` |
| **Total** | **49** | **`7,910 / 10,408`** | **`76.00%`** |

---

## 4. End-to-End Integration & Benchmark Results

Executed `flutter test --no-pub -d flutter-tester integration_test/app_e2e_test.dart -r expanded` in `app/`:
- **Passed:** `6`
- **Failed:** `0`
- **Skipped:** `0`
- **Duration:** `51 s`

### 4.1 Functional E2E Scenarios Verified
1. Non-blocking cold-start first frame within `< 2000 ms` budget.
2. Responsive phone (`390x844` `NavigationBar`) vs. tablet (`1024x768` `NavigationRail`) adaptation, Light/Dark theme switching, and English LTR / Urdu RTL localization switching.
3. Offline `LibraryRepository` + `VaultStorage` lifecycle using deterministic English (`sample_english_doc.png`) and Urdu (`sample_urdu_doc.png`) fixtures, atomic writes, EN/UR OCR search, page reorder, safe temp-cache purge, and cascade disk/DB deletion.
4. Steady-state 60 fps frame-build timing across route transitions.
5. Background `Isolate` computer-vision benchmarks on deterministic fixtures (`tests/fixtures/`).
6. `LruMemoryCache` byte and entry bound enforcement across loaded fixture buffers.

### 4.2 Host Benchmark Metrics (`BENCHMARK_*`)

| Benchmark Identifier | Workload / Fixture | Measured Value | Target / Reference | Status |
|---|---|---|---|---|
| `BENCHMARK_COLD_START_FIRST_FRAME_MS` | First frame pump (`ScanItApp`) | **`854 ms`** | `< 2000 ms` | **PASS** |
| `BENCHMARK_FRAME_BUILD_AVG_MS` | 20-frame navigation average (`flutter-tester`) | **`5.708 ms`** | `< 16.67 ms` (60 fps) | **PASS** |
| `BENCHMARK_DETECT_QUAD_SKEWED_MS` | `detectDocumentQuad` (`sample_skewed_quad.png`, 800x1000) | **`265 ms`** | Host debug JIT baseline | **RECORDED** |
| `BENCHMARK_PROCESS_ENGLISH_MAGIC_MS` | `processPageInIsolate` (`sample_english_doc.png`, 1240x1754, `magic`) | **`1931 ms`** | Background `Isolate` (non-blocking UI) | **RECORDED** |
| `BENCHMARK_PROCESS_URDU_BW_MS` | `processPageInIsolate` (`sample_urdu_doc.png`, 1240x1754, `bw`) | **`971 ms`** | Background `Isolate` (non-blocking UI) | **RECORDED** |
| `BENCHMARK_PROCESS_SKEWED_WARP_COLOR_MS` | `processPageInIsolate` (`sample_skewed_quad.png`, warp + `color`) | **`1175 ms`** | Background `Isolate` (non-blocking UI) | **RECORDED** |

---

## 5. Offline Privacy & Permission Audit

Executed `powershell -ExecutionPolicy Bypass -File tests/scripts/check_privacy_audit.ps1` from repo root:
- **Dependency Check (`[1/3]`):** `PASS` — Zero `jni`, `jni_flutter`, or `native_toolchain_c` packages in `flutter pub deps --no-dev`.
- **Static Code & Manifest Scan (`[2/3]`):** `PASS` — Clean static scan across `67` `.dart`, `.kt`, `.java`, `.xml`, `.gradle`, and `.kts` files in `app/lib/` and `app/android/`:
  - Zero references to `HttpClient`, `package:http`, `package:dio`, `Socket`/`WebSocket`, AdMob, Firebase, analytics, wake locks (`wakelock`, `PowerManager.WakeLock`, `FLAG_KEEP_SCREEN_ON`), or Google Play Services / ML Kit.
  - `app/android/app/src/main/AndroidManifest.xml` declares only `CAMERA` and legacy `READ_EXTERNAL_STORAGE` (`maxSdkVersion="32"`), with `android:allowBackup="false"`.
- **Release Manifest Strip Configuration:** `app/android/app/src/release/AndroidManifest.xml` explicitly removes `INTERNET`, `ACCESS_NETWORK_STATE`, `RECORD_AUDIO`, `WAKE_LOCK`, and `WRITE_EXTERNAL_STORAGE` via `tools:node="remove"`.
- **Post-Build APK Manifest Scan (`[3/3]`):** `SKIP` — Release APKs were not built on this host (see Section 6); post-build merged manifest and `apkanalyzer` verification runs automatically in CI.

---

## 6. Android Release APK Status & CI Verification

### 6.1 Host Release Build Status
- **Status:** **Host Android release APK blocked by missing NDK `28.2.13676358` / `dl.google.com` network stall.**
- Verified on disk that `C:\Android\sdk\ndk\28.2.13676358` is not installed (`C:\Android\sdk\ndk` is empty), and Flutter `3.47.9` Gradle configuration triggers `forceNdkDownload` when building Android release binaries without that NDK directory present.
- Verified all Android release build and hardening configuration files are present and valid:
  - `app/android/app/build.gradle.kts` (`compileSdk = 37`, `minSdk = 24`, `targetSdk = 35`, `isMinifyEnabled = true`, `isShrinkResources = true`, ProGuard config, `arm64-v8a` / `armeabi-v7a` ABI filtering, `cz.adaptech.tesseract4android:tesseract4android:4.9.0`)
  - `app/android/app/proguard-rules.pro` (keep rules for `com.googlecode.tesseract.android.**`, `cz.adaptech.tesseract.android.**`, and `com.googlecode.leptonica.android.**`)
  - `app/android/app/src/release/AndroidManifest.xml` (strips network, audio, wakelock, and external storage write permissions)

### 6.2 CI Release & Verification Pipeline
- **CI Workflow Configured:** `.github/workflows/ci.yml` (and `.github/workflows/release.yml` for tagged signed releases) provisions `ndk;28.2.13676358` along with Android SDK `37` (`platforms;android-37.0`) and JDK `21`, executes `flutter build apk --release --split-per-abi` and `flutter build appbundle --release`, enforces the `< 40 MB` (`41,943,040` bytes) limit on split APKs (`34.60 MB` `arm64-v8a`, `31.57 MB` `armeabi-v7a` verified in `ScanIt CI`) and verifies the multi-ABI AAB (`80.59 MB`, `< 150 MB` Google Play limit), and checks the merged release manifest and split APK manifests with `apkanalyzer`.

---

## 7. Android Device / Emulator Runtime Verification

Per `tests/perf/benchmark_spec.md`, host verification is reported separately from physical device / emulator measurements:

| Metric | Target | Status |
|---|---|---|
| Cold Start (`adb shell am start -W`) | `< 2.0 s` (`TotalTime < 2000 ms`) | `NOT RUN — no attached Android device/emulator in local environment` |
| Idle RAM (`adb shell dumpsys meminfo`) | `< 150 MB` (`TOTAL PSS < 153600 KB`) | `NOT RUN — no attached Android device/emulator in local environment` |
| Camera Hardware Release (`dumpsys media.camera`) | Immediate release on background / 90 s idle | `NOT RUN — no attached Android device/emulator in local environment` |
| Frame Timing (`dumpsys gfxinfo framestats`) | `95th percentile <= 16.67 ms`, `< 5%` janky | `NOT RUN — no attached Android device/emulator in local environment` |
| On-Device Tesseract OCR (`TesseractOcrChannel`) | Live EN/UR recognition on fixtures | `NOT RUN — no attached Android device/emulator in local environment` |
