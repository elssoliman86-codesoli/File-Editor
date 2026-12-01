import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import '../document_editor/table/table_model.dart';
import 'ai_blocks.dart';

/// Renders generated blocks to a real, vector PDF (selectable Arabic text,
/// tables, photos, diagrams). Slides become landscape pages.
class AiPdf {
  const AiPdf._();

  static Future<Uint8List> build(List<AiBlock> blocks, AiStyle style) async {
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Tajawal-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Tajawal-Bold.ttf'),
    );
    final theme = pw.ThemeData.withFont(base: regular, bold: bold);
    final info = AiDocumentInfo.of(blocks, fallback: style);
    final direction = style.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final accent = pdf.PdfColor.fromHex(
      style.colors ? style.accent : '#111827',
    );
    final soft = pdf.PdfColor.fromHex(style.colors ? '#EAF1FF' : '#F1F5F9');
    final document = pw.Document(
      compress: true,
      theme: theme,
      title: info.title,
      creator: 'Midad',
    );
    final ctx = _Ctx(style, direction, accent, soft);

    // Segments split at page breaks; a cover and slides get their own pages.
    var segment = <AiBlock>[];
    void flush() {
      if (segment.isEmpty) return;
      final items = segment;
      segment = <AiBlock>[];
      if (items.first is CoverBlock) {
        document.addPage(_coverPage(items.first as CoverBlock, ctx));
        final rest = items.skip(1).toList();
        if (rest.isNotEmpty) document.addPage(_flowPage(rest, ctx));
        return;
      }
      document.addPage(_flowPage(items, ctx));
    }

