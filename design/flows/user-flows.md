# ScanIt User Flows (R1 Complete Coverage)

Visual diagram: [`user-flows.svg`](./user-flows.svg)

---

## Flow 1: App Launch & Library Hub (R1.8, R1.10)
1. **Cold Start (`< 2.0 s`):** App initializes theme/settings from `SharedPreferences` and opens **Library** immediately; database & OCR initialization defer until after first frame.
2. **Offline Guarantee (R1.10):** Zero login, onboarding wall, ads, or network requests. User lands directly on their local document library.
3. **Library Actions (R1.8):**
   - **Folders:** Create, rename, color-tag, or delete folders (`Documents` cascade-safe: moving docs to root or deleting folder keeps docs safe with `folder_id = NULL`).
   - **Search:** Instant offline search across document titles **and** `ocrTextCache` (supports English and Urdu normalized queries).
   - **Sort:** Updated date (newest/oldest), Created date, Title (A–Z), Size, Page count.
   - **Document Actions:** Tap -> **Document Reader**; Overflow (`⋮`) -> Rename, Move to Folder, Edit Pages, Run OCR, Export (PDF/DOCX), Share via OS sheet, Delete (with confirmation & vault cleanup).

---

## Flow 2: Camera Auto-Scan & Multi-Page Batch Capture (R1.1)
1. User taps **Scan FAB** from Library -> requests `CAMERA` runtime permission if not yet granted (rationale dialog -> Settings shortcut if permanently denied).
2. **Camera Lifecycle:** `CameraController` initializes lazily on `/scanner`. Live preview runs `ImageStream` (`Y` luma plane) throttled to `<= 4 fps` with drop-if-busy into background `Isolate` edge detector.
3. **Auto Edge Overlay:** Smooth animated teal quadrilateral tracks detected document corners; user can toggle `Auto` / `Manual` edge lock or `Flash (Off/Auto/Torch)`.
4. **Capture:**
   - **Single / Multi-Page Batch:** User taps `72dp` Shutter -> raw image captured (`originalRelPath`), thumbnail added to **Batch Review Strip** at bottom-end with live page counter badge (`1, 2, 3...`).
   - **Inactivity Watchdog (`90 s`):** If idle for 90s (or app backgrounded/route left), hardware camera releases immediately (`disposeCamera()`) and displays `"Tap to resume camera"`.
5. **Proceed:** User taps Batch Stack (`"Done (N)"`) -> transitions directly to **Crop & Perspective Correction** (or skips straight to **Enhance** if auto-crop satisfied).

---

## Flow 3: Gallery & Local PDF Import (R1.2)
1. User taps **Import** icon (in Library top bar or Scanner bottom-start):
   - **Gallery Images (`image_picker`):** Multi-select 1..N images -> creates a new `ScanDocument` (`sourceType: importedImage`) -> routes to **Crop / Enhance** pipeline.
   - **Local PDF / Files (`file_picker`):** Pick `.pdf` via Android SAF -> copies PDF safely into `vault/docs/<id>/` -> reads `pageCount` and renders **only Page 0 thumbnail lazily** (`sourceType: importedPdf`) -> opens directly in **Document Reader** or **Document Editor**.

---

## Flow 4: Crop, Perspective Correction & Image Enhancement (R1.3)
1. **Crop & Perspective Screen:**
   - Displays raw image with 4 draggable `48dp`-hit-target corner handles + `96dp` loupe magnifier.
   - Quick actions: `Auto Detect`, `Full Frame`, `Rotate 90°`.
   - Confirm -> runs 8-DOF perspective homography warp inside background `Isolate`.
2. **Enhance & Filters Screen:**
   - **Filter Presets:** `Original`, `B&W` (adaptive Sauvola threshold), `Grayscale`, `Color` (vivid white-balance + contrast), `Magic` (paper whitening + crisp ink).
   - **Adjustments:** `Brightness (-1..+1)`, `Contrast (0.5..2.0)`, `Fine Deskew (-15°..+15°)` + `Auto Deskew` toggle, `Shadow Removal` toggle, `Rotate 90°`.
   - **Batch Apply:** `"Apply to All Pages"` option updates enhancement parameters across every page in the batch.
   - **Non-Destructive Storage:** Raw `originalRelPath` remains untouched; processed JPEG + 300px thumbnail regenerate atomically in `Isolate`.

