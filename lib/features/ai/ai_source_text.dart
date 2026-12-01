import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docx_engine/docx_engine.dart';
import 'package:document_core/document_core.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../data/models/document_record.dart';
import '../document_editor/table/table_model.dart';
import 'ai_attachment.dart';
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

/// File types that can be attached to an AI request.
const kAttachmentExtensions = [
  'docx',
  'pdf',
  'txt',
  'md',
  'csv',
  'json',
  'html',
  'htm',
  'xml',
  'log',
];

/// Text of `.html` content without tags, scripts or styles.
String htmlToText(String html) {
  var text = html
      .replaceAll(
        RegExp(
          r'<(script|style)[^>]*>.*?</\1>',
          dotAll: true,
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(
        RegExp(r'<(br|/p|/div|/h[1-6]|/li|/tr)[^>]*>', caseSensitive: false),
        '\n',
      )
      .replaceAll(RegExp(r'<[^>]+>'), ' ');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"');
  return text
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n\n')
      .trim();
}

/// Reads the text of a file picked by the user (a project attachment).
/// Throws [AiException] when the file has no readable text.
Future<AiAttachment> readAttachment(String name, Uint8List bytes) async {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  String text;
  switch (ext) {
    case 'docx':
      try {
        text = opsToText(const DocxEngine().open(bytes).operations);
      } on Object {
        throw AiException('Could not read "$name" (is it a valid Word file?).');
      }
    case 'pdf':
      try {
        final document = await PdfDocument.openData(bytes);
        try {
          final out = StringBuffer();
          for (final page in document.pages) {
            final pageText = await page.loadText();
            final full = pageText?.fullText.trim() ?? '';
            if (full.isEmpty) continue;
            out
              ..writeln('--- ${page.pageNumber} ---')
              ..writeln(full);
            if (out.length > kMaxSourceChars * 2) break;
          }
          text = out.toString();
        } finally {
          await document.dispose();
        }
      } on Object {
        throw AiException('Could not read "$name" (is it a valid PDF?).');
      }
    case 'html' || 'htm':
      text = htmlToText(utf8.decode(bytes, allowMalformed: true));
    default:
      if (!kAttachmentExtensions.contains(ext)) {
        throw AiException('"$name" has an unsupported type.');
      }
      text = utf8.decode(bytes, allowMalformed: true);
  }
  text = text.trim();
  if (text.isEmpty) {
    throw AiException('"$name" has no readable text (a scanned PDF?).');
  }
  return AiAttachment(name: name, text: text);
}
