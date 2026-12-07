# ScanIt Structural Wireframes (Phone & Tablet)

Visual diagram: [`wireframes.svg`](./wireframes.svg)

---

## 1. Responsive Breakpoint Architecture

| Class | Width | Navigation Chrome | Primary Layout Pattern |
|---|---|---|---|
| **Phone (Compact)** | `< 600dp` (baseline `360 × 800dp`) | Bottom Navigation Bar (`72dp`) on root destinations (`Library`, `Merge/Tools`, `Settings`) + `56dp` Scan FAB | Single-pane vertical stack; modal bottom sheets for Sort, Export, OCR Language, Watermark |
| **Tablet (Medium / Expanded)** | `>= 600dp` (baseline `1024 × 768dp`) | Persistent start-side `NavigationRail` (`80dp`) with top Scan FAB | Two-pane & three-pane splits maximizing document canvas & eliminating modal clutter |

---

## 2. Screen-by-Screen Wireframe Specifications

### 2.1 Library Screen
- **Phone (`<600dp`):**
  - Top AppBar (`64dp`): Brand mark + `"ScanIt"`, Import button (`48dp`), View Toggle (`Grid/List`), Overflow (`Merge PDFs`, `Select`).
  - Search Bar (`48dp` pill): Searches titles & OCR text (`EN / UR`).
  - Horizontal Folder Chip Strip (`All`, `Invoices`, `IDs`, `+ New Folder`) + Sort pill (`Updated ↓`).
  - Scrollable 2-column Grid (or single-column List) of Document Cards (`thumbnail`, `title`, `pages · size · date`, `OCR` badge, `⋮` action).
  - Bottom Nav (`Library`, `Tools`, `Settings`) + anchored `Scan` FAB.
- **Tablet (`>=600dp`):**
  - Left `80dp` `NavigationRail` (`Scan` FAB at top, `Library`, `Tools`, `Settings`).
  - Center-left Main Pane (`62%`): Search + Folder chips + 3–4 column Document Grid.
  - Right Quick Inspector Pane (`38%`, min `320dp`): Selected document preview, page count, OCR text snippet, and instant action buttons (`Read`, `Edit`, `OCR`, `Export PDF`, `Export DOCX`, `Share`, `Delete`).

### 2.2 Camera Scanner Screen
- **Phone (`<600dp`):**
  - Full-bleed dark viewfinder with live teal detected-quad overlay.
  - Top Overlay Bar: Close (`48dp`), Flash (`Off/Auto/Torch`), Edge Mode (`Auto/Manual`), Quality Pill (`High`).
  - Bottom Control Bar (`112dp`): Gallery Import (`48dp`) | Shutter (`72dp`) | Batch Stack Thumbnail (`48dp` + count badge & `"Done"`).
  - Idle banner if inactive 90s: `"Camera paused to save battery — Tap to resume"`.
- **Tablet (`>=600dp`):**
  - Left/Center (`78%`): Full-height camera viewfinder + top utility pills.
  - Right Side Dock (`22%`, `220dp`): Vertical Batch Filmstrip (`Page 1, 2, 3...`), centered `72dp` Shutter button, Gallery button, and `"Next: Crop (N)"` CTA.

### 2.3 Crop & Perspective Correction
- **Phone (`<600dp`):**
  - Top Bar: Back, `"Crop Page 1/3"`, `Auto Detect` action.
  - Center Dark Canvas: Raw capture with 4 corner drag handles (`24dp` visible / `48dp` hit target) + polygon outline + active `96dp` loupe magnifier above finger.
  - Bottom Action Bar: `Full Frame`, `Rotate 90°`, primary `Apply Crop →` button.
- **Tablet (`>=600dp`):**
  - Left (`72%`): High-res raw image canvas with corner handles.
  - Right (`28%`): Page list + quick `Auto Detect` / `Full Frame` / `Rotate 90°` controls + `Apply Crop` CTA.

