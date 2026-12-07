<div align="center">
  <img src="design/logos/concept-1.png" alt="ScanIt Logo — Aperture Page" width="120" height="120" />
  <h1>ScanIt</h1>
  <p><strong>Fast, lightweight, 100% offline document scanner with on-device English &amp; Urdu OCR.</strong></p>
  <p>
    <img src="https://img.shields.io/badge/Offline-100%25%20On--Device-0D8A7E?style=flat-square" alt="100% Offline" />
    <img src="https://img.shields.io/badge/Ads%20%26%20Trackers-Zero-0B6B63?style=flat-square" alt="Zero Ads and Trackers" />
    <img src="https://img.shields.io/badge/Flutter-3.47.9-02569B?style=flat-square" alt="Flutter 3.47.9" />
    <img src="https://img.shields.io/badge/OCR-English%20%26%20Urdu-1D4ED8?style=flat-square" alt="English and Urdu OCR" />
    <img src="https://img.shields.io/badge/Release%20Size-%3C%2040%20MB-059669?style=flat-square" alt="Under 40 MB" />
    <img src="https://img.shields.io/badge/Licenses-Permissive%20Only-334155?style=flat-square" alt="Permissive Licenses" />
  </p>
</div>

---

## Overview

**ScanIt** is an open, privacy-first alternative to bloated cloud document scanners. Every capture, perspective warp, enhancement filter, OCR pass, PDF export, and Word (`.docx`) build runs strictly on your device — with **no accounts, no ads, no analytics, and no internet permission**.

### Key Engineering Targets

| Target | Guarantee |
|---|---|
| **Offline Privacy** | Zero `INTERNET`, `ACCESS_NETWORK_STATE`, `RECORD_AUDIO`, `WAKE_LOCK`, or `WRITE_EXTERNAL_STORAGE` permissions in release builds; `android:allowBackup="false"`. |
| **Cold Start** | `< 2.0 s` — SQLite, vault directories, CameraX, and `tessdata` extraction initialize lazily after first frame. |
| **Memory & CPU** | `< 150 MB` idle RAM; all image CV, PDF assembly, and `.docx` generation execute in background Dart `Isolate` workers; OCR runs on Kotlin `Dispatchers.IO`. |
| **Battery Discipline** | CameraX initializes only on scanner entry, disposes immediately on pause/background or route exit, and auto-releases after 90 s of inactivity. |
| **Binary Footprint** | `< 40 MB` release split APKs (`arm64-v8a`, `armeabi-v7a`) and release AAB via R8 shrinking, ABI filtering, OS `PdfRenderer`, and `tessdata_fast`. |
| **UI & Accessibility** | 60 fps adaptive UI (`<600dp` phone & `>=600dp` tablet layouts), `>= 48dp` touch targets, WCAG AA contrast (`>= 4.5:1`), full English & Urdu (RTL) support. |

---

## Features

1. **Camera Scanning** — Live auto edge detection (`lumaY8` stream throttled to `<= 4 fps` with drop-if-busy backpressure), 8-DOF perspective correction, and multi-page batch capture strip.
2. **Gallery & Local File Import** — Import photos via Android Photo Picker or local images and PDFs via Storage Access Framework (SAF) with lazy page-0 thumbnail generation.
3. **Image Enhancement** — 5 filter presets (`Original`, `B&W` Sauvola adaptive threshold, `Grayscale`, `Color`, `Magic`), brightness & contrast sliders, auto-deskew & fine skew adjustment, shadow removal, 90° rotation, and interactive loupe crop.
4. **PDF & Word (`.docx`) Export** — Export searchable PDFs with invisible `Tr 3` OCR text layers and pure-Dart OOXML `.docx` documents containing scan images plus editable paragraphs with `<w:bidi/>` / `<w:rtl/>` Urdu support.
5. **Offline English & Urdu OCR** — On-device Tesseract 5 LSTM (`tesseract4android` `4.9.0` + `tessdata_fast` `eng` & `urd`) returning full text and normalized word bounding boxes for searchable PDFs and copy/edit workflows.
6. **Document Editing** — Reorder, delete, and rotate pages; merge multiple PDFs or split by page ranges; draw highlight, ink, text, and shape annotations; manage saved signatures; and apply tiled or angled watermarks.
7. **Document Reader** — Hardware-accelerated PDF rendering via Android's built-in `PdfRenderer` (`pdfx`), scan page viewer, pinch/button zoom (`1x–5x`), page scrubber, and BiDi/NFKC-normalized English & Urdu search with match highlights.
8. **Library Organization** — Create folders, rename documents, search across titles and cached OCR text, sort by date/name/size, share via OS share sheet, and delete cleanly with atomic disk cleanup.
9. **Settings & Localization** — Light, Dark, and System themes; English (`en`) and Urdu (`ur`, RTL) interface switching; default scan quality & OCR language preferences; and storage breakdown with temp-cache purge.
10. **Zero Accounts, Ads, or Trackers** — Strictly offline local vault (`scanit_vault/`) indexed by on-device SQLite (`scanit.db`).

