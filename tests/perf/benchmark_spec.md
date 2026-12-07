# ScanIt Performance & Quality Verification Protocol

This document defines the reproducible measurement protocol for all **non-functional performance, footprint, and privacy requirements** across two execution tiers:

1. **Host & Build Gates** (run on Windows/Linux CI and local developer workstations without an Android device).
2. **Android Device / Emulator Gates** (run whenever an Android device via `adb` or a provisioned Android emulator is attached).

> **Reporting Rule:** `docs/TEST_REPORT.md` MUST separate executed Host/Build measurements from Device-only metrics. If no Android device/emulator is connected, device runtime metrics MUST be recorded explicitly as `NOT RUN — no attached Android device/emulator in local environment`.

---

## 1. Environment Setup (Windows PowerShell 5.1)

```powershell
$env:ANDROID_HOME = "C:\Android\sdk"
$env:JAVA_HOME = "C:\Android\jdk21\jdk-21.0.13+9"
$env:PATH = "$env:JAVA_HOME\bin;$env:ANDROID_HOME\platform-tools;$env:PATH"
```

---

## 2. Performance & Privacy Target Matrix

| Area | Requirement | Target Threshold | Measurement Tier |
|---|---|---|---|
| **Startup** | Cold start time | `< 2.0 s` (`TotalTime < 2000 ms`) | Host startup deferral audit + Android `am start -W` |
| **Memory** | Idle RAM footprint | `< 150 MB` (`TOTAL PSS < 153600 KB`) | Host cache/DB bounds + Android `dumpsys meminfo` |
| **Concurrency** | Background Isolate processing | Zero UI-thread CV/OCR/PDF/DOCX blocking | Host Isolate CV latency benchmark + Kotlin `Dispatchers.IO` audit |
| **Battery** | Camera & battery lifecycle | Immediate release on background/route-exit/90 s idle; zero wake locks | Unit/widget lifecycle state tests + Android `dumpsys media.camera` / privacy audit |
| **Footprint** | Release APK & AAB size | Strictly `< 40 MB` (`< 41,943,040` bytes) | `tests/scripts/check_apk_size.ps1` |
| **Rendering** | UI smoothness (60 fps) | Frame build/raster `< 16.67 ms` (`>= 95%` frames within budget, `0%` > 33 ms) | Host widget frame timing tests + Android `dumpsys gfxinfo` |
| **Privacy** | Offline privacy & minimal permissions | Zero network calls, zero trackers/ads, zero forbidden permissions | `tests/scripts/check_privacy_audit.ps1` |

---

## 3. Host & Build Benchmark Procedures

### 3.1 Isolate CV Pipeline Latency & Peak Buffer Bounds
Run the CV pipeline unit/benchmark tests against deterministic fixtures in `tests/fixtures/`:
- `tests/fixtures/sample_skewed_quad.png` (`800x1000`):
  - `detectDocumentQuad(...)` latency target: `< 120 ms` on desktop CI / `< 250 ms` on mid-range ARM64.
  - Perspective homography warp + auto-deskew + shadow removal + each of 5 filters (`original`, `bw`, `grayscale`, `color`, `magic`) via `processPageInIsolate(...)`: record per-stage `durationMs` and verify output byte sizes and non-empty dimensions.
- `tests/fixtures/sample_english_doc.png` (`1240x1754`) & `tests/fixtures/sample_urdu_doc.png` (`1240x1754`):
  - Full-resolution `processPageInIsolate(...)` latency and memory-bounded thumbnail (`300px` wide) generation.
- `tests/fixtures/sample_multi_page.pdf` (3 pages):
  - `PdfManipulationService` merge/split/rotate/reorder latency in `Isolate.run(...)` and lazy page-0 thumbnail generation on import.

Command:
```powershell
Set-Location "d:\Digital Takhleeq\Projects\scanit\app"
flutter test --reporter expanded
```

### 3.2 Startup Deferral & Bounded Cache Audit
1. **Cold-start deferral inspection:** Verify `app/lib/main.dart` performs no synchronous SQLite schema migration, no `tessdata` asset extraction, and no `CameraController` initialization before `runApp(...)` renders the first frame.
2. **Cache bounds:** Verify `LruMemoryCache` enforces configured entry/byte ceilings and evicts deterministically without unbounded growth across repeated page loads.
3. **Widget frame budget:** Verify widget pump/scroll timing tests in `app/test/` stay under the `16.67 ms` frame build budget.

