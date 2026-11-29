import 'dart:convert';
import 'dart:typed_data';

/// Builds a minimal, standards-compliant, single-page A4 PDF.
///
/// The result is a real PDF file (not an empty byte list): one blank A4 page
/// with an empty content stream, a catalog, a page tree and a valid cross
/// reference table, so any conforming reader can open it.
Uint8List blankPdfBytes() {
  final builder = BytesBuilder(copy: false);
  final offsets = <int>[];

  void write(String value) => builder.add(latin1.encode(value));

  write('%PDF-1.4\n');
  // Binary comment marker so tools treat the file as binary.
  builder.add(const <int>[0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

  void addObject(int number, String body) {
    offsets.add(builder.length);
    write('$number 0 obj\n$body\nendobj\n');
  }

  addObject(1, '<< /Type /Catalog /Pages 2 0 R >>');
  addObject(2, '<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
  addObject(
    3,
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] '
        '/Resources << /ProcSet [/PDF /Text] >> /Contents 4 0 R >>',
  );
  addObject(4, '<< /Length 0 >>\nstream\n\nendstream');

  final xrefOffset = builder.length;
  write('xref\n0 ${offsets.length + 1}\n');
  write('0000000000 65535 f \n');
  for (final offset in offsets) {
    write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  write('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\n');
  write('startxref\n$xrefOffset\n%%EOF\n');

  return builder.toBytes();
}
