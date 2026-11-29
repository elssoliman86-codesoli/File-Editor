import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// Standard sizes offered when creating a PDF (points, portrait).
enum PdfPaper {
  a4('A4', 595.28, 841.89),
  a5('A5', 419.53, 595.28),
  letter('Letter', 612, 792),
  legal('Legal', 612, 1008);

  const PdfPaper(this.label, this.width, this.height);
  final String label;
  final double width;
  final double height;
}

/// Builds a PDF of [pages] empty pages.
Future<Uint8List> buildBlankPdf({
  required double width,
  required double height,
  int pages = 1,
}) async {
  final document = pw.Document(compress: true);
  final format = pdf.PdfPageFormat(width, height, marginAll: 0);
  for (var i = 0; i < pages; i++) {
    document.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.SizedBox(),
      ),
    );
  }
  return Uint8List.fromList(await document.save());
}

/// Inserts [count] blank pages so the first new page becomes page [at]
/// (1-based; `pageCount + 1` appends). New pages take the size of the
/// neighbouring page. The file at [path] is replaced after the result has been
/// re-opened and its page count verified. Returns the new page count.
Future<int> insertBlankPages(
  String path, {
  required int at,
  int count = 1,
  String? password,
}) async {
  PdfDocument? source;
  PdfDocument? blank;
  PdfDocument? output;
  try {
    source = await PdfDocument.openFile(
      path,
      passwordProvider: password == null ? null : () => password,
    );
    final total = source.pages.length;
    final index = at.clamp(1, total + 1);
    final neighbour = source.pages[(index > total ? total : index) - 1];
    blank = await PdfDocument.openData(
      await buildBlankPdf(width: neighbour.width, height: neighbour.height),
      sourceName: 'midad-blank-${DateTime.now().microsecondsSinceEpoch}',
    );
    output = await PdfDocument.createNew(
      sourceName: 'midad-add-pages-${DateTime.now().microsecondsSinceEpoch}',
    );
    final pages = <PdfPage>[];
    for (var number = 1; number <= total + 1; number++) {
      if (number == index) {
        for (var i = 0; i < count; i++) {
          pages.add(blank.pages.first);
        }
      }
      if (number <= total) pages.add(source.pages[number - 1]);
    }
    output.pages = pages;
    final bytes = await output.encodePdf();
    final check = await PdfDocument.openData(
      bytes,
      sourceName: 'verify-add-pages',
    );
    try {
      if (check.pages.length != total + count) {
        throw StateError('PDF page-count verification failed.');
      }
    } finally {
      await check.dispose();
    }
    final temporary = File('$path.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(path);
    return total + count;
  } finally {
    await output?.dispose();
    await blank?.dispose();
    await source?.dispose();
  }
}
