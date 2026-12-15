import '../ai_blocks.dart';

/// Cleans what the model sends back in a conversation so the user always
/// reads normal text, even from a model that answers in blocks or hides its
/// reasoning in tags.
class AiChatText {
  const AiChatText._();

  static String clean(String raw) {
    var text = raw.replaceAll(
      RegExp(
        r'<(think|thinking|reasoning)>[\s\S]*?</\1>',
        caseSensitive: false,
      ),
      '',
    );
    // An unfinished reasoning tag while streaming: hide it until it closes.
    text = text.replaceAll(
      RegExp(r'<(think|thinking|reasoning)>[\s\S]*$', caseSensitive: false),
      '',
    );
    text = text.trim();
    final fenced = RegExp(r'^```(?:markdown|md|text|txt)?\s*\n([\s\S]*?)\n```$')
        .firstMatch(text);
    if (fenced != null && !fenced.group(1)!.contains('```')) {
      text = fenced.group(1)!.trim();
    }
    if (looksLikeBlocks(text)) {
      final converted = fromBlocks(text);
      if (converted.isNotEmpty) return converted;
    }
    return text;
  }

  /// Every line is a JSON object with a block type (`{"t":"p",…}`): the
  /// model used the document format by mistake.
  static bool looksLikeBlocks(String text) {
    final lines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return false;
    return lines.every(
      (l) => l.startsWith('{') && RegExp(r'"t"\s*:').hasMatch(l),
    );
  }

  /// Document blocks as Markdown.
  static String fromBlocks(String text) {
    final out = <String>[];
    for (final block in AiBlockParser.parseAll(text)) {
      if (block is HeadingBlock) {
        out.add('${'#' * block.level.clamp(1, 4)} ${block.text}');
      } else if (block is ParagraphBlock) {
        out.add(block.text);
      } else if (block is ListBlock) {
        out.add(
          [
            for (var i = 0; i < block.items.length; i++)
              block.ordered
                  ? '${i + 1}. ${block.items[i]}'
                  : '- ${block.items[i]}',
          ].join('\n'),
        );
      } else if (block is TableBlock) {
        final cols = block.header.length;
        if (cols == 0) continue;
        out.add(
          [
            '| ${block.header.join(' | ')} |',
            '|${' --- |' * cols}',
            for (final row in block.rows) '| ${row.join(' | ')} |',
          ].join('\n'),
        );
      }
    }
    return out.join('\n\n');
  }

  /// Markdown as document lines: (text, style) pairs for `insert_lines`.
  /// Styles are used by rich documents; plain files get the Markdown as is.
  static List<Map<String, String>> toLines(
    String markdown, {
    required bool plain,
  }) {
    final lines = <Map<String, String>>[];
    for (final raw in markdown.split('\n')) {
      if (plain) {
        lines.add({'text': raw, 'style': 'normal'});
        continue;
      }
      var line = raw.trimRight();
      var style = 'normal';
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
      if (heading != null) {
        style = switch (heading.group(1)!.length) {
          1 => 'heading1',
          2 => 'heading2',
          _ => 'heading3',
        };
        line = heading.group(2)!;
      } else if (RegExp(r'^\s*[-*•]\s+').hasMatch(line)) {
        style = 'bullet';
        line = line.replaceFirst(RegExp(r'^\s*[-*•]\s+'), '');
      } else if (RegExp(r'^\s*\d+[.)]\s+').hasMatch(line)) {
        style = 'number';
        line = line.replaceFirst(RegExp(r'^\s*\d+[.)]\s+'), '');
      }
      line = line
          .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1)!)
          .replaceAllMapped(RegExp(r'__(.+?)__'), (m) => m.group(1)!)
          .replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1)!);
      if (RegExp(r'^```').hasMatch(line)) continue;
      lines.add({'text': line, 'style': style});
    }
    // Drop blank lines at both ends and collapse runs of blank lines.
    while (lines.isNotEmpty && lines.first['text']!.trim().isEmpty) {
      lines.removeAt(0);
    }
    while (lines.isNotEmpty && lines.last['text']!.trim().isEmpty) {
      lines.removeLast();
    }
    final out = <Map<String, String>>[];
    for (final l in lines) {
      if (l['text']!.trim().isEmpty &&
          out.isNotEmpty &&
          out.last['text']!.trim().isEmpty) {
        continue;
      }
      out.add(l);
    }
    return out;
  }
}
