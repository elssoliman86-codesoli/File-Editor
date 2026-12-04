import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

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
        if (result.isEmpty) throw const AiNoTextException();
        return result;
      } finally {
        await document.dispose();
      }
    default:
      throw const AiException('This file type has no text to work with.');
  }
}

/// Page pictures of a scanned document (a PDF without text, or a photo).
Future<List<Uint8List>> readDocumentScans(DocumentRecord record) async {
  if (record.kind == DocumentKind.image) {
    final page = await imageFileAsPage(
      await File(record.originalPath).readAsBytes(),
    );
    return page == null ? const [] : [page];
  }
  return renderPdfPages(record.originalPath);
}

/// Shortens [text] to [kMaxSourceChars]; the flag says whether it was cut.
(String, bool) clipSource(String text) => text.length <= kMaxSourceChars
    ? (text, false)
    : (text.substring(0, kMaxSourceChars), true);

/// File types that can be attached to an AI request.
const kAttachmentExtensions = [
  'docx',
  'pdf',
  'jpg',
  'jpeg',
  'png',
  'webp',
  'bmp',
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
      if (text.trim().isEmpty) {
        final pages = await renderPdfBytes(bytes);
        if (pages.isEmpty) {
          throw AiException('"$name" has no readable text.');
        }
        return AiAttachment(name: name, text: '', images: pages);
      }
    case 'jpg' || 'jpeg' || 'png' || 'webp' || 'bmp':
      final page = await imageFileAsPage(bytes);
      if (page == null) {
        throw AiException('Could not read the picture "$name".');
      }
      return AiAttachment(name: name, text: '', images: [page]);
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

/// Longest side of a scanned page picture sent to the model.
const kScanWidth = 1400.0;

/// Most pages read from one scanned file.
const kMaxScanPages = 12;

Uint8List _bgraToJpeg((Uint8List, int, int) input) {
  final (pixels, width, height) = input;
  final image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: pixels.buffer,
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 82));
}

/// Pictures (JPEG) of the first pages of a PDF, for scans that have no text.
Future<List<Uint8List>> renderPdfPages(
  String path, {
  int maxPages = kMaxScanPages,
}) async {
  final document = await PdfDocument.openFile(path);
  try {
    final out = <Uint8List>[];
    for (final page in document.pages.take(maxPages)) {
      final height = kScanWidth * page.height / page.width;
      final rendered = await page.render(
        fullWidth: kScanWidth,
        fullHeight: height,
        backgroundColor: 0xFFFFFFFF,
      );
      if (rendered == null) continue;
      try {
        out.add(
          await compute(_bgraToJpeg, (
            Uint8List.fromList(rendered.pixels),
            rendered.width,
            rendered.height,
          )),
        );
      } finally {
        rendered.dispose();
      }
    }
    return out;
  } finally {
    await document.dispose();
  }
}

/// A picture file (jpg, png, webp...) as one JPEG page for the vision model.
Future<Uint8List?> imageFileAsPage(Uint8List bytes) async =>
    compute(_imageToJpeg, bytes);

Uint8List? _imageToJpeg(Uint8List bytes) {
  try {
    var decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    if (decoded.width > kScanWidth) {
      decoded = img.copyResize(decoded, width: kScanWidth.round());
    }
    return Uint8List.fromList(img.encodeJpg(decoded, quality: 84));
  } on Object {
    return null;
  }
}

/// Raised when a document has no text layer (a scan or a photo).
class AiNoTextException implements Exception {
  const AiNoTextException();
}

/// Same as [renderPdfPages] for PDF bytes held in memory.
Future<List<Uint8List>> renderPdfBytes(Uint8List bytes) async {
  final dir = await Directory.systemTemp.createTemp('midad-scan');
  try {
    final file = File('${dir.path}/scan.pdf');
    await file.writeAsBytes(bytes, flush: true);
    return await renderPdfPages(file.path);
  } on Object {
    return const [];
  } finally {
    await dir.delete(recursive: true);
  }
}
