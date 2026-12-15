import 'dart:math' as math;

import '../ai_edit.dart';
import '../strategy/ai_task_detector.dart';

/// One numbered paragraph of the open document. The number is what the model
/// cites and what the user sees as the source of an answer.
class AiParagraph {
  const AiParagraph({
    required this.number,
    required this.itemId,
    required this.text,
    this.page,
  });

  /// 1-based position among the readable paragraphs.
  final int number;

  /// The outline id of the item it came from.
  final int itemId;
  final String text;

  /// Page of a PDF (from its page markers); null for other documents.
  final int? page;

  /// How the paragraph is named in the prompt and in the answer.
  String get label => page == null ? '¶$number' : 'p.$page ¶$number';
}

/// A paragraph an answer points to.
class AiSource {
  const AiSource({required this.paragraph, required this.quote});
  final AiParagraph paragraph;

  /// The start of the paragraph, for showing in the answer.
  final String quote;
}

/// Picks the parts of a long document that a question needs, and names the
/// paragraphs so answers can cite them. A short document is sent whole.
class AiRetriever {
  const AiRetriever._();

  static final _pageMarker = RegExp(r'^---\s*(\d+)\s*---$');
  static const maxParagraphChars = 1500;

  /// Paragraphs of [items]: every non-empty line, every table row (as one
  /// paragraph each) and no page markers.
  static List<AiParagraph> paragraphs(List<EditItem> items) {
    final out = <AiParagraph>[];
    int? page;
    void add(EditItem item, String text) {
      final clean = text.trim();
      if (clean.isEmpty) return;
      out.add(
        AiParagraph(
          number: out.length + 1,
          itemId: item.id,
          text: clean.length > maxParagraphChars
              ? '${clean.substring(0, maxParagraphChars)}…'
              : clean,
          page: page,
        ),
      );
    }

    for (final item in items) {
      switch (item.kind) {
        case EditKind.line:
          final marker = _pageMarker.firstMatch(item.text.trim());
          if (marker != null) {
            page = int.parse(marker.group(1)!);
            continue;
          }
          add(item, item.text);
        case EditKind.table:
          for (final row in item.table!.rows) {
            add(item, row.map((c) => c.text.replaceAll('\n', ' ')).join(' | '));
          }
        case EditKind.opaque:
          break;
      }
    }
    return out;
  }

  static int size(List<AiParagraph> all) =>
      all.fold(0, (sum, p) => sum + p.text.length + p.label.length + 4);

  // -- choosing ------------------------------------------------------------

  static final _article = RegExp(r'^(ال|وال|بال|لل|فال|كال)');
  static final _latinEnd = RegExp(r'(ing|ed|es|s)$');

