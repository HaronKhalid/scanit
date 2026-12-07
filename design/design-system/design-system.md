# ScanIt Design System

**Version:** 1.0.0  
**Token Source:** [`tokens.json`](./tokens.json)  
**Target Framework:** Flutter 3 (Material 3 customized via `ScanItTokens` `ThemeExtension`)

---

## 1. Design Principles

1. **Paper-First Clarity:** Surfaces mimic clean crisp paper in Light mode (`#FFFFFF` on `#F7F9FC`) and calm deep slate in Dark mode (`#131C26` on `#0B1118`) so scanned documents remain the visual hero.
2. **Instant Offline Confidence:** Zero upsell banners, zero account gates, zero network spinners. Every action resolves deterministically on-device.
3. **Bilingual & Bidirectional by Default:** English (`Inter`, LTR) and Urdu (`Noto Naskh Arabic`, RTL) share equal typographic dignity, generous line height, and mirrored navigation chrome where appropriate.
4. **Thumb-Reach Ergonomics & Precision:** Primary capture/save actions sit comfortably in the bottom thumb zone on phones (`<600dp`) and adapt into persistent rails and split panes on tablets (`>=600dp`).

---

## 2. Color System & Verified Contrast Ratios

All paired foreground/background tokens exceed **WCAG 2.1 AA (`>= 4.5:1` for normal text, `>= 3.0:1` for large text & UI controls)**.

### 2.1 Surface Hierarchy & Text Tokens

| Token | Light Hex | Dark Hex | Role |
|---|---|---|---|
| `bgCanvas` | `#F7F9FC` | `#0B1118` | App scaffold background behind cards and panes |
| `bgSurface` | `#FFFFFF` | `#131C26` | Primary cards, document list rows, reader bars, sheets |
| `bgSurfaceElevated` | `#EEF2F7` | `#1B2634` | Search bars, chips, grouped settings tiles, secondary panes |
| `bgSurfaceSunken` | `#E2E8F0` | `#070B10` | Thumbnail wells, reader backdrop behind PDF pages |
| `borderSubtle` | `#CBD5E1` | `#273445` | 1dp structural dividers, card outlines in light/dark |
| `borderStrong` | `#94A3B8` | `#475569` | Input outlines, focused controls |
| `textPrimary` | `#0F172A` | `#F1F5F9` | Headlines, document titles, primary body |
| `textSecondary` | `#334155` | `#CBD5E1` | Subtitles, metadata, OCR body copy |
| `textMuted` | `#475569` | `#94A3B8` | Timestamps, byte sizes, helper labels |

### 2.2 Brand & Semantic Tokens

| Token | Light Hex | Light On-Color | Dark Hex | Dark On-Color | Usage |
|---|---|---|---|---|---|
| `brandPrimary` | `#0B6B63` | `#FFFFFF` | `#2DD4BF` | `#042F2E` | Primary CTAs, FAB, active nav indicator, shutter ring |
| `brandPrimaryContainer` | `#CCFBF1` | `#064E48` | `#0F3D39` | `#99F6E4` | Selected chips, active folder badges, offline privacy pill |
| `brandSecondary` | `#1D4ED8` | `#FFFFFF` | `#60A5FA` | `#0B1118` | Secondary actions, DOCX export badge, links |
| `statusSuccess` | `#15803D` | `#FFFFFF` | `#4ADE80` | `#052E16` | Export complete, OCR done, auto-edge locked |
| `statusWarning` | `#B45309` | `#FFFFFF` | `#FBBF24` | `#271A03` | Low contrast edge hint, storage >80% alert |
| `statusDanger` | `#B91C1C` | `#FFFFFF` | `#F87171` | `#2B0B0B` | Delete document, clear cache, camera permission denied |
| `statusInfo` | `#0369A1` | `#FFFFFF` | `#38BDF8` | `#041E2B` | Batch tip, PDF page count pill |

### 2.3 Contrast Verification Matrix