    for (final block in blocks) {
      if (block is MetaBlock) continue;
      if (block is PageBreakBlock) {
        flush();
      } else if (block is SlideBlock) {
        flush();
        document.addPage(_slidePage(block, ctx));
      } else {
        segment.add(block);
      }
    }
    flush();
    if (document.document.pdfPageList.pages.isEmpty) {
      document.addPage(pw.Page(build: (_) => pw.SizedBox()));
    }
    return document.save();
  }

  static pw.Page _coverPage(CoverBlock cover, _Ctx c) => pw.Page(
    pageFormat: pdf.PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(48),
    textDirection: c.direction,
    build: (_) => pw.Center(
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        children: [
          for (final line in cover.lines) ...[
            pw.Text(
              line.text,
              textAlign: pw.TextAlign.center,
              textDirection: c.direction,
              style: pw.TextStyle(
                fontSize: line.size.clamp(10, 40).toDouble(),
                fontWeight: line.bold
                    ? pw.FontWeight.bold
                    : pw.FontWeight.normal,
                color: line.bold ? c.accent : pdf.PdfColors.black,
              ),
            ),
            pw.SizedBox(height: 14),
          ],
        ],
      ),
    ),
  );

  static pw.Page _slidePage(SlideBlock slide, _Ctx c) => pw.Page(
    pageFormat: pdf.PdfPageFormat.a4.landscape,
    margin: pw.EdgeInsets.zero,
    textDirection: c.direction,
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Container(
          color: c.accent,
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
      ],
    ),
  );

  static pw.Page _flowPage(List<AiBlock> blocks, _Ctx c) => pw.MultiPage(
    pageFormat: pdf.PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(48, 48, 48, 52),
    textDirection: c.direction,
    footer: (context) => pw.Align(
      alignment: pw.Alignment.center,
      child: pw.Text(
        '${context.pageNumber}',
        style: const pw.TextStyle(fontSize: 9, color: pdf.PdfColors.grey600),
      ),
    ),
    build: (_) => [for (final b in blocks) ..._widgets(b, c)],
  );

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
  }) => pw.RichText(
    textDirection: c.direction,
    textAlign: align ?? _align('', c),
    text: pw.TextSpan(
      style: pw.TextStyle(
        fontSize: size,
        height: 1.55,
        color: color ?? pdf.PdfColors.black,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
      children: [
        for (final run in parseInline(text))
          pw.TextSpan(
            text: run.text,
            style: pw.TextStyle(
              fontWeight: run.bold ? pw.FontWeight.bold : null,
              fontStyle: run.italic ? pw.FontStyle.italic : null,
            ),
          ),
      ],
    ),
  );

  static pw.Widget _bullet(
    String text,
    _Ctx c, {
    String marker = '•',
    double size = 13,
  }) => pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.SizedBox(
        width: 18,
        child: pw.Text(
          marker,
          textDirection: c.direction,
          style: pw.TextStyle(fontSize: size, color: c.accent),
        ),
      ),
      pw.Expanded(child: _rich(text, c, size: size)),
    ],
  );

  static List<pw.Widget> _widgets(AiBlock block, _Ctx c) {
    switch (block) {
      case MetaBlock() || PageBreakBlock() || CoverBlock() || SlideBlock():
        return const [];
      case HeadingBlock():
        final size = switch (block.level) {
          1 => 22.0,
          2 => 17.0,
          _ => 14.5,
        };
        return [
          pw.SizedBox(height: block.level == 1 ? 8 : 4),
          pw.Align(
            alignment: c.style.rtl
                ? pw.Alignment.centerRight
                : pw.Alignment.centerLeft,
            child: _rich(
              block.text,
              c,
              size: size,
              bold: true,
              color: c.style.colors && block.color != null
                  ? pdf.PdfColor.fromHex(block.color!)
                  : c.accent,
            ),
          ),
          pw.SizedBox(height: 5),
        ];
      case ParagraphBlock():
        return [
          _rich(block.text, c, align: _align(block.align, c)),
          pw.SizedBox(height: 7),
        ];
      case ListBlock():
        return [
          for (var i = 0; i < block.items.length; i++)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: _bullet(
                block.items[i],
                c,
                marker: block.ordered ? '${i + 1}.' : '•',
              ),
            ),
          pw.SizedBox(height: 6),
        ];
      case TableBlock():
        return [_table(block.toTableData(c.style), c), pw.SizedBox(height: 10)];
      case BoxBlock():
        return [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: c.soft,
              border: pw.Border(
                right: c.style.rtl
                    ? pw.BorderSide(color: c.accent, width: 3)
                    : pw.BorderSide.none,
                left: c.style.rtl
                    ? pw.BorderSide.none
                    : pw.BorderSide(color: c.accent, width: 3),
              ),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (block.title.isNotEmpty)
                  _rich(block.title, c, bold: true, color: c.accent),
                _rich(block.text, c, size: 12.5),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
        ];
      case ImageBlock():
        final bytes = block.bytes;
        if (bytes == null) return const [];
        return _picture(bytes, block.caption, c);
      case DiagramBlock():
        final bytes = block.bytes;
        if (bytes == null) return const [];
        return [
          if (block.title.isNotEmpty)
            pw.Center(child: _rich(block.title, c, bold: true)),
          ..._picture(bytes, block.caption, c),
        ];
      case SourcesBlock():
        return [
          pw.SizedBox(height: 6),
          _rich(
            c.style.rtl ? 'المصادر' : 'Sources',
            c,
            size: 17,
            bold: true,
            color: c.accent,
          ),
          pw.SizedBox(height: 4),
          for (var i = 0; i < block.items.length; i++)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: _bullet(block.items[i], c, marker: '${i + 1}.', size: 11),
            ),
        ];
    }
  }

  static List<pw.Widget> _picture(Uint8List bytes, String caption, _Ctx c) {
    return [
      pw.Center(
        child: pw.ConstrainedBox(
          constraints: const pw.BoxConstraints(maxHeight: 250),
          child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
        ),
      ),
      if (caption.isNotEmpty)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4),
          child: pw.Center(
            child: pw.Text(
              caption,
              textDirection: c.direction,
              style: pw.TextStyle(
                fontSize: 10.5,
                fontStyle: pw.FontStyle.italic,
                color: pdf.PdfColors.grey700,
              ),
            ),
          ),
        ),
      pw.SizedBox(height: 10),
    ];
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
    return pw.Table(
      border: pw.TableBorder.all(color: pdf.PdfColors.blueGrey200, width: 0.6),
      columnWidths: weights,
      children: [
        for (var r = 0; r < data.rows.length; r++)
          pw.TableRow(
            repeat: data.header && r == 0,
            children: [
              for (final index in visual)
                pw.Container(
                  alignment: cellAlign(data.rows[r][index].align),
                  color: data.rows[r][index].background == null
                      ? null
                      : pdf.PdfColor.fromHex(data.rows[r][index].background!),
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 5,
                  ),
                  child: pw.Text(
                    data.rows[r][index].shown,
                    textDirection: c.direction,
                    style: pw.TextStyle(
                      fontSize: 11.5,
                      fontWeight: data.rows[r][index].bold
                          ? pw.FontWeight.bold
                          : pw.FontWeight.normal,
                      color: data.rows[r][index].foreground == null
                          ? pdf.PdfColors.black
                          : pdf.PdfColor.fromHex(
                              data.rows[r][index].foreground!,
                            ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _Ctx {
  const _Ctx(this.style, this.direction, this.accent, this.soft);
  final AiStyle style;
  final pw.TextDirection direction;
  final pdf.PdfColor accent;
  final pdf.PdfColor soft;
}
