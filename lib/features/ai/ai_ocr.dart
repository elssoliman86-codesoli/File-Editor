import 'dart:typed_data';

import 'ai_client.dart';

/// Reads scanned pages (pictures) with the user's own vision-capable model.
/// The pages are sent a few at a time and the transcriptions are joined.
class AiOcr {
  AiOcr(this.client);

  final AiClient client;

  static const pagesPerCall = 3;

  static const _system = r'''
You are an OCR engine. You receive pictures of document pages (scans or photos) and return the text exactly as it is written.
Rules:
- Transcribe ALL visible text in reading order (Arabic is right-to-left). Keep the original language; never translate, summarise, correct or comment.
- Keep headings, numbered lists and paragraphs. Write tables as markdown tables. Write maths and numbers exactly.
- Handwriting: transcribe it as well as you can; use [؟] for a word you cannot read.
- Start every page with a line "--- page N ---" (N = the page number given in the request).
- Output only the transcription.
''';

  /// Text of [pages] (JPEG bytes). [onProgress] gets (pagesDone, pagesTotal).
  Future<String> read(
    List<Uint8List> pages, {
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final out = StringBuffer();
    for (var start = 0; start < pages.length; start += pagesPerCall) {
      if (cancelled?.call() ?? false) break;
      final end = start + pagesPerCall > pages.length
          ? pages.length
          : start + pagesPerCall;
      final chunk = pages.sublist(start, end);
      try {
        final text = await client.chat(
          [
            const AiMessage('system', _system),
            AiMessage(
              'user',
              'Transcribe these ${chunk.length} page(s). The first picture is '
                  'page ${start + 1}.',
              images: chunk,
            ),
          ],
          temperature: 0,
          maxTokens: 6000,
        );
        out.writeln(text.trim());
      } on AiException catch (e) {
        if (e.status == 400 || e.status == 415 || e.status == 422) {
          throw const AiException(
            'The selected model cannot read pictures. Pick a model that '
            'supports images (vision) in the AI settings to read scanned files.',
          );
        }
        rethrow;
      }
      onProgress?.call(end, pages.length);
    }
    return out.toString().trim();
  }
}
