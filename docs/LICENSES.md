# Open-Source License Inventory (`LICENSES.md`)

ScanIt uses exclusively permissively licensed libraries, native components, OCR traineddata models, and fonts. No proprietary, commercial, GPL, AGPL, or Google Play Services / ML Kit dependencies are used.

---

## 1. Dart & Flutter Runtime Dependencies (`app/pubspec.yaml`)

| Package | Version Constraint | License (SPDX) | Purpose |
|---|---|---|---|
| `flutter` | `sdk: flutter` | BSD-3-Clause | Cross-platform UI framework & engine |
| `flutter_localizations` | `sdk: flutter` | BSD-3-Clause | Material/Cupertino localization delegates (`en`, `ur`) |
| `flutter_riverpod` | `^3.5.0` | MIT | Reactive state management & dependency injection |
| `go_router` | `^18.1.5` | BSD-3-Clause | Declarative adaptive routing |
| `camera` | `^0.12.2` | BSD-3-Clause | CameraX preview & still image capture |
| `image_picker` | `^1.2.4` | Apache-2.0 | Gallery image selection via Android Photo Picker |
| `file_picker` | `^13.5.0` | MIT | Local PDF & image file import via SAF |
| `permission_handler` | `^13.0.2` | MIT | Runtime `CAMERA` permission prompts |
| `image` | `^4.13.1` | MIT | Pure-Dart image decoding, CV filters, homography warp, crop, rotate |
| `vector_math` | `^2.4.4` | BSD-3-Clause | Matrix & homography linear algebra |
| `pdf` | `^3.13.1` | Apache-2.0 | PDF document creation from scans & embedded TTFs |
| `pdf_document` | `^16.4.0` | Apache-2.0 | PDF merge, split, page manipulation, annotations, OCR layer injection |
| `pdf_cos` | `^16.4.0` | Apache-2.0 | Low-level PDF COS object reading/writing |
| `pdf_graphics` | `^16.4.0` | Apache-2.0 | PDF content-stream parser & text coordinate extraction |
| `pdfx` | `^2.11.1` | MIT | Hardware-accelerated PDF rendering via OS `PdfRenderer` |
| `bidi` | `^2.0.13` | MIT | Unicode BiDi algorithm for RTL/mixed-script text |
| `arabic_reshaper` | `^0.0.1` | MIT | Arabic/Urdu contextual glyph shaping for visible PDF text |
| `archive` | `^4.7.1` | MIT | ZIP archive builder for `.docx` export |
| `xml` | `>=7.0.0 <7.2.0` | MIT | OOXML document generation for `.docx` export |
| `sqflite` | `^2.4.6` | BSD-2-Clause | Local SQLite document, folder, page, and signature storage |
| `path_provider` | `^2.1.6` | BSD-3-Clause | App-private storage & cache directory resolution |
| `path_provider_android` | `>=2.2.5 <2.3.0` | BSD-3-Clause | Pre-`jni` Android path provider implementation |
| `path` | `^1.9.1` | BSD-3-Clause | Cross-platform path manipulation |
| `shared_preferences` | `^2.5.6` | BSD-3-Clause | Lightweight local settings persistence |
| `shared_preferences_android` | `>=2.3.4 <2.5.0` | BSD-3-Clause | Pre-`jni` Android shared preferences implementation |
| `share_plus` | `^13.3.1` | BSD-3-Clause | Local OS share sheet for exported files |
| `uuid` | `^4.6.0` | MIT | UUID v4 identifiers for documents, pages, folders, annotations |
| `intl` | `^0.20.3` | BSD-3-Clause | Date, number, and message localization formatting |
| `flutter_svg` | `^2.5.1` | MIT | Vector brand marks & empty-state illustrations |

---

## 2. Dart & Flutter Development Dependencies

| Package | Version Constraint | License (SPDX) | Purpose |
|---|---|---|---|
| `flutter_test` | `sdk: flutter` | BSD-3-Clause | Unit & widget testing framework |
| `integration_test` | `sdk: flutter` | BSD-3-Clause | End-to-end device/host integration testing |
| `flutter_lints` | `^6.0.0` | BSD-3-Clause | Static analysis lint rules |
| `mocktail` | `^1.0.5` | MIT | Type-safe test mocking without code generation |
| `sqflite_common_ffi` | `^2.4.7` | BSD-2-Clause | Host-native SQLite FFI driver for unit/integration tests |

---

## 3. Native Android Libraries

| Library / Artifact | Version / Source | License (SPDX) | Purpose |
|---|---|---|---|
| `cz.adaptech.tesseract4android:tesseract4android` | `4.9.0` (JitPack) | Apache-2.0 | On-device Tesseract 5 + Leptonica OCR engine (JNI wrapper & prebuilt `.so`s) |
| Tesseract OCR & Leptonica (bundled in `tesseract4android`) | Upstream Tesseract / Leptonica | Apache-2.0 / BSD-2-Clause | Core OCR LSTM engine and image preprocessing primitives |
| AndroidX & CameraX (via `camera_android_camerax`, Android Gradle) | Google Android Jetpack | Apache-2.0 | CameraX lifecycle, Photo Picker, core Android compatibility |
| Kotlin Standard Library | JetBrains / Kotlin | Apache-2.0 | Android `MainActivity` & `TesseractOcrChannel` |

---

## 4. Bundled OCR Models & Font Assets

| Asset | Source | License (SPDX) | Purpose |
|---|---|---|---|
| `eng.traineddata` | `tesseract-ocr/tessdata_fast` | Apache-2.0 | Fast offline English LSTM OCR model |
| `urd.traineddata` | `tesseract-ocr/tessdata_fast` | Apache-2.0 | Fast offline Urdu LSTM OCR model |
| `Inter-Regular.ttf`, `Inter-SemiBold.ttf`, `Inter-Bold.ttf` | `rsms/inter` (v4.1) | SIL OFL-1.1 | Latin UI typography, tabular numerals, and PDF embedding |
| `NotoNaskhArabic-Regular.ttf` | Google Noto Fonts (`notofonts/arabic`) | SIL OFL-1.1 | Urdu/Arabic UI typography, OCR editor, and PDF/DOCX embedding |

---

## 5. License Compatibility Statement

All runtime, development, native, model, and font licenses listed above (`MIT`, `BSD-2-Clause`, `BSD-3-Clause`, `Apache-2.0`, `SIL OFL-1.1`) are permissive and mutually compatible for binary distribution of ScanIt APK/AAB releases without copyleft propagation or proprietary runtime dependencies.
