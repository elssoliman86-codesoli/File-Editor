# Known limitations

1. This is a functional **0.1.0 evaluation build**, not the complete nine-phase Master Prompt or a Word/Acrobat replacement.
2. DOCX editing is partial. `word/document.xml` is regenerated for supported paragraphs; unsupported main-document content may change despite unrelated package parts being preserved. Tables, floating objects, fields, comments, Track Changes, footnotes, SmartArt, OMML, headers/footers and exact Word pagination need review or are not editable.
3. PDF features are viewing/search/selection and page assembly. Original content-stream editing, annotations, form filling, signatures, redaction, encryption and compression are not advertised.
4. OCR, camera scanning, Arabic spellchecking and PDF-to-DOCX conversion are not implemented.
5. Import is capped at 64 MB. A Rope/Piece Table, memory-mapped large files and 1000-page performance budgets have not been validated.
6. Physical-device checks are required for IME variants, SAF cloud providers, print services, process death, RTL visuals and Android 7–16 compatibility.
7. Microsoft Word, Google Docs, LibreOffice, Acrobat, qpdf and veraPDF checks must not be marked passed without their actual logs.
8. APKs produced by the default CI workflow are debug-signed evaluation artifacts. AAB and production signing require an owner-provided private key and a release decision.
9. The only network features are the optional **AI Generator** (your own OpenAI-compatible endpoint), Wikipedia research and Wikimedia Commons photos used by it. The main manifest therefore requests INTERNET and allows cleartext HTTP so a model on your own LAN/localhost works; nothing is contacted until you configure a model and press Create.
10. Recovery stores snapshots, not a complete operation-level WAL/version history.
11. `packages/arabic_text` and `packages/document_core` have no tests yet; CI reports a warning for each instead of failing. Only `docx_engine` (4 tests), `txt_engine` (10) and the app (1 smoke test) are covered.
12. The app module still applies the Kotlin Gradle Plugin. Flutter 3.50 prints a warning that this will fail in a future release; migrating to AGP built-in Kotlin means dropping `org.jetbrains.kotlin.android` and `android.builtInKotlin=false`, and needs its own verification.
13. With file_picker 13 the picker returns a private cache copy. Only a `content://` URI is recorded as a document's source, so a picked file is not written back to its original location.

## Word tables and PDF editing (v0.2.0)

- Tables are stored in the document as one block and written to DOCX as real
  Word tables (cell colours, bold, alignment, header row, formulas computed and
  saved as values). Merged cells, borders styles and column widths are not
  editable yet; tables from other DOCX files keep text and shading only.
- A page break is a real DOCX page break. Headers/footers and page numbers are
  not editable.
- PDF editing flattens only the pages that carry marks (text/shapes/ink become
  part of the page image, so those pages lose selectable text). Pages without
  marks are copied untouched. Added blank pages keep the neighbouring page size.
- New PDFs are created blank with the chosen paper size; typed text is part of
  the page image after saving, not live text.
- The app has one package id (`com.elssoliman.midad`) and one signing key for
  debug and release builds, so installing any build updates the same app.
  An older copy installed with the former `.debug` id must be uninstalled once.

## AI Generator (v0.2.0)

- Works with any OpenAI-compatible server (`/models`, `/chat/completions`, streaming optional). The Base URL, API key and main model are stored in the app's private preferences on the device (not encrypted at rest) and are sent only to the Base URL you enter.
- The model runs as a background worker under strict prompts and never chats. It plans the document, asks all missing facts **once**, then writes block by block (headings, paragraphs, tables, boxes, diagrams, photos, slides). Quality depends on the model you choose; very small models may ignore the format, in which case the run fails with a clear message instead of producing a broken file.
- Totals in invoices are computed by the app from formulas, never by the model.
- Research is limited to Wikipedia intro extracts; there is no general web search. Photos come from a direct link the model supplies or a Wikimedia Commons search and are skipped silently when nothing suitable is found. Image licences are not checked or credited automatically.
- "Sheet" produces a Word file made of tables with formulas (the app has no separate spreadsheet editor). Presentations are produced as PDF slides (landscape) or as pages of a Word file; there is no .pptx output.
- The live view is a preview of the generated blocks; the saved Word/PDF/Markdown/TXT is rendered from the same blocks and can then be opened in the normal editors.

## AI assistant, grouped files and web chat helper (v0.2.0)

- The assistant reads the text of Word, PDF (selectable text only), TXT and Markdown files, up to about 28,000 characters; a longer file is cut and the result says so. Scanned PDFs and images are refused.
- The result is regenerated from scratch (same file type) and does not keep the original's exact layout, fonts or images. The original is never modified.
- Files made by the AI are stored with a parent id and a label and shown in one expandable card with the original. Ordinary files and manual edits are not grouped. Removing the original leaves the derived files as normal entries.
- A chat edit of a generated document ("Edit" on the result screen) keeps the first version and adds one derived "تعديل" file; further edits replace that derived file.
- The **web chat helper** drives the chat site's normal page inside an Android WebView: it types the question and reads the reply. It was written against the common page structure of ChatGPT-, Claude- and Gemini-style sites and could not be verified against the live sites from the build environment, so use "Test" in the sign-in screen. Sites change their pages, may show captchas or limits, and some (for example "Continue with Google") refuse sign-in inside embedded views; use e-mail/password sign-in there. Automating a consumer chat site may be restricted by that site's terms; use is the account owner's responsibility. When the helper fails the main model continues alone.
