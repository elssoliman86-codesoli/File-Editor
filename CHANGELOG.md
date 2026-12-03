# Changelog

## Unreleased

- **Choose the design yourself**: with colours on, both the AI Generator and the AI assistant show a design row (Auto, Classic, Modern, Academic, Bold, Soft, Ocean, Forest, Sunset, Study sheet).
- **AI assistant output is no longer always plain**: colours are on by default there and it has the same design row (before, it always produced a plain file).
- **"Sheet" and table requests are tables**: schedules, attendance and grade sheets, price lists and rosters are written from your data and the attached list (every row, empty cells to fill) and are never turned into a research paper; no web research and no chat research question are sent for them.
- **Study-sheet design ("study" theme)**, modelled on printed study notes: tinted page with a red/blue striped frame, dark banner headings with yellow text, red-outlined chapter boxes with a dark label, diamond bullets, key terms in rotating colours, blue-bordered tables with a coloured header and first column, page number in a badge. It is used when colours are on and the document is study material.
- **Black and white is really plain**: no frames, bands, cards, fills or coloured text — just headings, paragraphs, lists and simple tables.
- **Web chat reply capture**: reads the reply even on sites whose page structure is unknown, waits for thinking models, tolerates page reloads while signing in; the research question now carries your request word for word, the attached material and a request for picture links.
- **Fewer "try again" errors**: busy-server and dropped-connection errors are retried automatically (2, 5 and 12 seconds), and a failed planning step no longer stops the document.
- Fixed: documents containing number cards silently fell back to a plain layout; page numbers after a cover were off.
- **Designs that differ**: eight themes (classic, modern, academic, bold, soft, ocean, forest, sunset) with their own cover, heading, callout and table styles; the model picks one per document and two matching colours, so files no longer look alike.
- **Colour is more than the title**: coloured callout kinds (definition, tip, warning, example, success…), highlighted key terms, big-number cards, zebra tables, themed covers and running headers.
- **Exact page count**: the PDF is measured after rendering; missing pages are written by the model and the line density is tuned to land on the requested number, with no blank pages. Very long documents (hundreds of pages) are planned as an outline and written section by section.
- **Logos**: a famous university or company in the request gets its official logo (Wikidata/Commons) on the first page.
- **Pictures that load**: standard Wikimedia sizes, several sources (Wikipedia, Commons, Openverse), de-duplicated, sized (small, medium, large, full width) and placed side by side when they are small; a missing picture leaves no hole.
- **Better diagrams**: flow, tree, cycle, timeline and mind-map layouts in the document colours.
- **Scanned files** (photos or PDFs without text) are read by your vision model and can be used as attachments or as the source of the AI assistant.
- **Web chat helper**: shows what it is doing, waits while you sign in, checks that the message was really sent, copies the question to the clipboard when it cannot be sent automatically, and can be skipped. It also asks the chat for relevant picture links.
- Longer waits and a clearer message when a very large file cannot be finished; the part already written is kept.
- Home list: room under the last file so the floating button never covers its menu.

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
