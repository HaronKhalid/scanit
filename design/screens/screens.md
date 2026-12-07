# ScanIt High-Fidelity Screen Specifications (All 9 Screens)

Interactive visual mockups (Light & Dark modes): [`preview.html`](./preview.html)

---

## Screen 1: Library (Home)
- **Route:** `/`
- **Purpose:** Instant offline access to all scanned/imported documents, folders, full-text EN/UR search, sorting, and batch PDF merge entry.
- **Light & Dark Surfaces:** Scaffold `bgCanvas`, cards `bgSurface` with `1dp` `borderSubtle`, elevated search bar `bgSurfaceElevated`.
- **Key Elements:**
  - **Top AppBar (`64dp`):** ScanIt Aperture logo mark + `"ScanIt"`, Import (`image/PDF`) action (`48dp`), Grid/List view toggle (`48dp`), Selection/Merge overflow (`48dp`).
  - **Search Bar:** Pill (`24dp` radius), placeholder `"Search documents & OCR text..."`, clears in 1 tap, normalizes Urdu BiDi presentation forms.
  - **Folder Chip Strip:** `"All (18)"`, `"Invoices"`, `"IDs & Passports"`, `"Urdu Docs"`, `"+ New Folder"`. Active pill uses `brandPrimary` fill + `onBrandPrimary` text.
  - **Sort Row:** Item count (`"18 documents"`, tabular numerals) + Sort dropdown (`Updated ↓`, `Name A–Z`, `Size`, `Pages`).
  - **Document Cards:** Portrait thumbnail (`0.72` ratio), top-end page count badge (`"4p"`), bottom-start `"OCR"` pill when indexed, title (`titleMedium`, max 2 lines), metadata (`"Dec 6 · 1.2 MB"`), `48dp` overflow menu (`Rename`, `Move`, `OCR`, `Export PDF`, `Export DOCX`, `Share`, `Delete`).
  - **Empty State:** Custom SVG illustration + `"No documents yet — Scan or import offline"` + primary CTA.
  - **Tablet (`>=600dp`):** Left `80dp` `NavigationRail` + 3–4 col Grid + `340dp` Quick Inspector right pane.

---

## Screen 2: Camera Scanner
- **Route:** `/scanner`
- **Purpose:** Fast auto-edge capture & multi-page batch scanning with zero wake locks and immediate camera release on pause/leave.
- **Canvas:** Always uses dark viewfinder chrome (`#070B10` / `scannerOverlay`) in both Light & Dark app themes for glare-free framing.
- **Key Elements:**
  - **Top Bar:** Close (`48dp`), Flash (`Off` default / `Auto` / `Torch`), Edge Mode (`Auto-Edge` active in `#2DD4BF` / `Manual`), Quality pill (`High 2480px`).
  - **Viewfinder Overlay:** Live animated `scannerQuadStroke` (`2.5dp` `#2DD4BF`) polygon with `scannerQuadFill` (`20%` alpha) + subtle confidence pill (`"Document Locked — Hold Steady"`).
  - **90s Idle Overlay:** Releases hardware `CameraController` and shows centered translucent card `"Camera paused to save battery"` + `"Tap to Resume"` button (`brandPrimary`).
  - **Bottom Bar (`112dp`):** Gallery Import (`48dp`), `72dp` Dual-Ring Shutter (`#FFFFFF` inner circle, `#2DD4BF` capture flash ring), Batch Stack (`48dp` thumbnail preview with live count badge `"3"` -> `"Done"`).

---

## Screen 3: Crop & Perspective Correction
- **Route:** `/crop/:docId/:pageId`
- **Purpose:** Fine-tune 4-corner quadrilateral before 8-DOF homography warp in background `Isolate`.
- **Key Elements:**
  - **Top Bar:** Back, `"Crop Page 1 of 3"`, `"Auto Detect"` button (`48dp` height).
  - **Interactive Quad Canvas:** Raw image centered with darkened outside scrim (`bgScrim`), `2dp` teal polygon edges, and 4 circular `24dp` corner handles (`48dp` invisible hit box).
  - **Loupe Magnifier:** `96dp` circular zoomed preview (`2.5x`) with crosshairs rendered `64dp` above active finger touch point.
  - **Bottom Bar:** `Full Frame` (`48dp`), `Rotate 90°` (`48dp`), `Apply Crop →` (`brandPrimary` CTA).

---

## Screen 4: Enhance & Filters
- **Route:** `/enhance/:docId`
- **Purpose:** Non-destructive visual cleanup (filters, auto-deskew, shadow removal, brightness/contrast, rotation) off the UI thread.
- **Key Elements:**
  - **Top Bar:** Back, `"Enhance (1/3)"`, `"Apply to All"` chip toggle, `"Save"` primary button.
  - **Preview Canvas:** Zoomable processed page + `"Hold to compare original"` subtle pill + non-blocking Isolate spinner pill during filter recompute.
  - **Filter Preset Strip (`76dp`):** 5 live `64×64dp` preview tiles (`Original`, `B&W`, `Grayscale`, `Color`, `Magic`) with `2dp` `brandPrimary` selection ring.
  - **Adjustment Controls:**
    - Quick Toggles: `Auto Deskew`, `Shadow Removal`, `Rotate 90°`.
    - Sliders: `Brightness (-100%..+100%)`, `Contrast (50%..200%)`, `Fine Tilt (-15°..+15°)`.