  /// Words of [text] that can tell paragraphs apart.
  static Set<String> terms(String text) {
    final words = AiTaskDetector.normalize(text)
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true));
    final out = <String>{};
    for (var w in words) {
      if (w.length < 2) continue;
      if (RegExp(r'^[a-z]+$').hasMatch(w)) {
        if (w.length < 3 || _stop.contains(w)) continue;
        w = w.replaceFirst(_latinEnd, '');
      } else {
        w = w.replaceFirst(_article, '');
        if (w.length < 2 || _stopAr.contains(w)) continue;
      }
      out.add(w);
    }
    return out;
  }

  static const _stop = {
    'the',
    'and',
    'for',
    'are',
    'was',
    'what',
    'which',
    'who',
    'how',
    'when',
    'where',
    'why',
    'this',
    'that',
    'with',
    'from',
    'about',
    'does',
    'did',
    'say',
    'tell',
    'document',
    'file',
  };
  static const _stopAr = {
    'ما',
    'ماذا',
    'من',
    'متى',
    'اين',
    'كيف',
    'لماذا',
    'هل',
    'في',
    'علي',
    'عن',
    'الي',
    'هذا',
    'هذه',
    'ذلك',
    'تلك',
    'مستند',
    'ملف',
    'وثيقه',
    'اذكر',
    'قل',
  };

  /// The paragraphs to send: all of them when they fit in [budget] characters,
  /// otherwise the best matches for [query] with their neighbours, the
  /// opening paragraph and anything in [forced] (the selection). The result
  /// keeps document order.
  static List<AiParagraph> select(
    List<AiParagraph> all,
    String query, {
    required int budget,
    Set<int> forced = const {},
  }) {
    if (size(all) <= budget) return all;
    final queryTerms = terms(query);
    final chosen = <int>{};
    var used = 0;
    bool take(int index) {
      if (index < 0 || index >= all.length || chosen.contains(index)) {
        return false;
      }
      final cost = all[index].text.length + all[index].label.length + 4;
      if (used + cost > budget) return false;
      chosen.add(index);
      used += cost;
      return true;
    }

    for (var i = 0; i < all.length; i++) {
      if (forced.contains(all[i].itemId)) take(i);
    }
    take(0);

    if (queryTerms.isNotEmpty) {
      // Rare words count more than common ones.
      final docFreq = <String, int>{};
      final paragraphTerms = [for (final p in all) terms(p.text)];
      for (final set in paragraphTerms) {
        for (final t in set) {
          docFreq[t] = (docFreq[t] ?? 0) + 1;
        }
      }
      final scored = <(int, double)>[];
      for (var i = 0; i < all.length; i++) {
        var score = 0.0;
        for (final t in queryTerms) {
          if (paragraphTerms[i].contains(t)) {
            score += 1 + math.log(all.length / (docFreq[t] ?? 1));
          }
        }
        if (score > 0) scored.add((i, score));
      }
      scored.sort((a, b) => b.$2.compareTo(a.$2));
      for (final (index, _) in scored) {
        if (!take(index)) continue;
        take(index - 1);
        take(index + 1);
      }
    }

    if (queryTerms.isEmpty || chosen.length < 3) {
      // A general request ("summarise"): spread what is left over the whole
      // document instead of only taking its beginning.
      final rest = budget - used;
      if (rest > 0) {
        final avg = math.max(1, size(all) ~/ all.length);
        final slots = math.max(1, rest ~/ avg);
        final step = all.length / slots;
        for (var s = 0; s < slots; s++) {
          take((s * step).floor());
        }
      }
    }
    return [for (final i in (chosen.toList()..sort())) all[i]];
  }

  /// The paragraphs as the model should read them: numbered, with a marker
  /// where something was left out.
  static String render(List<AiParagraph> shown, List<AiParagraph> all) {
    final out = StringBuffer();
    var previous = 0;
    for (final p in shown) {
      if (p.number > previous + 1) out.writeln('[… paragraphs left out …]');
      out.writeln('[${p.label}] ${p.text}');
      previous = p.number;
    }
    if (previous < all.length) out.writeln('[… paragraphs left out …]');
    return out.toString().trimRight();
  }

  // -- chunks --------------------------------------------------------------

  /// Consecutive paragraphs grouped into pieces of about [maxChars].
  static List<List<AiParagraph>> chunks(
    List<AiParagraph> all, {
    int maxChars = 12000,
  }) {
    final out = <List<AiParagraph>>[];
    var current = <AiParagraph>[];
    var used = 0;
    for (final p in all) {
      final cost = p.text.length + p.label.length + 4;
      if (current.isNotEmpty && used + cost > maxChars) {
        out.add(current);
        current = [];
        used = 0;
      }
      current.add(p);
      used += cost;
    }
    if (current.isNotEmpty) out.add(current);
    return out;
  }

  // -- citations -----------------------------------------------------------

  static final _citation = RegExp(
    r'\[\s*(?:p\.?\s*(\d+)\s*)?[¶§]\s*(\d+)(?:\s*[-–]\s*(?:[¶§]\s*)?(\d+))?\s*\]',
    caseSensitive: false,
  );

  /// The paragraphs [answer] cites, in the order they first appear. A
  /// citation of a paragraph that does not exist is ignored.
  static List<AiSource> sources(String answer, List<AiParagraph> all) {
    final seen = <int>{};
    final out = <AiSource>[];
    for (final m in _citation.allMatches(answer)) {
      final from = int.parse(m.group(2)!);
      final to = m.group(3) == null ? from : int.parse(m.group(3)!);
      for (var n = from; n <= math.min(to, from + 5); n++) {
        if (n < 1 || n > all.length || !seen.add(n)) continue;
        final p = all[n - 1];
        out.add(
          AiSource(
            paragraph: p,
            quote: p.text.length > 220
                ? '${p.text.substring(0, 220)}…'
                : p.text,
          ),
        );
      }
    }
    return out;
  }
}
