# ScanIt Design Deliverables (`design/`)

Complete UI/UX design system, user flows, wireframes, screen specs, logo concepts, and adaptive Android icon assets for **ScanIt** — a fast, lightweight, 100% offline document scanner supporting English and Urdu (RTL).

---

## Directory Index

| Area | Files | Description |
|---|---|---|
| **User Flows** | [`flows/user-flows.md`](./flows/user-flows.md)<br>[`flows/user-flows.svg`](./flows/user-flows.svg) | End-to-end flows covering camera auto-scan, gallery/PDF import, crop/perspective, enhancement filters, offline EN/UR OCR, PDF/DOCX export, document editing/signatures/watermarks, reader, library, and settings. |
| **Wireframes** | [`wireframes/wireframes.md`](./wireframes/wireframes.md)<br>[`wireframes/wireframes.svg`](./wireframes/wireframes.svg) | Structural responsive layouts for both **Phone (`<600dp`)** and **Tablet (`>=600dp`)** breakpoints. |
| **Design System** | [`design-system/tokens.json`](./design-system/tokens.json)<br>[`design-system/design-system.md`](./design-system/design-system.md) | Light & Dark color tokens (verified `>= 4.5:1` WCAG AA contrast), `Inter` + `Noto Naskh Arabic` typography scale with RTL guidelines, 4dp/8dp spacing, radii, elevation, and `>= 48dp` touch-target specs. |
| **Screen Specs & Preview** | [`screens/screens.md`](./screens/screens.md)<br>[`screens/preview.html`](./screens/preview.html) | High-fidelity specifications for all 9 screens + offline interactive HTML/CSS/SVG preview with Light/Dark mode toggle. |
| **Logo Concepts** | [`logos/concepts.md`](./logos/concepts.md)<br>[`logos/concept-1-aperture-page.svg`](./logos/concept-1-aperture-page.svg) (`concept-1.png`)<br>[`logos/concept-2-folded-prism.svg`](./logos/concept-2-folded-prism.svg) (`concept-2.png`)<br>[`logos/concept-3-corner-brackets.svg`](./logos/concept-3-corner-brackets.svg) (`concept-3.png`) | Three distinct brand mark concepts (`Aperture Page`, `Folded Prism`, `Corner Brackets`) with selection rationale. **Concept 1 (Aperture Page)** is the primary mark. |
| **App Icons** | [`icons/ic_launcher_master.svg`](./icons/ic_launcher_master.svg)<br>[`icons/ic_launcher_1024.png`](./icons/ic_launcher_1024.png)<br>`icons/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png`<br>`icons/adaptive/ic_launcher_{foreground,background}.{svg,png}` | Master `1024×1024` store icon, Android mipmap icons (`48, 72, 96, 144, 192 px`), and `432×432` adaptive foreground/background layers adhering to Android's `66dp` safe zone. |
