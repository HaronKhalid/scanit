# ScanIt

<div align="center">

<img src="design/logos/concept-1.png" alt="ScanIt app icon" width="128" height="128" />

**A fast, private, 100% offline document scanner for Android — with English and Urdu OCR.**

[![Latest Release](https://img.shields.io/github/v/release/HaronKhalid/scanit?style=for-the-badge)](https://github.com/HaronKhalid/scanit/releases/latest)
[![License](https://img.shields.io/badge/License-Permissive-334155?style=for-the-badge)](docs/LICENSES.md)
[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/HaronKhalid/scanit)
[![Flutter](https://img.shields.io/badge/Flutter-3.47.9-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev/)

[Download APK](https://github.com/HaronKhalid/scanit/releases/latest) · [Features](#features) · [Screenshots](#screenshots) · [Build from source](#build-from-source) · [Documentation](#documentation)

</div>

ScanIt is an open-source Android document scanner that keeps documents and OCR processing on your device. Capture or import pages, straighten and enhance them, extract English or Urdu text, annotate PDFs, and export searchable PDFs or editable Word documents — with no accounts, ads, analytics, or internet permission.

## Why ScanIt

- **Private by design:** Capture, OCR, image processing, PDF generation, and document storage remain offline.
- **English + Urdu OCR:** Recognize and copy text in English and Urdu, including RTL-aware document workflows.
- **Built for real documents:** Auto edge detection, perspective correction, deskew, filters, watermarks, signatures, and annotations.
- **Local document library:** Organize pages and documents in folders, search cached OCR text, merge or split PDFs, and export locally.
- **Lightweight Android app:** Designed for Android 7.0+ (API 24+) with responsive phone and tablet layouts.

## Download

Get the latest signed APK or App Bundle from the **[GitHub Releases page](https://github.com/HaronKhalid/scanit/releases/latest)**.

> For Android APK installation, enable installation from your browser or file manager only if your device requests it.

## Features

| Area | Capabilities |
|---|---|
| Camera | Live edge detection, 8-point perspective correction, multi-page capture, inactivity camera release |
| Import | Android Photo Picker, local images, and PDFs through Storage Access Framework |
| Enhancement | Original, black & white, grayscale, color, and magic filters; brightness, contrast, deskew, shadow removal, crop, and rotation |
| OCR | Offline Tesseract 5 recognition for English and Urdu; copyable text and normalized word positions |
| Export | Searchable PDF with OCR text layer, Word (`.docx`) export, and public Android Downloads export |
| Editing | Reorder, delete, rotate, merge, split, highlight, ink, text and shape annotations |
| Reader | Hardware-accelerated PDF rendering, pinch zoom, page navigation, English/Urdu search, and match highlights |
| Library | Folders, titles, OCR search, sorting, sharing, and local SQLite indexing |
| Privacy | No accounts, ads, trackers, or network access; local `scanit_vault/` storage and `scanit.db` index |
| Interface | Light, Dark, and System themes; English and Urdu with RTL support |

## Screenshots

The interface is built as a responsive 9-screen Android experience:

| Light mode | Dark mode |
|:---:|:---:|
| <img src="docs/screenshots/screens-light.png" alt="ScanIt light mode interface" width="100%" /> | <img src="docs/screenshots/screens-dark.png" alt="ScanIt dark mode interface" width="100%" /> |

Core screens: Library, Camera Scanner, Crop & Perspective, Enhance & Filters, OCR Editor, Document Editor & Watermark, Signature Pad, Document Reader, and Settings.

- [Brand marks and icons](design/README.md)
- [Interactive screen preview](design/screens/preview.html)
- [Design system and tokens](design/design-system/design-system.md)
- [User flows](design/flows/user-flows.md)
- [Phone and tablet wireframes](design/wireframes/wireframes.md)

## Technology

| Layer | Technology |
|---|---|
| Application | Flutter 3.47.9 and Dart 3.13.7 |
| State and routing | Riverpod and go_router |
| Camera and image processing | CameraX, Android Photo Picker, SAF, Dart `Isolate` workers |
| OCR | Tesseract 5 via tesseract4android with English and Urdu models |
| Documents | `pdf`, `pdfx`, Android `PdfRenderer`, and pure-Dart OOXML `.docx` generation |
| Storage | SQLite, `path_provider`, and SharedPreferences |
| Localization | English and Urdu (RTL) |

## Project structure

```text
scanit/
├── app/                 # Flutter Android application and tests
├── design/              # Logos, icons, wireframes, flows, and design tokens
├── docs/                # Architecture, decisions, licenses, and verification reports
└── tests/               # Sample fixtures and verification scripts
```

## Build from source

### Requirements

- Flutter SDK `3.47.9` with Dart `3.13.7`
- Android SDK Platform 37
- Android Build Tools `36.0.0`
- Temurin JDK 21
- Android device or emulator with API 24+

### Setup

```bash
git clone https://github.com/HaronKhalid/scanit.git
cd scanit/app
flutter pub get
flutter pub deps --no-dev
```

### Analyze and test

```bash
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze --fatal-infos
flutter test --coverage
```

### Build release artifacts

```bash
flutter build apk --release --split-per-abi
flutter build appbundle --release
```

See the [CI workflow](.github/workflows/ci.yml) and [release workflow](.github/workflows/release.yml) for formatting, testing, APK/AAB size checks, privacy manifest checks, signing, and GitHub release automation.

## Documentation

- [Architecture](docs/ARCHITECTURE.md) — modules, persistence, isolates, camera lifecycle, and vault layout
- [Technology decisions](docs/DECISIONS.md) — stack, licensing, APK size, and privacy rationale
- [License inventory](docs/LICENSES.md) — dependencies, OCR models, native libraries, and fonts
- [Test report](docs/TEST_REPORT.md) — automated tests and verification summary

## Privacy

ScanIt is designed to work without network access. Document capture and processing stay on the device, and the app does not require an account. Android release manifests and the source repository are the authoritative references for permissions and implementation behavior.

## License

ScanIt and its bundled dependencies use permissive open-source licenses, including MIT, BSD-2-Clause, BSD-3-Clause, Apache-2.0, and SIL OFL-1.1. See [docs/LICENSES.md](docs/LICENSES.md) for the complete inventory.

<div align="center">

**Built for private, on-device document scanning.**

</div>
