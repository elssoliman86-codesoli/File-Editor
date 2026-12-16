import '../ai/strategy/ai_task_detector.dart';

/// Pure helpers for reading text aloud.
class VoiceText {
  const VoiceText._();

  /// Text-to-speech engines refuse long input (Android: about 4000
  /// characters), so a document is read in pieces.
  static const maxChunk = 1800;

  static final _sentenceEnd = RegExp(r'[.!?؟۔…]+[\s"”’)\]]*|\n+');

  /// [text] cut into pieces of at most [max] characters, at the end of a
  /// sentence or line where possible. Empty pieces are dropped.
  static List<String> split(String text, {int max = maxChunk}) {
    final out = <String>[];
    var current = StringBuffer();
    void flush() {
      final piece = current.toString().trim();
      if (piece.isNotEmpty) out.add(piece);
      current = StringBuffer();
    }

    var start = 0;
    for (final m in _sentenceEnd.allMatches(text)) {
      final sentence = text.substring(start, m.end);
      start = m.end;
      _add(sentence, current, max, flush);
    }
    if (start < text.length) _add(text.substring(start), current, max, flush);
    flush();
    return out;
  }

  static void _add(
    String sentence,
    StringBuffer current,
    int max,
    void Function() flush,
  ) {
    if (current.length + sentence.length > max) flush();
    if (sentence.length <= max) {
      current.write(sentence);
      return;
    }
    // A sentence longer than the limit is cut at spaces.
    var rest = sentence;
    while (rest.length > max) {
      var cut = rest.lastIndexOf(' ', max);
      if (cut <= 0) cut = max;
      current.write(rest.substring(0, cut));
      flush();
      rest = rest.substring(cut);
    }
    current.write(rest);
  }

  /// The language of [piece]: Arabic if it is mostly Arabic, else English.
  static AiLanguage languageOf(String piece) =>
      AiTaskDetector.languageOf(piece);

  /// Locale tags to ask the engine for, most specific first.
  static List<String> localesFor(AiLanguage language) =>
      language == AiLanguage.ar
      ? const ['ar-SA', 'ar-EG', 'ar']
      : const ['en-US', 'en-GB', 'en'];

  /// The recognition locale to use out of what the device offers (ids look
  /// like `ar_EG`, `en-US` or `ar`). Null when none matches.
  static String? pickLocale(Iterable<String> available, AiLanguage language) {
    final prefix = language == AiLanguage.ar ? 'ar' : 'en';
    final matches = [
      for (final id in available)
        if (id.toLowerCase().replaceAll('_', '-').split('-').first == prefix)
          id,
    ];
    if (matches.isEmpty) return null;
    final preferred = language == AiLanguage.ar
        ? ['ar_eg', 'ar_sa', 'ar']
        : ['en_us', 'en_gb', 'en'];
    for (final p in preferred) {
      for (final id in matches) {
        if (id.toLowerCase().replaceAll('-', '_') == p) return id;
      }
    }
    return matches.first;
  }
}
