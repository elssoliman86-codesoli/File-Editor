import 'dart:convert';
import 'dart:io';

import 'package:document_core/document_core.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../data/models/document_record.dart';
import '../document_editor/table/table_model.dart';
import 'ai_client.dart';

/// Longest source text sent to the model (characters).
const kMaxSourceChars = 28000;

/// Plain text of a Quill delta (DOCX documents): paragraphs per line and
/// tables as `a | b | c` rows.
String opsToText(List<dynamic> operations) {
  final out = StringBuffer();
  for (final op in operations) {
    if (op is! Map) continue;
    final insert = op['insert'];
    if (insert is String) {
      out.write(insert);
    } else if (insert is Map && insert.containsKey(kTableEmbed)) {
      final table = TableData.tryParse('${insert[kTableEmbed]}');
      if (table != null) {
        out.writeln();
        for (final row in table.recalculated().rows) {
          out.writeln(row.map((c) => c.shown).join(' | '));
        }
      }
    }
  }
  return out.toString();
}

/// The text of a stored document, for the AI assistant. Throws [AiException]
/// when the document has no readable text.
Future<String> readDocumentText(DocumentRecord record) async {
  switch (record.kind) {
    case DocumentKind.docx:
      final json = jsonDecode(await File(record.payloadPath).readAsString());
      return opsToText(json is List ? json : const []).trim();
    case DocumentKind.txt || DocumentKind.markdown:
      return (await File(record.payloadPath).readAsString()).trim();
    case DocumentKind.pdf:
      final document = await PdfDocument.openFile(record.originalPath);
      try {
        final out = StringBuffer();
        for (final page in document.pages) {
          final text = await page.loadText();
          final full = text?.fullText.trim() ?? '';
          if (full.isEmpty) continue;
          out
            ..writeln('--- ${page.pageNumber} ---')
            ..writeln(full);
          if (out.length > kMaxSourceChars * 2) break;
        }
        final result = out.toString().trim();
        if (result.isEmpty) {
          throw const AiException(
            'This PDF has no selectable text (it may be a scan).',
          );
        }
        return result;
      } finally {
        await document.dispose();
      }
    default:
      throw const AiException('This file type has no text to work with.');
  }
}

/// Shortens [text] to [kMaxSourceChars]; the flag says whether it was cut.
(String, bool) clipSource(String text) => text.length <= kMaxSourceChars
    ? (text, false)
    : (text.substring(0, kMaxSourceChars), true);
