# Changelog

## 0.2.0 — 2026-12-01

- One installable app for every supported extension (single package id).
- Word: ribbon, tables, invoices, price/item lists, coloured boxes, alignment, page breaks.
- PDF: create from scratch, add pages, type text anywhere; focus mode (double-tap hides the bars), organize pages in the menu; landscape fill-width layout.
- Markdown files open rendered.
- **AI Generator**: your own OpenAI-compatible endpoint (Base URL, key, one main model); plans the document, asks missing details once, writes live into Word/PDF/Markdown/TXT/Sheet with tables, photos, diagrams and formulas computed by the app.
- **AI assistant** in every file's menu: summarize, solve questions with answers under each one, fix, translate… The result is a new file listed under the original in a card ("أساسي : …", "ملخص : …", "حل الإجابات : …"); the original is never changed.
- Optional **web chat helper** (e.g. chatgpt.com): sign in once in the app; it researches while the main model writes the file.
- Big documents: the app waits as long as you allow (5 min – 2 h, AI settings), asks the model to carry on automatically when it is cut at its token limit, retries when the server refuses a large `max_tokens`, and keeps the part already written if the model fails half-way.
- **Attach files** to an AI request (Word, PDF, TXT, MD, CSV, JSON, HTML; up to 3): the model can edit them, continue them or reuse their ideas.
- Accent colour themes.

## 0.1.0 — 2026-11-20

- Initial offline Arabic document workspace.
- TXT editing, legacy encodings, Arabic search and Regex replacement.
- Partial OOXML/DOCX editing with package-part preservation.
- PDFium viewer, text search/extraction and page organization.
- Images-to-PDF, Arabic PDF generation, native sharing and printing.
- Local recents/favorites, recovery snapshots, templates and themes.
- SAF export with read-back SHA-256 verification.