---

## Visual Design & Previews

ScanIt's complete Phase 1 UI/UX system, brand marks, adaptive launcher icons, and responsive phone/tablet wireframes live in [`design/`](design/README.md).

### Brand Marks (`design/logos/`)

| Concept 1: Aperture Page (**Primary**) | Concept 2: Folded Prism | Concept 3: Corner Brackets |
| :---: | :---: | :---: |
| <img src="design/logos/concept-1.png" alt="Concept 1 — Aperture Page" width="140" /> | <img src="design/logos/concept-2.png" alt="Concept 2 — Folded Prism" width="140" /> | <img src="design/logos/concept-3.png" alt="Concept 3 — Corner Brackets" width="140" /> |
| [`concept-1-aperture-page.svg`](design/logos/concept-1-aperture-page.svg) | [`concept-2-folded-prism.svg`](design/logos/concept-2-folded-prism.svg) | [`concept-3-corner-brackets.svg`](design/logos/concept-3-corner-brackets.svg) |

- **Brand Rationale & Icon Spec:** [`design/logos/concepts.md`](design/logos/concepts.md) · [`design/icons/ic_launcher_1024.png`](design/icons/ic_launcher_1024.png)
- **Design System Tokens (Light & Dark):** [`design/design-system/design-system.md`](design/design-system/design-system.md) · [`design/design-system/tokens.json`](design/design-system/tokens.json)
- **Interactive Screen Preview (Light & Dark):** Open [`design/screens/preview.html`](design/screens/preview.html) locally in any browser, or review [`design/screens/screens.md`](design/screens/screens.md).

### User Flows (`design/flows/user-flows.svg`)

<p align="center">
  <img src="design/flows/user-flows.svg" alt="ScanIt End-to-End User Flows" width="100%" />
</p>

Detailed flow specification: [`design/flows/user-flows.md`](design/flows/user-flows.md)

### Responsive Wireframes (`design/wireframes/wireframes.svg`)

<p align="center">
  <img src="design/wireframes/wireframes.svg" alt="ScanIt Phone and Tablet Wireframes" width="100%" />
</p>

Phone (`<600dp`) and Tablet (`>=600dp`) layout specifications: [`design/wireframes/wireframes.md`](design/wireframes/wireframes.md)

---

## Architecture & Tech Stack

ScanIt separates UI, domain models, transactional local persistence, and background processing isolates cleanly.