### 3.3 Release APK / AAB Size Gate (`< 40 MB`)
```powershell
Set-Location "d:\Digital Takhleeq\Projects\scanit\app"
flutter build apk --release --split-per-abi
flutter build appbundle --release
& "d:\Digital Takhleeq\Projects\scanit\tests\scripts\check_apk_size.ps1"
```
Optional bundle inspection via `apkanalyzer`:
```powershell
& "C:\Android\sdk\cmdline-tools\latest\bin\apkanalyzer.bat" apk summary "d:\Digital Takhleeq\Projects\scanit\app\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"
& "C:\Android\sdk\cmdline-tools\latest\bin\apkanalyzer.bat" apk files "d:\Digital Takhleeq\Projects\scanit\app\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" | Select-String -Pattern "libtesseract|eng\.traineddata|urd\.traineddata"
```

### 3.4 Offline Privacy & Permission Gate
```powershell
& "d:\Digital Takhleeq\Projects\scanit\tests\scripts\check_privacy_audit.ps1" -RequireReleaseArtifacts
```

---

## 4. Android Device / Emulator Benchmark Procedures

Before running, confirm a connected target:
```powershell
adb devices
```
Install the release split APK matching the target ABI (e.g., `arm64-v8a`):
```powershell
adb install -r "d:\Digital Takhleeq\Projects\scanit\app\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"
```

### 4.1 Cold Start (`< 2.0 s`)
Force-stop the app, clear caches if measuring first-frame cold start, and run 5 trials:
```powershell
for ($i = 1; $i -le 5; $i++) {
    adb shell am force-stop com.scanit.app
    Start-Sleep -Seconds 2
    Write-Host "--- Trial $i ---"
    adb shell am start -W -n com.scanit.app/.MainActivity
}
```
Record median `TotalTime` (ms) and `WaitTime` (ms). Pass criterion: median `TotalTime < 2000 ms`.

### 4.2 Idle RAM (`< 150 MB`)
Launch the app to the Library home screen, wait 10 seconds for initial idle stabilization, and capture `dumpsys meminfo`:
```powershell
adb shell dumpsys meminfo com.scanit.app
```
Inspect `TOTAL PSS` (KB). Pass criterion: `TOTAL PSS < 153600` KB (`< 150 MB`).
Repeat after running an OCR + PDF export workflow and navigating back to Library (wait 10 s) to confirm no retained bitmap/PDF memory leak keeps PSS above `150 MB`.

### 4.3 Camera Release on Background & 90 s Inactivity
1. Open the Scanner screen (`/scanner`), then verify active camera client:
   ```powershell
   adb shell dumpsys media.camera | Select-String -Pattern "com\.scanit\.app"
   ```
2. Press Android Home (send app to background) or pop `/scanner`:
   ```powershell
   adb shell input keyevent KEYCODE_HOME
   Start-Sleep -Seconds 1
   adb shell dumpsys media.camera | Select-String -Pattern "com\.scanit\.app"
   ```
   Pass criterion: `com.scanit.app` is immediately absent from active camera clients.
3. Re-open `/scanner` and leave untouched for `95` seconds:
   - Verify the UI displays the `"Tap to resume camera"` idle state and `dumpsys media.camera` shows zero active stream for `com.scanit.app`.

### 4.4 60 fps Frame Budget (`< 16.67 ms`)
Reset frame stats, scroll the Library list (10+ documents) and pan/zoom in the Document Reader for ~10 seconds, then dump `gfxinfo`:
```powershell
adb shell dumpsys gfxinfo com.scanit.app reset
# Perform library scroll + reader pinch/pan + editor sheet interaction
adb shell dumpsys gfxinfo com.scanit.app framestats
```
Inspect `Total frames rendered`, `Janky frames`, `90th percentile`, and `95th percentile`. Pass criterion: `95th percentile <= 16 ms` (or `< 16.67 ms`) and `Janky frames < 5%`.

### 4.5 End-to-End Integration & On-Device OCR Test
Run `app/integration_test/app_e2e_test.dart` on the attached device/emulator:
```powershell
Set-Location "d:\Digital Takhleeq\Projects\scanit\app"
flutter test integration_test/app_e2e_test.dart
```
Verify live `TesseractOcrChannel` recognition accuracy on:
- `tests/fixtures/sample_english_doc.png` (expects `"SCANIT"`, `"1042"`, `"250.00"`).
- `tests/fixtures/sample_urdu_doc.png` (expects Urdu tokens `"اسکین"`, `"پاکستان"`).
