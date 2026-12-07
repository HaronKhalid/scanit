# ScanIt Logo Concepts & Brand Mark Selection

Three distinct brand marks were designed for ScanIt to explore different visual metaphors for fast, lightweight, offline document scanning.

---

## Concept 1: Aperture Page (**Selected Primary Mark**)
- **Files:** [`concept-1-aperture-page.svg`](./concept-1-aperture-page.svg) · [`concept-1.png`](./concept-1.png)
- **Visual Metaphor:** A crisp folded paper document framed inside a precision dual-arc optical shutter ring with an active scan horizon beam.
- **Palette:** Deep Scan Teal gradient (`#0D8A7E` → `#0B6B63` → `#063B43`), crisp white document (`#FFFFFF` → `#E6FFFA`), and mint accent (`#5EEAD4` / `#2DD4BF`).
- **Why Selected:**
  1. **Instant Recognition at Small Sizes (`48dp`):** The high-contrast white folded page inside the teal field remains unmistakably readable at `mdpi` (`48×48px`) and in Android notification/app-drawer contexts.
  2. **Adaptive Icon Compatibility:** Centered optical ring + sheet fit comfortably inside Android's `66dp` adaptive safe zone without clipping on circle, squircle, teardrop, or rounded-square masks.
  3. **Dual Meaning:** Communicates both *camera capture* (aperture arcs + scan line) and *clean digital paper* (folded document).

---

## Concept 2: Folded Prism
- **Files:** [`concept-2-folded-prism.svg`](./concept-2-folded-prism.svg) · [`concept-2.png`](./concept-2.png)
- **Visual Metaphor:** An isometric folded paper ribbon forming an abstract **"S"** bisected by a bright cyan-teal optical scan bar.
- **Palette:** Deep Slate (`#0F172A` → `#1E293B`), Mint (`#5EEAD4`), Cobalt (`#1D4ED8`), and Cyan (`#38BDF8`).
- **Strengths & Trade-off:** Strong geometric monogram (`S` for ScanIt) and modern depth, though slightly more abstract than Concept 1 when viewed next to competing utility icons at small launcher sizes.

---

## Concept 3: Corner Brackets
- **Files:** [`concept-3-corner-brackets.svg`](./concept-3-corner-brackets.svg) · [`concept-3.png`](./concept-3.png)
- **Visual Metaphor:** Four camera viewfinder corner brackets locking around an OCR-highlighted document sheet on a light paper surface.
- **Palette:** Cool Paper (`#F8FAFC` → `#E2E8F0`), Deep Scan Teal (`#0B6B63`), Slate (`#0F172A`), and Mint OCR highlight (`#2DD4BF`).
- **Strengths & Trade-off:** Directly illustrates auto edge detection and OCR word highlighting, making it great for in-app empty states and onboarding illustrations, while Concept 1 has stronger visual contrast on both light and dark device wallpapers.

---

## Usage & Clear-Space Rules (Selected Mark — Concept 1)
- **Minimum Clear Space:** `12%` of icon width around the foreground mark.
- **Minimum Render Size:** `24×24dp` for monochrome UI header mark; `48×48px` (`mdpi`) for launcher icons.
- **Light & Dark Surfaces:** Use the full-color teal squircle on light backgrounds, and either the full-color squircle or the crisp white/mint foreground SVG on dark backgrounds.
