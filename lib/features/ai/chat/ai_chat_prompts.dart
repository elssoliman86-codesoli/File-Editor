import '../ai_client.dart';
import '../ai_edit.dart';
import 'ai_chat_message.dart';

/// The document as the assistant sees it.
class AiDocContext {
  const AiDocContext({
    required this.text,
    required this.selection,
    required this.truncated,
  });
  final String text;
  final String selection;
  final bool truncated;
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
          for (final row in item.table!.rows) row.map((c) => c.text).join(' | '),
        ].join('\n');
    }
  }

  static AiDocContext context(List<EditItem> items, List<int> selectedIds) {
    final out = StringBuffer();
    var truncated = false;
    for (final item in items) {
      final line = _plain(item);
      if (out.length + line.length > maxDocumentChars) {
        truncated = true;
        break;
      }
      out.writeln(line);
    }
    final selection = [
      for (final item in items)
        if (selectedIds.contains(item.id) && item.kind != EditKind.opaque)
          _plain(item),
    ].join('\n');
    return AiDocContext(
      text: out.toString().trimRight(),
      selection: selection.trim(),
      truncated: truncated,
    );
  }

  /// The "DOCUMENT" block appended to the system prompt on every turn, so
  /// the model always sees the current state of the file.
  static String documentSection(String name, AiDocContext context) =>
      [
        'DOCUMENT: $name',
        if (context.selection.isNotEmpty)
          'SELECTED TEXT (what "this", "here" and "the selection" mean):\n'
              '${context.selection}',
        'CONTENT:\n${context.text.isEmpty ? '(empty document)' : context.text}',
        if (context.truncated)
          '(The document is longer than this; the rest was left out.)',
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
