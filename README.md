# ScanIt

<div align="center">

<img src="design/logos/scanit-logo.png" alt="ScanIt app icon" width="128" height="128" />

**A fast, private, 100% offline document scanner, PDF toolkit and document reader for Android — with English and Urdu OCR.**

[![Latest Release](https://img.shields.io/github/v/release/HaronKhalid/scanit?style=for-the-badge)](https://github.com/HaronKhalid/scanit/releases/latest)
[![License](https://img.shields.io/badge/License-Permissive-334155?style=for-the-badge)](docs/LICENSES.md)
[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/HaronKhalid/scanit)
[![Flutter](https://img.shields.io/badge/Flutter-3.47.9-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev/)

[Download APK](https://github.com/HaronKhalid/scanit/releases/latest) · [Features](#features) · [Design](#design) · [Build from source](#build-from-source) · [Documentation](#documentation)

</div>

ScanIt is an open-source Android document scanner that keeps documents and OCR processing on your device. Scan pages with automatic edge detection, clean them up with document filters, extract English or Urdu text, sign and edit PDFs, use 15+ PDF tools, and open Word, PowerPoint, Excel and PDF files without any other app — with no accounts, ads, analytics, or internet permission.

## Why ScanIt

- **Private by design:** Capture, OCR, image processing, PDF generation, and document storage remain offline.
- **English + Urdu OCR:** Recognize and copy text in English and Urdu, including RTL-aware document workflows.
- **Built for real documents:** Reliable paper edge detection, perspective correction, deskew, shadow removal, detail-preserving filters, watermarks, signatures, and annotations.
- **Reads your files:** Open PDF, Word, PowerPoint, Excel, OpenDocument, RTF, CSV and text files in the app — or straight from WhatsApp, Gmail and file managers via *Open with ScanIt*.
- **A full PDF toolkit:** Merge, split, compress, password-protect (AES-128), reorder, watermark, sign, and convert between PDF, Word, images and Office formats.
- **Local document library:** Organize pages and documents in folders, search cached OCR text, merge or split PDFs, and export locally.
- **Lightweight Android app:** Designed for Android 7.0+ (API 24+) with responsive phone and tablet layouts.

## Download

Get the latest signed APK or App Bundle from the **[GitHub Releases page](https://github.com/HaronKhalid/scanit/releases/latest)**.

> For Android APK installation, enable installation from your browser or file manager only if your device requests it.

## Features

| Area | Capabilities |
|---|---|
| Camera | Line-based live paper detection (handles light desks, pages filling the frame or partly out of view), multi-page capture, flash, quality presets, camera released when idle |
| Scan modes | Document, ID card (front + back on one A4 page), Book (spread split into pages), QR code (live, offline), Whiteboard, Passport photo (6-up 4×6″ print sheet) |
| Enhancement | Magic, No shadow, Sharp text, Vivid, Color, Grayscale, B&W, Whiteboard and Original filters; shadow removal that protects photos; brightness, contrast and tilt with instant preview and double-tap reset |
| Document reader | PDF, DOCX, PPTX, XLSX, ODT/ODS/ODP, RTF, CSV/TSV and text; legacy DOC/XLS/PPT as text; search, zoom, slideshow mode, convert to PDF |
| PDF tools | Merge, split, compress, protect with password, reorder/rotate, watermark, sign, extract text, PDF ↔ JPG, image → PDF, PDF → Word, Word/Excel/PowerPoint → PDF |
| OCR | Offline Tesseract 5 recognition for English and Urdu; copyable text and normalized word positions |
| Export | Searchable PDF, Word (`.docx`), JPG (zip for multi-page) and plain text; share or save to Downloads |
| Editing | Reorder, delete, rotate, highlight, draw, text, shapes; signatures by drawing, typing or scanning one from paper |
| Library | Home dashboard, folders, starred files, search across titles and OCR text, notifications, onboarding |
| Privacy | No accounts, ads, trackers, or network access; local `scanit_vault/` storage and `scanit.db` index |
| Interface | Cobalt design with Space Grotesk headings, Light/Dark/System themes, English and Urdu with RTL, phone and tablet layouts |

## Design

The v1.1 interface follows the ScanIt design system: a cobalt (`#2350E6`) brand, scan-orange (`#F26B1D`) accents, Inter body text and Space Grotesk headings, with Home, Files, Tools and Me tabs around a central Scan button.

- [v1.1 screen designs](design/v1.1/) — mobile, tablet and style guide
- [Logo](design/logos/scanit-logo.svg)
- [Design system and tokens](design/design-system/design-system.md)
- [User flows](design/flows/user-flows.md)

## Technology

| Layer | Technology |
|---|---|
| Application | Flutter 3.47.9 and Dart 3.13.7 |
| State and routing | Riverpod and go_router |
| Camera and image processing | CameraX, Android Photo Picker, SAF, pure-Dart edge detection and filters in `Isolate` workers |
| OCR | Tesseract 5 via tesseract4android with English and Urdu models |
| Documents | `pdf`, `pdf_cos`/`pdf_document` (incl. AES encryption), `pdfx`, pure-Dart DOCX/PPTX/XLSX/ODF parsing and `.docx` generation |
| QR codes | `zxing2` (pure Dart, offline) |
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
