import '../ai_client.dart';
import '../ai_edit.dart';
import 'ai_chat_message.dart';
import 'ai_retriever.dart';

/// The document as the assistant sees it.
class AiDocContext {
  const AiDocContext({
    required this.text,
    required this.selection,
    required this.truncated,
    this.paragraphs = 0,
  });
  final String text;
  final String selection;
  final bool truncated;

  /// How many numbered paragraphs the whole document has.
  final int paragraphs;
}

/// Builds the messages sent to the model for a conversation turn.
class AiChatPrompts {
  const AiChatPrompts._();

  static const maxDocumentChars = 40000;
  static const maxHistoryChars = 16000;
  static const maxTurns = 14;
  static const maxTurnChars = 4000;

  static String _plain(EditItem item) {
    switch (item.kind) {
      case EditKind.line:
        return item.text;
      case EditKind.opaque:
        return '[${item.label}]';
      case EditKind.table:
        return [
          for (final row in item.table!.rows)
            row.map((c) => c.text).join(' | '),
        ].join('\n');
    }
  }

  /// The document as the model reads it: numbered paragraphs. A document
  /// that is too long is cut down to what [query] needs (see [AiRetriever]).
  static AiDocContext context(
    List<EditItem> items,
    List<int> selectedIds, {
    String query = '',
    int? budget,
  }) {
    final all = AiRetriever.paragraphs(items);
    final shown = AiRetriever.select(
      all,
      query,
      budget: budget ?? maxDocumentChars,
      forced: selectedIds.toSet(),
    );
    final selection = [
      for (final item in items)
        if (selectedIds.contains(item.id) && item.kind != EditKind.opaque)
          _plain(item),
    ].join('\n');
    return AiDocContext(
      text: AiRetriever.render(shown, all),
      selection: selection.trim(),
      truncated: shown.length < all.length,
      paragraphs: all.length,
    );
  }

  /// Asks the model to name the paragraphs an answer comes from.
  static const citationRule =
      'SOURCES: the paragraphs are numbered like [¶3] (PDF: [p.2 ¶3]). When '
      'your answer rests on the document, cite the paragraphs it comes from '
      'right after the statement, written exactly like that, e.g. [¶3] or '
      '[p.2 ¶7]. Never cite a paragraph that does not say it.';

  /// The "DOCUMENT" block appended to the system prompt on every turn, so
  /// the model always sees the current state of the file.
  static String documentSection(
    String name,
    AiDocContext context, {
    bool cite = true,
  }) => [
    'DOCUMENT: $name',
    if (context.selection.isNotEmpty)
      'SELECTED TEXT (what "this", "here" and "the selection" mean):\n'
          '${context.selection}',
    'CONTENT:\n${context.text.isEmpty ? '(empty document)' : context.text}',
    if (context.truncated)
      '(The document is longer than this: only the parts that matter for the '
          'question are shown; "[… paragraphs left out …]" marks the gaps. '
          'Say so if the answer may be in a part you cannot see.)',
    if (cite && context.paragraphs > 0) citationRule,
  ].join('\n\n');

  /// The conversation so far as plain turns, newest kept when it is long.
  static List<AiMessage> history(List<AiChatMessage> previous) {
    final turns = <AiMessage>[];
    var used = 0;
    for (final m in previous.reversed) {
      if (m.error || m.streaming) continue;
      var text = m.text.trim();
      if (m.proposal != null) {
        text = '[Proposed change to the document] $text';
      }
      if (text.isEmpty) continue;
      if (text.length > maxTurnChars) {
        text = '${text.substring(0, maxTurnChars)}…';
      }
      if (turns.length >= maxTurns || used + text.length > maxHistoryChars) {
        break;
      }
      used += text.length;
      turns.add(AiMessage(m.isUser ? 'user' : 'assistant', text));
    }
    return turns.reversed.toList();
  }

  /// The earlier turns as one block of text (used by the edit prompt).
  static String historyText(List<AiChatMessage> previous) => [
    for (final turn in history(previous))
      '${turn.role == 'user' ? 'User' : 'Assistant'}: ${turn.content}',
  ].join('\n');
}
