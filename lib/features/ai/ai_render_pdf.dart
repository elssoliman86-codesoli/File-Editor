import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import '../document_editor/table/table_model.dart';
import 'ai_blocks.dart';
import 'ai_theme.dart';

/// The bytes of a built PDF and how many pages it has.
class AiPdfResult {
  const AiPdfResult(this.bytes, this.pages);
  final Uint8List bytes;
  final int pages;
}

/// Renders generated blocks to a real, vector PDF (selectable Arabic text,
/// tables, photos, diagrams, logos). The look comes from the document's theme:
/// headings, cover, callouts and tables differ from one theme to the next.
class AiPdf {
  const AiPdf._();

  /// Why the last decorated build fell back to the plain one (null when it
  /// did not); kept for diagnosis and tests.
  static String? lastError;

  static const _pageWidth = 595.28;
  static const _pageHeight = 841.89;

  static Future<Uint8List> build(
    List<AiBlock> blocks,
    AiStyle style, {
    double density = 1.0,
  }) async => (await buildWithPages(blocks, style, density: density)).bytes;

  /// Builds the PDF and reports its page count. [density] below 1 packs the
  /// text tighter, above 1 spreads it out; it is how a document is fitted to
  /// the requested number of pages.
  static Future<AiPdfResult> buildWithPages(
    List<AiBlock> blocks,
    AiStyle style, {
    double density = 1.0,
  }) async {
    lastError = null;
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Tajawal-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Tajawal-Bold.ttf'),
    );
    try {
      return await _assemble(
        blocks,
        style,
        regular,
        bold,
        density,
        safe: false,
      );
    } on Object catch (e, stack) {
      // A widget that cannot fit a page must not lose the whole document:
      // retry with plain, undecorated blocks and no pictures.
      lastError = '$e\n${stack.toString().split('\n').take(10).join('\n')}';
      return _assemble(blocks, style, regular, bold, density, safe: true);
    }
  }

  static Future<AiPdfResult> _assemble(
    List<AiBlock> blocks,
    AiStyle style,
    pw.Font regular,
    pw.Font bold,
    double density, {
    required bool safe,
  }) async {
    final theme = pw.ThemeData.withFont(base: regular, bold: bold);
    final info = AiDocumentInfo.of(blocks, fallback: style);
    final direction = style.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final document = pw.Document(
      compress: true,
      theme: theme,
      title: info.title,
      creator: 'Midad',
    );
    final c = _Ctx(style, direction, info.title, density.clamp(0.7, 1.4), safe);

    var flow = <AiBlock>[];
    LogoBlock? pendingLogo;
    int pagesNow() => document.document.pdfPageList.pages.length;

    void flush() {
      if (flow.isEmpty) return;
      final items = flow;
      flow = <AiBlock>[];
      final widgets = _flowWidgets(items, c);
      if (widgets.isEmpty) return;
      document.addPage(_flowPage(widgets, c));
    }

    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (block is MetaBlock) continue;
      if (block is LogoBlock && c.logoNext(blocks, i)) {
        pendingLogo = block;
        continue;
      }
      if (block is CoverBlock) {
        flush();
        document.addPage(_coverPage(block, pendingLogo, c));
        pendingLogo = null;
      } else if (block is SlideBlock) {
        flush();
        document.addPage(_slidePage(block, c, pagesNow() + 1));
      } else {
        flow.add(block);
      }
    }
    flush();
    if (pagesNow() == 0) {
      document.addPage(pw.Page(build: (_) => pw.SizedBox()));
    }
    final pages = pagesNow();
    return AiPdfResult(await document.save(), pages);
  }

  // --------------------------------------------------------------- cover ----

  static pw.Widget _logoRow(LogoBlock? logo, _Ctx c, {double height = 74}) {
    if (logo == null || logo.images.isEmpty) return pw.SizedBox();
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.center,
      children: [
        for (final bytes in logo.images)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 14),
            child: pw.SizedBox(
              height: height,
              child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
            ),
          ),
      ],
    );
  }

  static List<CoverLine> _titleLines(CoverBlock cover) {
    final big = cover.lines.where((l) => l.size >= 22).toList();
    return big.isEmpty ? [cover.lines.first] : big;
  }

  static List<CoverLine> _infoLines(CoverBlock cover) {
    final titles = _titleLines(cover);
    return [
      for (final l in cover.lines)
        if (!titles.contains(l)) l,
    ];
  }

  static pw.Widget _lines(
    List<CoverLine> lines,
    _Ctx c, {
    required pdf.PdfColor color,
    pdf.PdfColor? boldColor,
    double scale = 1,
    double gap = 12,
  }) => pw.Column(
    mainAxisSize: pw.MainAxisSize.min,
    children: [
      for (final line in lines) ...[
        pw.Text(
          line.text,
          textAlign: pw.TextAlign.center,
          textDirection: c.direction,
          style: pw.TextStyle(
            fontSize: (line.size * scale).clamp(11, 44).toDouble(),
            fontWeight: line.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: line.bold ? (boldColor ?? color) : color,
            height: 1.35,
          ),
        ),
        pw.SizedBox(height: gap),
      ],
    ],
  );

  static pw.Page _coverPage(CoverBlock cover, LogoBlock? logo, _Ctx c) {
    final titles = _titleLines(cover);
    final info = _infoLines(cover);
    final white = pdf.PdfColors.white;
    pw.Widget whiteLogos() => logo == null || logo.images.isEmpty
        ? pw.SizedBox()
        : pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 10,
            ),
            decoration: pw.BoxDecoration(
              color: white,
              borderRadius: pw.BorderRadius.circular(12),
            ),
            child: _logoRow(logo, c, height: 66),
          );

    pw.Widget body;
    if (c.plain) {
      body = pw.Center(
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 56),
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              _logoRow(logo, c),
              if (logo != null && logo.images.isNotEmpty)
                pw.SizedBox(height: 26),
              _lines(titles, c, color: pdf.PdfColors.black, gap: 14),
              pw.SizedBox(height: 26),
              _lines(info, c, color: pdf.PdfColors.grey900, gap: 10),
            ],
          ),
        ),
      );
      return pw.Page(
        pageFormat: pdf.PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        textDirection: c.direction,
        build: (_) => body,
      );
    }
    switch (c.style.theme.cover) {
      case AiCoverLook.centered:
        body = pw.Stack(
          children: [
            pw.Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: pw.Container(height: 10, color: c.main),
            ),
            pw.Positioned(
              top: 10,
              left: 0,
              right: 0,
              child: pw.Container(height: 3, color: c.second),
            ),
            pw.Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: pw.Container(height: 10, color: c.main),
            ),
            pw.Center(
              child: pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 56),
                child: pw.Column(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    _logoRow(logo, c),
                    if (logo != null && logo.images.isNotEmpty)
                      pw.SizedBox(height: 26),
                    _lines(titles, c, color: c.main, gap: 14),
                    pw.Container(width: 120, height: 3, color: c.second),
                    pw.SizedBox(height: 22),
                    _lines(info, c, color: pdf.PdfColors.grey900, gap: 10),
                  ],
                ),
              ),
            ),
          ],
        );
      case AiCoverLook.band:
        body = pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              color: c.main,
              height: 330,
              padding: const pw.EdgeInsets.symmetric(horizontal: 48),
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  whiteLogos(),
                  if (logo != null && logo.images.isNotEmpty)
                    pw.SizedBox(height: 22),
                  _lines(titles, c, color: white, gap: 12),
                ],
              ),
            ),
            pw.Container(height: 8, color: c.second),
            pw.Expanded(
              child: pw.Center(
                child: pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 56),
                  child: _lines(
                    info,
                    c,
                    color: pdf.PdfColors.grey900,
                    boldColor: c.main,
                    gap: 12,
                  ),
                ),
              ),
            ),
            pw.Container(height: 6, color: c.main),
          ],
        );
      case AiCoverLook.side:
        final ribbon = pw.Row(
          children: [
            pw.Container(width: 84, color: c.main),
            pw.Container(width: 7, color: c.second),
          ],
        );
        body = pw.Stack(
          children: [
            pw.Positioned(
              top: 0,
              bottom: 0,
              left: c.style.rtl ? null : 0,
              right: c.style.rtl ? 0 : null,
              child: pw.SizedBox(width: 91, height: _pageHeight, child: ribbon),
            ),
            pw.Center(
              child: pw.Padding(
                padding: pw.EdgeInsets.fromLTRB(
                  c.style.rtl ? 56 : 150,
                  0,
                  c.style.rtl ? 150 : 56,
                  0,
                ),
                child: pw.Column(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    _logoRow(logo, c),
                    if (logo != null && logo.images.isNotEmpty)
                      pw.SizedBox(height: 24),
                    _lines(titles, c, color: c.main, gap: 14),
                    pw.Container(width: 90, height: 4, color: c.second),
                    pw.SizedBox(height: 22),
                    _lines(info, c, color: pdf.PdfColors.grey900, gap: 10),
                  ],
                ),
              ),
            ),
          ],
        );
      case AiCoverLook.framed:
        body = pw.Padding(
          padding: const pw.EdgeInsets.all(30),
          child: pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: c.main, width: 3),
            ),
            padding: const pw.EdgeInsets.all(7),
            child: pw.Container(
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: c.second, width: 0.9),
              ),
              child: pw.Center(
                child: pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 44),
                  child: pw.Column(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      _logoRow(logo, c),
                      if (logo != null && logo.images.isNotEmpty)
                        pw.SizedBox(height: 28),
                      _lines(titles, c, color: c.main, gap: 14),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.center,
                        children: [
                          pw.Container(width: 50, height: 1.4, color: c.second),
                          pw.SizedBox(width: 8),
                          pw.Container(
                            width: 8,
                            height: 8,
                            decoration: pw.BoxDecoration(
                              color: c.second,
                              shape: pw.BoxShape.circle,
                            ),
                          ),
                          pw.SizedBox(width: 8),
                          pw.Container(width: 50, height: 1.4, color: c.second),
                        ],
                      ),
                      pw.SizedBox(height: 24),
                      _lines(info, c, color: pdf.PdfColors.grey900, gap: 10),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      case AiCoverLook.split:
        body = pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Expanded(
              flex: 11,
              child: pw.Container(
                color: c.main,
                padding: const pw.EdgeInsets.symmetric(horizontal: 52),
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.end,
                  children: [
                    whiteLogos(),
                    if (logo != null && logo.images.isNotEmpty)
                      pw.SizedBox(height: 26),
                    _lines(titles, c, color: white, gap: 12),
                    pw.SizedBox(height: 34),
                  ],
                ),
              ),
            ),
            pw.Container(height: 12, color: c.second),
            pw.Expanded(
              flex: 9,
              child: pw.Center(
                child: pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 56),
                  child: _lines(
                    info,
                    c,
                    color: pdf.PdfColors.grey900,
                    boldColor: c.main,
                    gap: 12,
                  ),
                ),
              ),
            ),
          ],
        );
    }
    if (c.sheet) {
      // The framed cover draws its own red/blue frame; only the tint is added.
      body = pw.Container(color: _Ctx.paper, child: body);
    }
    return pw.Page(
      pageFormat: pdf.PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      textDirection: c.direction,
      build: (_) => body,
    );
  }

  // --------------------------------------------------------------- slide ----

  static pw.Page _slidePage(SlideBlock slide, _Ctx c, int number) => pw.Page(
    pageFormat: pdf.PdfPageFormat.a4.landscape,
    margin: pw.EdgeInsets.zero,
    textDirection: c.direction,
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Container(
          color: c.main,
          padding: const pw.EdgeInsets.symmetric(horizontal: 40, vertical: 26),
          child: pw.Text(
            slide.title,
            textDirection: c.direction,
            style: pw.TextStyle(
              fontSize: 30,
              fontWeight: pw.FontWeight.bold,
              color: pdf.PdfColors.white,
            ),
          ),
        ),
        pw.Container(height: 6, color: c.second),
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(48, 32, 48, 24),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                for (final bullet in slide.bullets)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(bottom: 14),
                    child: _bullet(bullet, c, size: 21),
                  ),
              ],
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.fromLTRB(40, 0, 40, 14),
          child: pw.Align(
            alignment: pw.Alignment.center,
            child: pw.Text(
              '$number',
              style: pw.TextStyle(fontSize: 11, color: c.second),
            ),
          ),
        ),
      ],
    ),
  );

  // ---------------------------------------------------------------- flow ----

  /// The tinted page of a study sheet with its striped red/blue frame.
  static pw.Widget _sheetBackground(_Ctx c) => pw.FullPage(
    ignoreMargins: true,
    child: pw.Container(
      color: _Ctx.paper,
      padding: const pw.EdgeInsets.all(15),
      child: pw.Container(
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: c.main, width: 3.2),
        ),
        padding: const pw.EdgeInsets.all(3.5),
        child: pw.Container(
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: c.second, width: 1.3),
          ),
        ),
      ),
    ),
  );

  static pw.Widget _footer(pw.Context context, _Ctx c) {
    // pageNumber already counts the cover pages that come before.
    final number = '${context.pageNumber}';
    if (c.plain) {
      return pw.Padding(
        padding: const pw.EdgeInsets.only(top: 8),
        child: pw.Center(
          child: pw.Text(
            number,
            style: pw.TextStyle(fontSize: 10, color: pdf.PdfColors.grey700),
          ),
        ),
      );
    }
    if (c.sheet) {
      return pw.Padding(
        padding: const pw.EdgeInsets.only(top: 6),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.center,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Container(width: 46, height: 1.6, color: c.main),
            pw.SizedBox(width: 6),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 11,
                vertical: 2.5,
              ),
              decoration: pw.BoxDecoration(
                color: pdf.PdfColors.white,
                border: pw.Border.all(color: c.main, width: 1.4),
                borderRadius: pw.BorderRadius.circular(10),
              ),
              child: pw.Text(
                number,
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                  color: c.main,
                ),
              ),
            ),
            pw.SizedBox(width: 6),
            pw.Container(width: 46, height: 1.6, color: c.main),
          ],
        ),
      );
    }
    return pw.Padding(
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        children: [
          pw.Container(width: 18, height: 1, color: c.second),
          pw.SizedBox(width: 6),
          pw.Text(number, style: pw.TextStyle(fontSize: 9.5, color: c.main)),
          pw.SizedBox(width: 6),
          pw.Container(width: 18, height: 1, color: c.second),
        ],
      ),
    );
  }

  static pw.Page _flowPage(List<pw.Widget> widgets, _Ctx c) {
    // A framed sheet needs more room around the text.
    final margin = (c.sheet ? 58 : 48) * c.scaleMargin;
    final insets = pw.EdgeInsets.fromLTRB(
      margin,
      margin * (c.sheet ? 0.9 : 0.95),
      margin,
      margin * (c.sheet ? 0.95 : 1.05),
    );
    final header = c.style.theme.header && !c.plain && !c.sheet
        ? (pw.Context context) => pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 5),
            margin: const pw.EdgeInsets.only(bottom: 12),
            decoration: pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: c.second, width: 1.1),
              ),
            ),
            child: pw.Align(
              alignment: pw.Alignment.centerLeft,
              child: pw.Text(
                c.title,
                textDirection: c.direction,
                style: pw.TextStyle(fontSize: 9, color: c.mutedText),
              ),
            ),
          )
        : null;
    if (c.sheet) {
      return pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: pdf.PdfPageFormat.a4,
          margin: insets,
          textDirection: c.direction,
          buildBackground: (context) => _sheetBackground(c),
        ),
        // The default of 20 pages would reject any longer document.
        maxPages: 1000,
        footer: (context) => _footer(context, c),
        build: (_) => widgets,
      );
    }
    return pw.MultiPage(
      pageFormat: pdf.PdfPageFormat.a4,
      margin: insets,
      textDirection: c.direction,
      maxPages: 1000,
      header: header,
      footer: (context) => _footer(context, c),
      build: (_) => widgets,
    );
  }

  /// The widgets of a run of blocks. Page breaks become [pw.NewPage]; a
  /// break at the start, the end or doubled never produces an empty page.
  static List<pw.Widget> _flowWidgets(List<AiBlock> blocks, _Ctx c) {
    final parts = <Object?>[]; // null = page break
    var i = 0;
    while (i < blocks.length) {
      final block = blocks[i];
      if (block is PageBreakBlock) {
        if (parts.isNotEmpty && parts.last != null) parts.add(null);
        i++;
        continue;
      }
      // Two small pictures in a row sit side by side.
      if (block is ImageBlock && !c.safe && block.bytes != null) {
        final next = i + 1 < blocks.length ? blocks[i + 1] : null;
        if (next is ImageBlock &&
            next.bytes != null &&
            block.widthFraction <= 0.6 &&
            next.widthFraction <= 0.6) {
          parts.add(_pair(block, next, c));
          i += 2;
          continue;
        }
      }
      final widgets = _widgets(block, c);
      if (widgets.isNotEmpty) parts.add(widgets);
      i++;
    }
    while (parts.isNotEmpty && parts.last == null) {
      parts.removeLast();
    }
    final out = <pw.Widget>[];
    for (final part in parts) {
      if (part == null) {
        out.add(pw.NewPage());
      } else if (part is List<pw.Widget>) {
        out.addAll(part);
      } else if (part is pw.Widget) {
        out.add(part);
      }
    }
    return out;
  }

  static pw.TextAlign _align(String align, _Ctx c) => switch (align) {
    'center' => pw.TextAlign.center,
    'justify' => pw.TextAlign.justify,
    _ => c.style.rtl ? pw.TextAlign.right : pw.TextAlign.left,
  };

  static pw.RichText _rich(
    String text,
    _Ctx c, {
    double size = 13,
    pw.TextAlign? align,
    pdf.PdfColor? color,
    bool bold = false,
    pdf.PdfColor? boldColor,
  }) => pw.RichText(
    textDirection: c.direction,
    textAlign: align ?? _align('', c),
    text: pw.TextSpan(
      style: pw.TextStyle(
        fontSize: size * c.density,
        height: 1.55,
        color: color ?? pdf.PdfColors.grey900,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
      children: [
        for (final run in parseInline(text))
          pw.TextSpan(
            text: run.text,
            style: pw.TextStyle(
              fontWeight: run.bold ? pw.FontWeight.bold : null,
              fontStyle: run.italic ? pw.FontStyle.italic : null,
              color: run.bold && c.style.colors && color == null
                  ? (c.sheet ? c.nextTerm() : (boldColor ?? c.main))
                  : null,
              background: run.mark && !c.plain
                  ? pw.BoxDecoration(color: c.mark)
                  : null,
            ),
          ),
      ],
    ),
  );

  static pw.Widget _bullet(
    String text,
    _Ctx c, {
    String marker = '',
    double size = 13,
  }) => pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.SizedBox(
        width: marker.isEmpty ? 16 : 22,
        child: marker.isEmpty
            // Align loosens the tight width of the marker column, otherwise
            // the little shape is stretched to fill it.
            ? pw.Align(
                alignment: c.style.rtl
                    ? pw.Alignment.topRight
                    : pw.Alignment.topLeft,
                child: pw.Padding(
                  padding: pw.EdgeInsets.only(top: size * c.density * 0.6),
                  child: c.sheet
                      // A diamond, drawn rather than typed so it never depends
                      // on the font.
                      ? pw.Transform.rotate(
                          angle: 0.785398,
                          child: pw.Container(
                            width: 6,
                            height: 6,
                            color: c.main,
                          ),
                        )
                      : pw.Container(
                          width: 5.5,
                          height: 5.5,
                          decoration: pw.BoxDecoration(
                            color: c.plain ? pdf.PdfColors.grey800 : c.second,
                            shape: c.style.theme.box == AiBoxLook.outline
                                ? pw.BoxShape.rectangle
                                : pw.BoxShape.circle,
                          ),
                        ),
                ),
              )
            : pw.Text(
                marker,
                textDirection: c.direction,
                style: pw.TextStyle(
                  fontSize: size * c.density,
                  color: c.main,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
      ),
      pw.Expanded(child: _rich(text, c, size: size)),
    ],
  );

  // ------------------------------------------------------------ headings ----

  static pw.Widget _heading(HeadingBlock block, _Ctx c) {
    final d = c.density;
    final custom = c.style.colors && block.color != null
        ? pdf.PdfColor.fromHex(block.color!)
        : null;
    if (c.plain && block.level > 1) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(top: 5 * d, bottom: 4 * d),
        child: _rich(
          block.text,
          c,
          size: block.level == 2 ? 16.5 : 14.5,
          bold: true,
        ),
      );
    }
    if (c.sheet && block.level == 2) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(top: 7 * d, bottom: 6 * d),
        child: pw.Row(
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 4,
              ),
              decoration: pw.BoxDecoration(
                color: c.main,
                borderRadius: pw.BorderRadius.circular(10),
              ),
              child: _rich(
                block.text,
                c,
                size: 15.5,
                bold: true,
                color: pdf.PdfColors.white,
              ),
            ),
          ],
        ),
      );
    }
    if (c.sheet && block.level == 3) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(top: 4 * d, bottom: 4 * d),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Transform.rotate(
              angle: 0.785398,
              alignment: pw.Alignment.center,
              child: pw.Container(width: 7, height: 7, color: c.second),
            ),
            pw.SizedBox(width: 9),
            pw.Expanded(
              child: _rich(
                block.text,
                c,
                size: 14.5,
                bold: true,
                color: c.second,
              ),
            ),
          ],
        ),
      );
    }
    if (block.level == 3) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(top: 4 * d, bottom: 4 * d),
        child: _rich(
          block.text,
          c,
          size: 14.5,
          bold: true,
          color: custom ?? c.second,
        ),
      );
    }
    if (block.level == 2) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(top: 6 * d, bottom: 5 * d),
        child: pw.Row(
          children: [
            pw.Container(
              width: 4,
              height: 15 * d,
              color: custom ?? c.second,
              margin: const pw.EdgeInsets.only(left: 6, right: 6),
            ),
            pw.Expanded(
              child: _rich(
                block.text,
                c,
                size: 17,
                bold: true,
                color: custom ?? c.main,
              ),
            ),
          ],
        ),
      );
    }
    final color = custom ?? c.main;
    if (c.plain) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(top: 10 * d, bottom: 6 * d),
        child: _rich(block.text, c, size: 20, bold: true),
      );
    }
    if (c.sheet) return _banner(block, c);
    final text = _rich(block.text, c, size: 22, bold: true, color: color);
    pw.Border startBorder(pdf.PdfColor tone, double w) => c.style.rtl
        ? pw.Border(
            right: pw.BorderSide(color: tone, width: w),
          )
        : pw.Border(
            left: pw.BorderSide(color: tone, width: w),
          );
    final top = pw.SizedBox(height: 10 * d);
    switch (c.style.theme.heading) {
      case AiHeadingLook.underline:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            top,
            text,
            pw.SizedBox(height: 3),
            pw.Row(
              children: [
                pw.Container(width: 56, height: 3.2, color: c.second),
                pw.Expanded(child: pw.Container(height: 1, color: c.lineTint)),
              ],
            ),
            pw.SizedBox(height: 8 * d),
          ],
        );
      case AiHeadingLook.bar:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            top,
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 11,
                vertical: 3,
              ),
              decoration: pw.BoxDecoration(
                border: startBorder(c.second, 5),
                color: c.soft,
              ),
              child: text,
            ),
            pw.SizedBox(height: 8 * d),
          ],
        );
      case AiHeadingLook.band:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            top,
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              decoration: pw.BoxDecoration(
                color: custom ?? c.main,
                borderRadius: pw.BorderRadius.circular(5),
              ),
              child: _rich(
                block.text,
                c,
                size: 20,
                bold: true,
                color: pdf.PdfColors.white,
              ),
            ),
            pw.Container(
              height: 3,
              color: c.second,
              margin: const pw.EdgeInsets.only(top: 2),
            ),
            pw.SizedBox(height: 8 * d),
          ],
        );
      case AiHeadingLook.centered:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            top,
            pw.Row(
              children: [
                pw.Expanded(child: pw.Container(height: 1.2, color: c.second)),
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 12),
                  child: _rich(
                    block.text,
                    c,
                    size: 20,
                    bold: true,
                    color: color,
                    align: pw.TextAlign.center,
                  ),
                ),
                pw.Expanded(child: pw.Container(height: 1.2, color: c.second)),
              ],
            ),
            pw.SizedBox(height: 8 * d),
          ],
        );
      case AiHeadingLook.banner:
        return _banner(block, c);
      case AiHeadingLook.badge:
        final number = ++c.sections;
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            top,
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Container(
                  width: 30,
                  height: 30,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    color: c.second,
                    shape: pw.BoxShape.circle,
                  ),
                  child: pw.Text(
                    '$number',
                    style: pw.TextStyle(
                      fontSize: 14,
                      fontWeight: pw.FontWeight.bold,
                      color: pdf.PdfColors.white,
                    ),
                  ),
                ),
                pw.SizedBox(width: 10),
                pw.Expanded(child: text),
              ],
            ),
            pw.SizedBox(height: 8 * d),
          ],
        );
    }
  }

  /// Level-1 heading of the study sheet: a dark rounded banner with a gold
  /// rim and yellow text.
  static pw.Widget _banner(HeadingBlock block, _Ctx c) {
    final d = c.density;
    return pw.Padding(
      padding: pw.EdgeInsets.only(top: 10 * d, bottom: 9 * d),
      child: pw.Container(
        width: double.infinity,
        padding: pw.EdgeInsets.symmetric(horizontal: 14, vertical: 7 * d),
        decoration: pw.BoxDecoration(
          color: _Ctx.navy,
          borderRadius: pw.BorderRadius.circular(14),
          border: pw.Border.all(color: _Ctx.gold, width: 1.4),
        ),
        child: _rich(
          block.text,
          c,
          size: 19,
          bold: true,
          color: _Ctx.gold,
          align: pw.TextAlign.center,
        ),
      ),
    );
  }

  // -------------------------------------------------------------- blocks ----

  static List<pw.Widget> _widgets(AiBlock block, _Ctx c) {
    final d = c.density;
    switch (block) {
      case MetaBlock() || PageBreakBlock() || CoverBlock() || SlideBlock():
        return const [];
      case LogoBlock():
        if (block.images.isEmpty || c.safe) return const [];
        return [_logoRow(block, c, height: 58), pw.SizedBox(height: 12)];
      case HeadingBlock():
        return [_heading(block, c)];
      case ParagraphBlock():
        return [
          _rich(
            _labelled(block.text, c),
            c,
            align: _align(block.align, c),
            color: c.style.colors && block.color != null
                ? pdf.PdfColor.fromHex(block.color!)
                : null,
          ),
          pw.SizedBox(height: 7 * d),
        ];
      case ListBlock():
        return [
          for (var i = 0; i < block.items.length; i++)
            pw.Padding(
              padding: pw.EdgeInsets.only(bottom: 3.5 * d),
              child: _bullet(
                _labelled(block.items[i], c),
                c,
                marker: block.ordered ? '${i + 1}.' : '',
              ),
            ),
          pw.SizedBox(height: 6 * d),
        ];
      case TableBlock():
        return [
          _table(block.toTableData(c.style), c),
          pw.SizedBox(height: 10 * d),
        ];
      case BoxBlock():
        return [_box(block, c), pw.SizedBox(height: 10 * d)];
      case StatsBlock():
        if (c.safe) {
          return [
            for (final s in block.items)
              _rich('${s.value}  ${s.label}', c, bold: true),
          ];
        }
        return [_stats(block, c), pw.SizedBox(height: 10 * d)];
      case ImageBlock():
        final bytes = block.bytes;
        if (bytes == null || c.safe) return const [];
        return _picture(bytes, block.caption, c, block.widthFraction);
      case DiagramBlock():
        final bytes = block.bytes;
        if (bytes == null || c.safe) return const [];
        return [
          if (block.title.isNotEmpty)
            pw.Center(child: _rich(block.title, c, bold: true, color: c.main)),
          pw.SizedBox(height: 4),
          ..._picture(bytes, block.caption, c, 0.92),
        ];
      case SourcesBlock():
        return [
          pw.SizedBox(height: 6),
          _heading(HeadingBlock(1, c.style.rtl ? 'المصادر' : 'Sources'), c),
          for (var i = 0; i < block.items.length; i++)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: _bullet(block.items[i], c, marker: '${i + 1}.', size: 11),
            ),
        ];
    }
  }

  static final _label = RegExp(r'^([^:：*]{2,40})([:：])\s+(\S.*)$');

  /// On a study sheet "term: meaning" gets a highlighted term, as in printed
  /// study notes (the model is asked to bold terms, this catches the rest).
  static String _labelled(String text, _Ctx c) {
    if (!c.sheet || text.contains('**')) return text;
    final m = _label.firstMatch(text.trim());
    if (m == null) return text;
    return '**${m.group(1)!.trim()}**${m.group(2)} ${m.group(3)}';
  }

  static pw.Widget _box(BoxBlock block, _Ctx c) {
    if (c.plain && !c.safe) {
      final label = block.title.isNotEmpty
          ? block.title
          : boxKindLabel(block.kind, c.style.rtl);
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (label.isNotEmpty) _rich(label, c, bold: true, size: 13),
          _rich(block.text, c, size: 12.5),
        ],
      );
    }
    if (c.sheet) return _sheetBox(block, c);
    final tone = AiColors.tone(
      block.kind,
      colors: c.style.colors,
      accent: c.style.accent,
      accent2: c.style.accent2,
      custom: block.color,
    );
    final main = pdf.PdfColor.fromHex(tone.main);
    final soft = pdf.PdfColor.fromHex(tone.soft);
    final title = block.title.isNotEmpty
        ? block.title
        : boxKindLabel(block.kind, c.style.rtl);
    if (c.safe) {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty) _rich(title, c, bold: true, color: main),
          _rich(block.text, c, size: 12.5),
        ],
      );
    }
    final content = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) ...[
          _rich(title, c, bold: true, color: main, size: 13.5),
          pw.SizedBox(height: 2),
        ],
        _rich(block.text, c, size: 12.5),
      ],
    );
    pw.Border startBorder(double w) => c.style.rtl
        ? pw.Border(
            right: pw.BorderSide(color: main, width: w),
          )
        : pw.Border(
            left: pw.BorderSide(color: main, width: w),
          );
    switch (c.style.theme.box) {
      case AiBoxLook.bar:
        return pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(color: soft, border: startBorder(3.5)),
          child: content,
        );
      case AiBoxLook.card:
        return pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(11),
          decoration: pw.BoxDecoration(
            color: soft,
            borderRadius: pw.BorderRadius.circular(9),
          ),
          child: content,
        );
      case AiBoxLook.outline:
        return pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: main, width: 1.2),
            borderRadius: pw.BorderRadius.circular(6),
          ),
          child: content,
        );
      case AiBoxLook.tab:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            if (title.isNotEmpty)
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                color: main,
                child: _rich(
                  title,
                  c,
                  bold: true,
                  size: 13,
                  color: pdf.PdfColor.fromHex(AiColors.onColor(tone.main)),
                ),
              ),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: soft,
                border: pw.Border.all(color: main, width: 0.8),
              ),
              child: _rich(block.text, c, size: 12.5),
            ),
          ],
        );
    }
  }

  /// The red-outlined card with a dark label on top, as in the study sheets.
  static pw.Widget _sheetBox(BoxBlock block, _Ctx c) {
    final tone = AiColors.tone(
      block.kind,
      colors: true,
      accent: c.style.accent,
      accent2: c.style.accent2,
      custom: block.color,
    );
    final main = pdf.PdfColor.fromHex(tone.main);
    final title = block.title.isNotEmpty
        ? block.title
        : boxKindLabel(block.kind, c.style.rtl);
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.fromLTRB(12, 9, 12, 10),
      decoration: pw.BoxDecoration(
        color: pdf.PdfColors.white,
        border: pw.Border.all(color: main, width: 1.6),
        borderRadius: pw.BorderRadius.circular(12),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty) ...[
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 3,
              ),
              decoration: pw.BoxDecoration(
                color: pdf.PdfColors.grey900,
                borderRadius: pw.BorderRadius.circular(10),
              ),
              child: _rich(
                title,
                c,
                size: 12.5,
                bold: true,
                color: pdf.PdfColors.white,
              ),
            ),
            pw.SizedBox(height: 6),
          ],
          _rich(_labelled(block.text, c), c, size: 12.5),
        ],
      ),
    );
  }

  static pw.Widget _stats(StatsBlock block, _Ctx c) {
    if (c.plain) {
      return pw.Wrap(
        spacing: 18,
        runSpacing: 4,
        children: [
          for (final s in block.items)
            _rich('${s.value}  ${s.label}', c, bold: true, size: 12.5),
        ],
      );
    }
    final tones = [c.style.accent, c.style.accent2, '#0F766E', '#B45309'];
    // Not CrossAxisAlignment.stretch: a stretched row has no height limit
    // inside a flowing page and the whole page build would be rejected.
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < block.items.length; i++)
          pw.Expanded(
            child: pw.Container(
              constraints: const pw.BoxConstraints(minHeight: 66),
              margin: const pw.EdgeInsets.symmetric(horizontal: 4),
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 12,
              ),
              decoration: pw.BoxDecoration(
                color: c.style.colors
                    ? pdf.PdfColor.fromHex(
                        AiColors.tint(tones[i % tones.length], 0.9),
                      )
                    : c.soft,
                // A rounded box needs a uniform border (the PDF library
                // rejects anything else).
                borderRadius: pw.BorderRadius.circular(10),
                border: pw.Border.all(
                  color: pdf.PdfColor.fromHex(
                    AiColors.tint(tones[i % tones.length], 0.55),
                  ),
                  width: 1.1,
                ),
              ),
              child: pw.Column(
                mainAxisSize: pw.MainAxisSize.min,
                children: [
                  pw.Text(
                    block.items[i].value,
                    textAlign: pw.TextAlign.center,
                    textDirection: c.direction,
                    style: pw.TextStyle(
                      fontSize: 24 * c.density,
                      fontWeight: pw.FontWeight.bold,
                      color: c.style.colors
                          ? pdf.PdfColor.fromHex(tones[i % tones.length])
                          : c.main,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Container(
                    width: 28,
                    height: 3,
                    decoration: pw.BoxDecoration(
                      color: pdf.PdfColor.fromHex(tones[i % tones.length]),
                      borderRadius: pw.BorderRadius.circular(2),
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Text(
                    block.items[i].label,
                    textAlign: pw.TextAlign.center,
                    textDirection: c.direction,
                    style: pw.TextStyle(
                      fontSize: 11 * c.density,
                      color: pdf.PdfColors.grey700,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  static double get _contentWidth => _pageWidth - 96;

  static pw.Widget _frame(Uint8List bytes, double width, _Ctx c) =>
      pw.Container(
        width: width,
        decoration: pw.BoxDecoration(
          borderRadius: pw.BorderRadius.circular(7),
          border: pw.Border.all(color: c.lineTint, width: 0.8),
        ),
        child: pw.ClipRRect(
          horizontalRadius: 7,
          verticalRadius: 7,
          child: pw.ConstrainedBox(
            constraints: pw.BoxConstraints(maxHeight: 300 * c.density),
            child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
          ),
        ),
      );

  static pw.Widget _caption(String caption, _Ctx c) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 4),
    child: pw.Text(
      caption,
      textAlign: pw.TextAlign.center,
      textDirection: c.direction,
      style: pw.TextStyle(
        fontSize: 10.5,
        fontStyle: pw.FontStyle.italic,
        color: pdf.PdfColors.grey700,
      ),
    ),
  );

  static List<pw.Widget> _picture(
    Uint8List bytes,
    String caption,
    _Ctx c,
    double fraction,
  ) => [
    pw.Center(
      child: pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          _frame(bytes, _contentWidth * fraction, c),
          if (caption.isNotEmpty)
            pw.SizedBox(
              width: _contentWidth * fraction,
              child: _caption(caption, c),
            ),
        ],
      ),
    ),
    pw.SizedBox(height: 10 * c.density),
  ];

  static pw.Widget _pair(ImageBlock a, ImageBlock b, _Ctx c) {
    final width = _contentWidth * 0.48;
    pw.Widget one(ImageBlock block) => pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        _frame(block.bytes!, width, c),
        if (block.caption.isNotEmpty)
          pw.SizedBox(width: width, child: _caption(block.caption, c)),
      ],
    );
    return pw.Padding(
      padding: pw.EdgeInsets.only(bottom: 10 * c.density),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [one(a), one(b)],
      ),
    );
  }

  static pw.Widget _table(TableData data, _Ctx c) {
    final columns = data.columnCount;
    // Wider columns for longer text.
    final weights = <int, pw.TableColumnWidth>{};
    final order = [for (var i = 0; i < columns; i++) i];
    final visual = c.style.rtl ? order.reversed.toList() : order;
    for (var v = 0; v < visual.length; v++) {
      var longest = 3;
      for (final row in data.rows) {
        final len = row[visual[v]].shown.length;
        if (len > longest) longest = len;
      }
      weights[v] = pw.FlexColumnWidth(longest.clamp(3, 28).toDouble());
    }
    pw.Alignment cellAlign(String? a) => switch (a) {
      'center' => pw.Alignment.center,
      'left' => pw.Alignment.centerLeft,
      'right' => pw.Alignment.centerRight,
      _ => c.style.rtl ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
    };
    final line = pdf.PdfColor.fromHex(
      c.style.colors ? AiColors.tint(c.style.accent, 0.55) : '#CBD5E1',
    );
    final blue = pdf.PdfColor.fromHex(c.style.accent2);
    final border = c.sheet
        ? pw.TableBorder.all(color: blue, width: 1.3)
        : c.plain
        ? pw.TableBorder(
            top: pw.BorderSide(color: pdf.PdfColors.grey700, width: 0.8),
            bottom: pw.BorderSide(color: pdf.PdfColors.grey700, width: 0.8),
            horizontalInside: pw.BorderSide(
              color: pdf.PdfColors.grey400,
              width: 0.5,
            ),
          )
        : c.style.theme.gridTable
        ? pw.TableBorder.all(color: line, width: 0.7)
        : pw.TableBorder(
            top: pw.BorderSide(color: line, width: 0.7),
            bottom: pw.BorderSide(color: line, width: 0.7),
            horizontalInside: pw.BorderSide(color: line, width: 0.5),
          );
    return pw.Table(
      border: border,
      columnWidths: weights,
      children: [
        for (var r = 0; r < data.rows.length; r++)
          pw.TableRow(
            repeat: data.header && r == 0,
            children: [
              for (final index in visual)
                pw.Container(
                  alignment: cellAlign(data.rows[r][index].align),
                  color: _cellFill(data, r, index, c),
                  padding: pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 5 * c.density,
                  ),
                  child: pw.Text(
                    data.rows[r][index].shown,
                    textDirection: c.direction,
                    style: pw.TextStyle(
                      fontSize: 11.5 * c.density,
                      fontWeight:
                          data.rows[r][index].bold ||
                              (c.sheet &&
                                  (index == 0 || (data.header && r == 0)))
                          ? pw.FontWeight.bold
                          : pw.FontWeight.normal,
                      color: _cellInk(data, r, index, c),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Fill of a table cell: the study sheet colours the header and first column.
pdf.PdfColor? _cellFill(TableData data, int r, int index, _Ctx c) {
  final cell = data.rows[r][index];
  if (c.sheet) {
    if (data.header && r == 0) return _Ctx.navy;
    if (cell.background != null) return pdf.PdfColor.fromHex(cell.background!);
    if (index == 0) {
      return pdf.PdfColor.fromHex('#FFF1F2');
    }
    return pdf.PdfColors.white;
  }
  if (c.plain) return null;
  return cell.background == null
      ? null
      : pdf.PdfColor.fromHex(cell.background!);
}

/// Text colour of a table cell.
pdf.PdfColor _cellInk(TableData data, int r, int index, _Ctx c) {
  final cell = data.rows[r][index];
  if (c.sheet) {
    if (data.header && r == 0) return _Ctx.gold;
    if (index == 0) return pdf.PdfColor.fromHex(c.style.accent);
  }
  if (c.plain || cell.foreground == null) return pdf.PdfColors.grey900;
  return pdf.PdfColor.fromHex(cell.foreground!);
}

class _Ctx {
  _Ctx(this.style, this.direction, this.title, this.density, this.safe)
    : main = pdf.PdfColor.fromHex(style.main),
      second = pdf.PdfColor.fromHex(style.second),
      soft = pdf.PdfColor.fromHex(style.soft),
      lineTint = pdf.PdfColor.fromHex(
        style.colors ? AiColors.tint(style.accent, 0.6) : '#CBD5E1',
      ),
      mark = pdf.PdfColor.fromHex(
        style.colors ? AiColors.tint(style.accent2, 0.62) : '#E5E7EB',
      ),
      mutedText = pdf.PdfColors.grey600;

  final AiStyle style;
  final pw.TextDirection direction;
  final String title;
  final double density;

  /// Plain layout used when the decorated one could not be built.
  final bool safe;
  final pdf.PdfColor main;
  final pdf.PdfColor second;
  final pdf.PdfColor soft;
  final pdf.PdfColor lineTint;
  final pdf.PdfColor mark;
  final pdf.PdfColor mutedText;

  /// Counter for numbered level-1 headings.
  int sections = 0;

  /// Black and white: no frames, bands, cards or colour anywhere.
  bool get plain => !style.colors;

  /// The decorated study sheet (colour only, never in the safe fallback).
  bool get sheet => style.colors && style.theme.sheet && !safe;

  // Study-sheet palette.
  static final navy = pdf.PdfColor.fromHex('#1E1B4B');
  static final gold = pdf.PdfColor.fromHex('#FDE047');
  static final paper = pdf.PdfColor.fromHex('#FFF4E6');
  static final termColors = [
    pdf.PdfColor.fromHex('#B91C1C'),
    pdf.PdfColor.fromHex('#1D4ED8'),
    pdf.PdfColor.fromHex('#7E22CE'),
    pdf.PdfColor.fromHex('#15803D'),
    pdf.PdfColor.fromHex('#C2410C'),
  ];

  /// Rotating colour for the next highlighted term of a study sheet.
  int termIndex = 0;
  pdf.PdfColor nextTerm() => termColors[termIndex++ % termColors.length];

  double get scaleMargin => density < 1 ? 0.85 + 0.15 * density : 1;

  /// True when the logo at [index] is followed by a cover page.
  bool logoNext(List<AiBlock> blocks, int index) {
    for (var j = index + 1; j < blocks.length; j++) {
      final b = blocks[j];
      if (b is MetaBlock) continue;
      return b is CoverBlock;
    }
    return false;
  }
}