---

## Flow 5: Offline English & Urdu OCR (R1.5)
1. User taps **OCR** from Enhance, Document Editor, or Document Reader.
2. Selects OCR language: `English (eng)`, `Urdu (urd)`, or `English + Urdu (eng+urd)`.
3. **Lazy Native Init:** On first OCR request, `TesseractOcrChannel` copies `eng.traineddata` & `urd.traineddata` (~5.45 MB) to app files dir and initializes Tesseract on `Dispatchers.IO`.
4. **Result View (`OCR Editor`):**
   - Displays recognized text in an editable field (with `Noto Naskh Arabic` + automatic RTL paragraph alignment for Urdu) and overlays interactive word confidence boxes (`OcrWordBox`).
   - User can edit/correct text, **Copy All**, **Save to Document Index** (updates `ocrTextCache` for instant library search), or proceed directly to **Export Searchable PDF / DOCX**.

---

## Flow 6: Export to Searchable PDF & Word `.docx` (R1.4)
1. User taps **Export / Share** from Reader, Editor, or Library overflow.
2. **Export Sheet Options:**
   - **Format:** `PDF (Standard)`, `Searchable PDF (with invisible EN/UR OCR layer)`, or `Word (.docx)` (embedded page scans + editable `<w:bidi/>` Urdu/EN paragraphs).
   - **Quality:** `Low`, `Medium`, `High`, `Original`.
   - **Optional Watermark:** Toggle configured watermark text/opacity/angle.
3. Heavy PDF/OOXML assembly runs inside background `Isolate` -> progress indicator -> saves to vault / opens Android **Share Sheet** (`share_plus`) or **Save to Downloads** (SAF).

---

## Flow 7: Document Editing, Annotations, Signatures & PDF Ops (R1.6)
1. **Page Management:** Reorder pages via drag-and-drop grid, rotate individual pages (`90°`), delete selected pages, append more pages via Camera or Gallery.
2. **PDF Merge & Split:**
   - **Merge:** Multi-select PDFs/documents from Library -> reorder docs -> merge into new PDF via `PdfManipulationService` (`pdf_document` in `Isolate`).
   - **Split:** Enter page ranges (`e.g., 1-3, 4-6`) or split every N pages -> writes separate PDFs into chosen folder.
3. **Annotations & Signatures:**
   - Tools: `Highlight`, `Freehand Ink`, `Text Box` (supports LTR & RTL Urdu), `Shapes` (Rect/Arrow), `Signature`, `Watermark`.
   - **Signature Pad:** Draw signature with smooth stroke pressure/width + color (`Black`, `Blue`, `Teal`), save reusable `SignatureAsset` locally, place & resize on any page.
   - Changes persist non-destructively in `annotationsJson` for scans or flatten cleanly into exported/edited PDFs.

---

## Flow 8: Document Reader (R1.7)
1. Opens `importedPdf` (via `PdfxPageRenderer`) or `scan`/`importedImage` (via cached `processedRelPath`).
2. **Navigation & Zoom:** Pinch-to-zoom (`1.0x – 5.0x`), double-tap zoom toggle, `+ / -` accessible zoom controls, horizontal/vertical page swipe, bottom page scrubber (`Page 3 of 12`).
3. **In-Document Search:** Search bar normalizes English case and Urdu/BiDi presentation forms -> lists match count (`2 / 7`), prev/next jump buttons, and renders exact yellow/orange word highlight boxes transformed to viewport coordinates.

---

## Flow 9: Settings & Storage Management (R1.9, R1.10)
1. **Appearance & Language:** Theme (`System`, `Light`, `Dark`), App Language (`English`, `Urdu (اردو RTL)`).
2. **Scan Defaults:** Default Quality (`Low`, `Medium`, `High`, `Original`), Default OCR Language (`eng`, `urd`, `eng+urd`), `Auto Edge Detection` toggle, `Save to Gallery` toggle (off by default for privacy).
3. **Storage Management:** Displays live breakdown (`Original Scans`, `Processed Cache`, `Exported PDFs/DOCX`, `OCR Data`), plus one-tap **Clear Temporary Cache** (reclaimable cache without deleting documents) and **Offline Privacy Verification Card**.