| Layer | Choice | License |
|---|---|---|
| **Framework & Language** | Flutter `3.47.9` (stable) · Dart `3.13.7` | BSD-3-Clause |
| **State & Routing** | `flutter_riverpod` (`^3.5.0`) · `go_router` (`^18.1.5`) | MIT / BSD-3-Clause |
| **Image CV Pipeline** | Pure-Dart `image` (`^4.13.1`) + `vector_math` (`^2.4.4`) in `Isolate` workers | MIT / BSD-3-Clause |
| **Offline OCR** | Kotlin `MethodChannel` + `tesseract4android` (`4.9.0`) + `tessdata_fast` (`eng`, `urd`) | Apache-2.0 |
| **PDF Creation & Editing** | `pdf` (`^3.13.1`), `pdf_document` / `pdf_cos` / `pdf_graphics` (`^16.4.0`), `bidi`, `arabic_reshaper` | Apache-2.0 / MIT |
| **PDF Viewer** | `pdfx` (`^2.11.1`) backed by Android `android.graphics.pdf.PdfRenderer` | MIT |
| **Word (`.docx`) Export** | Pure-Dart OOXML builder via `archive` (`^4.7.1`) + `xml` (`>=7.0.0 <7.2.0`) | MIT |
| **Local Persistence** | `sqflite` (`^2.4.6`) + `path_provider` + `shared_preferences` (pre-`jni` Android pins) | BSD-2 / BSD-3-Clause |
| **Typography** | `Inter` (`Regular`, `SemiBold`, `Bold`) + `Noto Naskh Arabic` | SIL OFL-1.1 |

### Repository Layout

```text
scanit/
├── .github/workflows/   # CI (push/PR) & tag-triggered signed release workflows
├── app/                 # Flutter Android application, unit/widget/integration tests
├── design/              # User flows, wireframes, design tokens, screens, logos, icons
├── docs/                # DECISIONS.md, ARCHITECTURE.md, LICENSES.md, TEST_REPORT.md
└── tests/               # Deterministic fixtures, size/privacy/git audit scripts, perf spec
```

### Engineering Documentation

- [`docs/DECISIONS.md`](docs/DECISIONS.md) — Technology stack, licensing, APK size budget, and privacy rationale
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — Module boundaries, isolate contracts, SQLite schema, vault layout, and camera lifecycle
- [`docs/LICENSES.md`](docs/LICENSES.md) — Complete SPDX license inventory for Dart, native Android, OCR models, and fonts
- [`docs/TEST_REPORT.md`](docs/TEST_REPORT.md) — Unit, integration, UI, size, privacy, and R2 performance verification results

---

## Build, Test & Verification

### Prerequisites

- **Flutter SDK:** `3.47.9` (`stable` channel, Dart `3.13.7`)
- **Java:** Temurin JDK `21`
- **Android SDK:** Platform `android-36`, Build-Tools `36.0.0`, `cmdline-tools;latest`, `platform-tools` (`minSdk 24`, `targetSdk 35`, `compileSdk 36`; NDK is not required for pure-Dart + prebuilt `tesseract4android` builds)

### Environment Setup

**Windows (PowerShell 5.1):**

```powershell
$env:ANDROID_HOME = "C:\Android\sdk"
$env:JAVA_HOME = "C:\Android\jdk21\jdk-21.0.13+9"
$env:PATH = "$env:JAVA_HOME\bin;$env:ANDROID_HOME\platform-tools;$env:PATH"
```

**Linux / macOS (Bash):**

```bash
export ANDROID_HOME="$HOME/Android/Sdk"
export JAVA_HOME="/usr/lib/jvm/temurin-21-jdk"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$PATH"
```

### Build & Test Commands

Run inside `app/`:

```bash
# 1. Install dependencies and verify no jni / native_toolchain_c transitive drift
flutter pub get
flutter pub deps --no-dev

# 2. Format & static analysis
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos

# 3. Unit & widget test suite with coverage
flutter test --coverage

# 4. Release split APKs and App Bundle
flutter build apk --release --split-per-abi
flutter build appbundle --release
```

### Automated Audit Scripts

From the repository root on Windows PowerShell:

```powershell
# Verify arm64-v8a APK, armeabi-v7a APK, and app-release.aab are each < 40 MB (41,943,040 bytes)
.\tests\scripts\check_apk_size.ps1

# Static source scan + merged release manifest / apkanalyzer permission check
.\tests\scripts\check_privacy_audit.ps1 -RequireReleaseArtifacts

# Verify Conventional Commits, author/committer identity, and zero tracked secrets
.\tests\scripts\check_git_hygiene.ps1
```

Performance profiling methodology is documented in [`tests/perf/benchmark_spec.md`](tests/perf/benchmark_spec.md).

---

## CI/CD & Signed Release Setup

### Workflows