| Foreground / Background Pair | Light Ratio | Dark Ratio | WCAG AA (`>=4.5:1`) |
|---|---|---|---|
| `textPrimary` on `bgSurface` | `17.85:1` | `15.69:1` | Pass |
| `textPrimary` on `bgCanvas` | `16.93:1` | `17.31:1` | Pass |
| `textSecondary` on `bgSurface` | `10.35:1` | `11.58:1` | Pass |
| `textMuted` on `bgSurface` | `7.58:1` | `6.70:1` | Pass |
| `textMuted` on `bgSurfaceElevated` | `6.74:1` | `5.96:1` | Pass |
| `onBrandPrimary` on `brandPrimary` | `6.37:1` | `7.77:1` | Pass |
| `brandPrimary` on `bgSurface` | `6.37:1` | `9.23:1` | Pass |
| `onBrandPrimaryContainer` on `brandPrimaryContainer` | `8.51:1` | `9.54:1` | Pass |
| `onBrandSecondary` on `brandSecondary` | `6.70:1` | `7.46:1` | Pass |
| `onStatusSuccess` on `statusSuccess` | `5.02:1` | `8.55:1` | Pass |
| `onStatusWarning` on `statusWarning` | `5.02:1` | `10.18:1` | Pass |
| `onStatusDanger` on `statusDanger` | `6.47:1` | `6.57:1` | Pass |
| `onStatusInfo` on `statusInfo` | `5.93:1` | `8.00:1` | Pass |

---

## 3. Typography & RTL Urdu Guidelines

### 3.1 Font Pairing
- **Latin UI & Numerals:** `Inter` (`Regular 400`, `SemiBold 600`, `Bold 700`) with `fontFeatures: [FontFeature.tabularFigures()]` on page counts, file sizes, and timestamps to eliminate jitter during live updates.
- **Urdu & Arabic Script:** `Noto Naskh Arabic` (`Regular 400`) bundled locally in `app/assets/fonts/` for crisp ligature rendering in UI labels, OCR editor output, and embedded PDF/DOCX exports.

### 3.2 Type Scale

| Style | Size (sp) | Line Height (sp) | Weight | Tracking | Usage |
|---|---:|---:|---:|---:|---|
| `displayLarge` | 32 | 40 | 700 | -0.5 | Empty-state hero headings |
| `headlineMedium` | 24 | 32 | 700 | -0.25 | Screen headers (Library, Settings) |
| `titleLarge` | 20 | 28 | 600 | 0 | AppBar titles, sheet headings |
| `titleMedium` | 16 | 24 | 600 | 0.1 | Card titles, folder names, setting groups |
| `bodyLarge` | 16 | 24 | 400 | 0.15 | OCR editor text (EN), dialog descriptions |
| `bodyMedium` | 14 | 20 | 400 | 0.2 | Secondary descriptions, snackbars |
| `labelLarge` | 14 | 20 | 600 | 0.1 | Buttons, tabs, filter chips |
| `labelSmall` | 12 | 16 | 600 | 0.4 | Badges (`PDF`, `OCR`, `24 KB`) |
| `caption` | 12 | 16 | 400 | 0.3 | Metadata (`Dec 6 · 4 pages`) |
| `urduBody` | 17 | 30 | 400 | 0 | Urdu OCR text & RTL body (extra vertical clearance for diacritics/ascenders) |

### 3.3 RTL & Localization Rules
1. Use Flutter's `EdgeInsetsDirectional`, `BorderRadiusDirectional`, and `AlignmentDirectional` everywhere (`start`/`end` instead of `left`/`right`) except on physical spatial editors (Perspective Crop Quad, Document Page Canvas, Signature Pad).
2. **Mirror in RTL:** Back arrows, chevrons, drawer/rail placement, list-tile leading thumbnails, reading order indicators.
3. **Never Mirror in RTL:** Camera shutter button, flash toggle, zoom `+`/`-` order, clockwise/counter-clockwise rotate icons, physical page canvas coordinates.
4. **Mixed-Script OCR Fields:** OCR text boxes auto-detect `Bidi` paragraphs so English and Urdu lines align naturally (`TextAlign.start` per paragraph).

---

## 4. Spacing, Radii, Elevation & Breakpoints

### 4.1 4dp / 8dp Spacing Scale
- `xs = 4dp`, `sm = 8dp`, `md = 12dp`, `lg = 16dp`, `xl = 20dp`, `xxl = 24dp`, `xxxl = 32dp`, `section = 48dp`.
- Screen outer padding: `16dp` on phones (`<600dp`), `24dp` on tablets (`>=600dp`).
- Card internal padding: `12dp` (compact grid) / `16dp` (list row & settings cards).