---

## Screen 5: OCR Editor (Offline English & Urdu)
- **Route:** `/ocr/:docId/:pageId`
- **Purpose:** Run on-device Tesseract (`eng`, `urd`, `eng+urd`) and inspect/edit recognized text before saving or exporting.
- **Key Elements:**
  - **Top Bar:** Back, `"OCR Editor"`, Language Segmented Pill (`EN`, `UR`, `EN+UR`), `Copy` icon (`48dp`), `Save` button.
  - **Segmented View Switch:** `Editable Text` | `Page + Word Boxes`.
  - **Editable Text Pane:**
    - Uses `Inter` (`16sp`) for Latin and `Noto Naskh Arabic` (`17sp`, `30sp` line height) with automatic RTL directionality for Urdu lines.
    - Word count & recognition duration badge (`"142 words · 1.1s offline"`).
  - **Word Boxes Overlay:** Interactive translucent teal bounding boxes over the scanned page; tapping a word scrolls/focuses it in the editor.
  - **Bottom Export Dock:** `"Save to Index"`, `"Searchable PDF"`, `"Export .docx"`.

---

## Screen 6: Document Editor
- **Route:** `/editor/:docId`
- **Purpose:** Full page management, PDF merge/split, annotations, signatures, and watermarks.
- **Key Elements:**
  - **Top Bar:** Back, editable document title, `Undo` / `Redo` (`48dp`), `Export` (`brandPrimary`).
  - **Mode Tabs:** `Pages` (drag-reorder thumbnail grid, multi-select delete/rotate/split, `+ Add Page` from camera/gallery) | `Annotate` (single-page canvas).
  - **Annotation Toolbar:** `Highlight` (yellow/teal/pink), `Ink` (color + width), `Text Box` (LTR/RTL toggle), `Shape` (Rect/Arrow), `Signature` (opens saved tray or Signature Pad), `Watermark` (text, opacity, angle `-60°..+60°`, tiled toggle).
  - **PDF Merge & Split Modal:** Multi-document drag orderer for Merge; page range chips (`e.g., 1-3, 4-8`) for Split.

---

## Screen 7: Signature Pad
- **Route:** `/signature/new` (modal route)
- **Purpose:** Capture crisp vector/transparent PNG signatures stored locally for reuse across documents.
- **Key Elements:**
  - **Canvas (`bgSurface`):** Clean ruled baseline (`borderSubtle`), smooth Bezier ink strokes, `"Sign here"` watermark prompt until first stroke.
  - **Tool Strip:** Ink Color swatches (`#0F172A` Black, `#1D4ED8` Blue, `#0B6B63` Teal), Stroke Weight (`Thin`, `Medium`, `Bold`), `Clear` (`48dp`).
  - **Saved Signatures Tray:** Horizontal strip of saved signatures with delete (`✕`) and tap-to-place.
  - **Bottom CTA:** `"Cancel"` + `"Save & Place Signature"` (`brandPrimary`).

---

## Screen 8: Document Reader
- **Route:** `/reader/:docId`
- **Purpose:** Fast, smooth 60 fps viewing of PDFs (`PdfxPageRenderer`) and scans with search, zoom, and page navigation.
- **Key Elements:**
  - **Top AppBar:** Back, Document Title, Search (`48dp`), `OCR` (`48dp`), `Edit` (`48dp`), `Export / Share` (`48dp`).
  - **Search Bar (expandable):** Input with EN/UR BiDi normalization, match counter (`"2 / 7"`), Previous/Next match buttons (`48dp`), Close (`48dp`). Active match highlighted in orange (`ocrHighlightActiveFill`), secondary matches in yellow (`ocrHighlightFill`).
  - **Viewer Canvas (`bgSurfaceSunken`):** Pinch-to-zoom (`1.0x – 5.0x`), double-tap `1.0x ↔ 2.5x`, crisp page shadows.
  - **Bottom Navigation Bar:** Page scrubber slider (`"Page 2 of 8"`) + accessible `- 100% +` zoom stepper (`48dp` targets).

---

## Screen 9: Settings
- **Route:** `/settings`
- **Purpose:** Offline privacy controls, Light/Dark/System theme, EN/UR language, quality/OCR defaults, and storage management.
- **Key Elements:**
  - **Offline Privacy Banner (`brandPrimaryContainer`):** Shield icon + `"100% Offline · Zero Network Permissions · No Account or Trackers"`.
  - **Appearance & Language Group:** Theme (`System`, `Light`, `Dark`), App Language (`English`, `اردو (RTL)`).
  - **Scan & OCR Defaults Group:** Default Scan Quality (`Low 1200px`, `Medium 1800px`, `High 2480px`, `Original`), Default OCR Language (`English`, `Urdu`, `English + Urdu`), `Auto Edge Detection` switch, `Save Copies to Gallery` switch (off by default).
  - **Storage Management Group:** Segmented bar showing `Scans`, `Processed Cache`, `Exports`, `OCR Models`; `"Clear Temporary Cache (18.4 MB)"` button (`statusDanger` outline) that safely removes only regenerable thumbnails/temp files.
