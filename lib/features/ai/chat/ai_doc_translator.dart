import 'dart:convert';

import '../ai_client.dart';
import '../ai_edit.dart';
import '../strategy/ai_task_detector.dart';

/// One piece of text of the document that gets translated: a paragraph or a
/// table cell.
class TranslationSegment {
  const TranslationSegment(this.item, this.text, {this.row, this.column});

  /// The outline id of the paragraph or table.
  final int item;
  final String text;

  /// The cell, for a table.
  final int? row;
  final int? column;
}

/// Translates a whole document piece by piece and returns the result as an
/// edit plan, so it goes through the same review as every other change.
///
/// Paragraph styles, tables (their structure and colours), images and page
/// breaks are not touched: only the text of each paragraph and each cell is
/// replaced. The document is read in batches so a long file is not cut off,
/// and each batch is told how the previous one ended so names and terms stay
/// the same.
class AiDocTranslator {
  AiDocTranslator(this.client, {this.temperature});

  final AiClient client;
  final double? temperature;

  static const batchChars = 4500;
  static const maxSegments = 1500;

  static final _hasLetters = RegExp(r'[\p{L}]', unicode: true);

  /// The texts worth translating (anything without a letter is left alone).
  static List<TranslationSegment> segments(List<EditItem> items) {
    final out = <TranslationSegment>[];
    for (final item in items) {
      switch (item.kind) {
        case EditKind.line:
          if (_hasLetters.hasMatch(item.text)) {
            out.add(TranslationSegment(item.id, item.text));
          }
        case EditKind.table:
          final rows = item.table!.rows;
          for (var r = 0; r < rows.length; r++) {
            for (var c = 0; c < rows[r].length; c++) {
              final cell = rows[r][c];
              if (cell.isFormula || !_hasLetters.hasMatch(cell.text)) continue;
              out.add(
                TranslationSegment(item.id, cell.text, row: r, column: c),
              );
            }
          }
        case EditKind.opaque:
          break;
      }
    }
    return out;
  }

  /// Groups of consecutive segments of about [batchChars] characters.
  static List<List<TranslationSegment>> batches(
    List<TranslationSegment> all, {
    int maxChars = batchChars,
  }) {
    final out = <List<TranslationSegment>>[];
    var current = <TranslationSegment>[];
    var used = 0;
    for (final s in all) {
      if (current.isNotEmpty && used + s.text.length > maxChars) {
        out.add(current);
        current = [];
        used = 0;
      }
      current.add(s);
      used += s.text.length;
    }
    if (current.isNotEmpty) out.add(current);
    return out;
  }

  static String system(String target) =>
      'You are a professional translator. The user sends a JSON array of '
      'strings, parts of one document. Translate every string into $target. '
      'Answer with ONLY a JSON array of strings: exactly as many as you were '
      'given, in the same order. Never merge, split, skip or reorder them. '
      'Keep numbers, dates, names of people and products, URLs, e-mail '
      'addresses, codes, emoji and list markers as they are. Add no notes. If '
      'a string is already in $target or has nothing to translate, return it '
      'unchanged. Use the same wording for the same term throughout.';

  /// Reads the array out of a reply that may be wrapped in a code fence or
  /// surrounded by words. Null when it is not an array of strings.
  static List<String>? parse(String reply) {
    var text = reply.trim();
    final start = text.indexOf('[');
    final end = text.lastIndexOf(']');
    if (start < 0 || end <= start) return null;
    text = text.substring(start, end + 1);
    try {
      final json = jsonDecode(text);
      if (json is! List || json.any((e) => e is! String)) return null;
      return json.cast<String>();
    } on FormatException {
      return null;
    }
  }

  /// Translates [texts]; when the model returns a different number of
  /// strings the batch is halved and tried again, down to single strings.
  Future<List<String>> _translate(
    List<String> texts,
    String target,
    String context,
    bool Function() cancelled,
  ) async {
    if (texts.isEmpty || cancelled()) return const [];
    final reply = await client.chat([
      AiMessage('system', system(target)),
      if (context.isNotEmpty)
        AiMessage(
          'user',
          'For consistent terminology only (do not translate or return '
              'these), the previous part ended like this:\n$context',
        ),
      AiMessage('user', jsonEncode(texts)),
    ], temperature: temperature);
    final parsed = parse(reply);
    if (parsed != null && parsed.length == texts.length) return parsed;
    if (texts.length == 1) {
      // One string: accept the reply as the translation.
      final single = parsed?.length == 1 ? parsed!.first : reply.trim();
      return [single.isEmpty ? texts.first : single];
    }
    final half = texts.length ~/ 2;
    return [
      ...await _translate(texts.sublist(0, half), target, context, cancelled),
      ...await _translate(texts.sublist(half), target, context, cancelled),
    ];
  }

  /// The edit plan that translates [items] into [target] (a language name
  /// such as "English" or "Arabic"). [progress] is told how many batches are
  /// done; [cancelled] stops between batches.
  Future<AiEditPlan> plan(
    List<EditItem> items, {
    required String target,
    required AiLanguage targetLanguage,
    void Function(int done, int total)? progress,
    bool Function()? cancelled,
    bool arabicSummary = false,
  }) async {
    final stop = cancelled ?? () => false;
    final all = segments(items);
    if (all.length > maxSegments) {
      throw AiException(
        'The document has too many parts to translate at once '
        '(${all.length}). Select a section and translate that.',
      );
    }
    final groups = batches(all);
    final translated = <TranslationSegment, String>{};
    var context = '';
    for (var i = 0; i < groups.length; i++) {
      if (stop()) break;
      progress?.call(i, groups.length);
      final texts = [for (final s in groups[i]) s.text];
      final result = await _translate(texts, target, context, stop);
      if (stop()) break;
      for (var k = 0; k < result.length; k++) {
        translated[groups[i][k]] = result[k];
      }
      final tail = result.length > 3
          ? result.sublist(result.length - 3)
          : result;
      context = tail.join('\n');
    }
    progress?.call(groups.length, groups.length);

    final direction = targetLanguage == AiLanguage.ar ? 'rtl' : 'ltr';
    final ops = <Map<String, dynamic>>[];
    final cells = <int, List<Map<String, dynamic>>>{};
    var paragraphs = 0;
    var cellCount = 0;
    for (final s in all) {
      final text = translated[s];
      if (text == null || text.trim().isEmpty || text == s.text) continue;
      if (s.row == null) {
        ops.add({
          'op': 'replace',
          'id': s.item,
          'text': text.replaceAll('\n', ' '),
          'direction': direction,
        });
        paragraphs++;
      } else {
        (cells[s.item] ??= []).add({'r': s.row, 'c': s.column, 'text': text});
        cellCount++;
      }
    }
    cells.forEach((table, list) {
      ops.add({'op': 'set_cells', 'table': table, 'cells': list});
    });
    final summary = arabicSummary
        ? 'ترجمت $paragraphs فقرة'
              '${cellCount > 0 ? ' و$cellCount خلية جدول' : ''} إلى '
              '${targetLanguage == AiLanguage.ar ? 'العربية' : 'الإنجليزية'}.'
        : 'Translated $paragraphs paragraphs'
              '${cellCount > 0 ? ' and $cellCount table cells' : ''} into '
              '$target.';
    return AiEditPlan(summary, ops);
  }
}