- **CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)):** Runs on every `push` (`main`, `develop`, `feature/**`) and `pull_request` (`main`, `develop`). Enforces dependency tree hygiene, formatting, `flutter analyze --fatal-infos`, `flutter test --coverage`, release split APK & AAB builds, `< 40 MB` artifact size checks, offline privacy & `apkanalyzer` manifest permission audits, and git history hygiene.
- **Release ([`.github/workflows/release.yml`](.github/workflows/release.yml)):** Triggers on `v*` version tags (e.g., `v1.0.0`). Runs lint and tests, validates signing secrets, configures ephemeral release signing from GitHub Secrets, verifies release signatures, `< 40 MB` size limits, and offline privacy manifest gates, generates `SHA256SUMS.txt`, and publishes a GitHub Release with split APKs and AAB attached.

### Required GitHub Secrets for Tag Releases

Keystores and `key.properties` are **never** committed to the repository. Configure the following secrets under **Settings → Secrets and variables → Actions**:

| Secret Name | Description |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | Base64-encoded `.jks` or `.keystore` release signing file |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore store password (`storePassword`) |
| `ANDROID_KEY_ALIAS` | Signing key alias (`keyAlias`) |
| `ANDROID_KEY_PASSWORD` | Signing key password (`keyPassword`) |

#### Generating & Encoding an Upload Keystore Locally

```bash
keytool -genkeypair -v \
  -keystore scanit-upload.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias scanit
```

Encode to Base64 without line breaks:

- **Linux / macOS:** `base64 -w 0 scanit-upload.jks` (or `base64 -i scanit-upload.jks | tr -d '\n'`)
- **Windows PowerShell:** `[Convert]::ToBase64String([IO.File]::ReadAllBytes("scanit-upload.jks")) | Set-Clipboard`

Tag and push to trigger a signed release:

```bash
git tag v1.0.0
git push origin v1.0.0
```

---

## Changelog

### `v1.0.0` — Initial Release

- **Design & Brand System:** Added end-to-end user flows, phone/tablet responsive wireframes, Light/Dark WCAG AA design tokens, interactive HTML/SVG screen previews, 3 ScanIt logo concepts (with *Aperture Page* selected), and adaptive Android mipmap/master icons.
- **Architecture & Core Scaffold:** Defined modular Flutter/Dart architecture, transactional SQLite schema (`scanit.db`), atomic `VaultStorage`, `ScanItTheme` (`Inter` + `Noto Naskh Arabic`), adaptive navigation shell, and English/Urdu (`en`/`ur`) RTL localization.
- **Scanner & Image Enhancement:** Implemented CameraX lifecycle management with background/route disposal and 90 s inactivity watchdog, `lumaY8` quad edge detection, 8-DOF perspective homography warp, auto-deskew, shadow removal, 5 filter presets (`Original`, `B&W`, `Grayscale`, `Color`, `Magic`), and gallery/SAF import.
- **Offline English & Urdu OCR:** Integrated `tesseract4android` (`4.9.0`) via Kotlin `MethodChannel` (`com.scanit.app/ocr`) with lazy `tessdata_fast` extraction, `Dispatchers.IO` execution, word bounding boxes, and editable OCR sheets.
- **Export & Document Editor:** Built searchable PDF export with invisible `Tr 3` EN/UR text layers, pure-Dart OOXML `.docx` export with RTL Urdu formatting, PDF merge/split/page operations, annotations, saved signatures, and watermarks.
- **Library, Reader & Settings:** Delivered folder management, full-text OCR search, hardware-accelerated PDF rendering (`pdfx`), BiDi/NFKC search highlights, theme/language/quality preferences, and temp cache management.
- **Verification & CI/CD:** Added deterministic test fixtures, size/privacy/git audit scripts, GitHub Actions CI pipeline, and tag-triggered signed release workflow.

---

## Licensing

All code, dependencies, OCR models, and bundled fonts use permissive open-source licenses (`MIT`, `BSD-2-Clause`, `BSD-3-Clause`, `Apache-2.0`, `SIL OFL-1.1`). See [`docs/LICENSES.md`](docs/LICENSES.md) for the complete inventory.