### 4.2 Corner Radii
- `xs = 4dp` (inline OCR highlight pills, small tags)
- `sm = 8dp` (thumbnails, filter chips, small action buttons)
- `md = 12dp` (document cards, text fields, segmented buttons)
- `lg = 16dp` (grouped containers, preview panes)
- `xl = 24dp` (bottom sheets, modal dialogs)
- `full = 9999dp` (circular icon buttons, shutter button, pill badges)

### 4.3 Responsive Breakpoints
- **Compact / Phone (`< 600dp`):** Single-pane stack, bottom navigation / bottom action bar, primary `FloatingActionButton` at bottom-end, 2-column thumbnail grid in Library Grid view.
- **Medium / Tablet (`600dp – 839dp`):** `80dp` `NavigationRail` on start edge, 3–4 column Library grid, side-by-side Enhance controls (`320dp` panel) + image canvas.
- **Expanded / Large Tablet (`>= 840dp`):** Persistent two-pane split layouts:
  - Library: `NavigationRail` + Document Grid/List + `340dp` Document Quick Inspector.
  - Document Editor & Reader: `180dp` Page Thumbnail Rail + Full Document Canvas + Contextual Tool Dock.
  - Settings: `300dp` Category List + Detail Pane.

---

## 5. Core Component Specifications

1. **Touch Targets (`>= 48dp`):** Every interactive icon button, filter chip, folder pill, crop corner handle, and scrubber thumb enforces a minimum `48dp × 48dp` hit box even when the visible glyph is `20–24dp`.
2. **Primary Scan FAB:** `56dp × 56dp` (`16dp` radius) in `brandPrimary` with `onBrandPrimary` camera icon + optional extended label `"Scan"` on tablet rails.
3. **Document Card (`List` & `Grid` modes):**
   - Thumbnail (`0.72` portrait aspect ratio, `8dp` radius, `1dp` `borderSubtle`) with page count badge (`"4p"`) and OCR badge (`"OCR"` when indexed).
   - Title (`titleMedium`, max 2 lines ellipsis), folder chip + timestamp + byte size (`caption` with tabular digits), and `48dp` overflow menu (`Rename`, `Move`, `OCR`, `Export PDF`, `Export DOCX`, `Share`, `Delete`).
4. **Perspective Crop Handles:**
   - Visible `24dp` circular ring (`brandPrimary` fill + `2dp` white border) with `48dp` invisible hit-slop.
   - Dragging shows a `96dp` circular **loupe magnifier** offset `64dp` above the finger so corners align cleanly without finger occlusion.
5. **Filter Preset Strip:** Horizontal scrollable strip (`72dp` height) showing live `64dp × 64dp` thumbnail previews for `Original`, `B&W`, `Grayscale`, `Color`, and `Magic`, with `2dp` `brandPrimary` active border.
6. **Camera Shutter & Batch Strip:**
   - Bottom dark translucent bar (`scannerOverlay`): left = Gallery Import (`48dp`), center = `72dp` dual-ring Shutter button (`#FFFFFF` inner fill, `brandPrimary` progress ring during capture), right = Batch Thumbnail Stack (`48dp` with live count badge -> opens Batch Review / Crop).
   - Top bar: Back (`48dp`), Flash toggle (`Off/Auto/Torch`), Auto-Edge toggle (`Auto/Manual`), Quality pill (`High`).
7. **Offline Privacy Badge:** Displayed in Settings and About (`"100% Offline · No Account · No Trackers"` in `brandPrimaryContainer`).

---

## 6. Accessibility & Performance Guidelines

- **Semantic Labels:** Every icon-only button, page thumbnail (`"Page 2 of 5"`), crop handle (`"Top-left crop corner"`), and annotation tool carries explicit `Semantics(label: ..., button: true)`.
- **Reduced Motion:** Respect `MediaQuery.disableAnimations` by replacing slide transitions with `0 ms` instant cuts.
- **60 fps Discipline:** Thumbnails decode lazily at target display size (`cacheWidth: 320`); heavy CV/OCR/PDF tasks show deterministic non-blocking progress pills driven by background `Isolate` streams.