### 2.4 Enhance & Filters
- **Phone (`<600dp`):**
  - Top Bar: Back, `"Enhance"`, `Apply to All` toggle, `Save` button.
  - Center Canvas (`58%` height): Live processed preview (zoomable) with before/after press-and-hold compare badge.
  - Bottom Tool Deck:
    - Filter Thumbnail Strip (`Original`, `B&W`, `Grayscale`, `Color`, `Magic`).
    - Expandable Adjustment Sliders (`Brightness`, `Contrast`, `Deskew`) + Quick Toggles (`Auto Deskew`, `Shadow Removal`, `Rotate 90°`).
- **Tablet (`>=600dp`):**
  - Left (`65%`): Full-height preview canvas with side-by-side compare toggle.
  - Right (`35%`, `340dp`): Filter preset grid + Brightness/Contrast/Deskew sliders + Shadow Removal & Auto-Deskew switches + `Save Document` button.

### 2.5 OCR Editor (English & Urdu)
- **Phone (`<600dp`):**
  - Top Bar: Back, `"OCR Text"`, Language Selector Chip (`EN`, `UR`, `EN+UR`), `Copy` & `Save` actions.
  - Segmented Toggle: `[ Recognized Text ]` | `[ Page + Boxes ]`.
  - Editable multiline `TextField` (`Noto Naskh Arabic` for Urdu with RTL paragraph alignment; `Inter` for English) + Bottom action bar (`Run OCR`, `Export Searchable PDF`, `Export DOCX`).
- **Tablet (`>=600dp`):**
  - Left (`48%`): Page image with clickable detected `OcrWordBox` overlays.
  - Right (`52%`): Live synchronized editable text pane (auto-RTL for Urdu) + Language chip + `Save to Index` / `Export` buttons.

### 2.6 Document Editor & Signature Pad
- **Phone (`<600dp`):**
  - Top Bar: Back, Document Title, `Undo/Redo`, `Export`.
  - Mode Switcher: `Pages` (drag-reorder grid + rotate/delete/append/split) | `Annotate` (single page canvas + bottom tool strip: `Highlight`, `Ink`, `Text`, `Shape`, `Signature`, `Watermark`).
  - **Signature Pad:** Full-screen landscape/portrait modal with smooth stroke canvas, color dots, stroke width slider, `Clear`, and `Save & Place`.
- **Tablet (`>=600dp`):**
  - Three-region workspace: Left `180dp` Draggable Page Thumbnail Rail (with quick Rotate/Delete/Add Page/Split) + Center Large Annotation Canvas + Right/Bottom Floating Tool Dock (`Highlight`, `Ink`, `Text`, `Shape`, `Signature`, `Watermark`).

### 2.7 Document Reader
- **Phone (`<600dp`):**
  - Top AppBar (auto-hides on tap): Back, Title, Search icon, `OCR`, `Edit`, `Export/Share`.
  - Inline Search Bar (when active): Query input (EN/UR), `"2 / 7"`, Prev/Next arrows, Close.
  - Interactive Zoom Canvas (`1.0x – 5.0x`) with highlighted search match boxes.
  - Bottom Scrubber Bar: `Page 3 of 12` slider + `- 100% +` accessible zoom controls.
- **Tablet (`>=600dp`):**
  - Collapsible Left `180dp` Page Thumbnail Sidebar + Center Interactive Canvas + Persistent Top Toolbar with inline Search field, Zoom pill, `OCR`, `Edit`, and `Export` buttons.

### 2.8 Settings
- **Phone (`<600dp`):** Single-column grouped cards (`Appearance & Language`, `Scan & OCR Defaults`, `Storage Management` bar chart + `Clear Cache`, `Offline Privacy Audit`).
- **Tablet (`>=600dp`):** Left `280dp` Category List (`Appearance`, `Scanning & OCR`, `Storage`, `Privacy & About`) + Right Detail Pane.
