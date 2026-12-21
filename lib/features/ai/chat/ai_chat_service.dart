import '../ai_client.dart';
import '../ai_edit.dart';
import '../ai_editor.dart';
import '../preferences/ai_preferences.dart';
import '../strategy/ai_prompt_strategy.dart';
import '../strategy/ai_task_detector.dart';
import '../strategy/ai_temperature_strategy.dart';
import 'ai_chat_message.dart';
import 'ai_chat_prompts.dart';
import 'ai_retriever.dart';

/// Talks to the model for the in-editor assistant. Replies are plain
/// Markdown text; edits go through the separate edit engine.
class AiChatService {
  AiChatService(
    this.client, {
    this.strategy = const AiPromptStrategy(),
    this.temperatures = const AiTemperatureStrategy(),
  });

  final AiClient client;
  final AiPromptStrategy strategy;
  final AiTemperatureStrategy temperatures;

  /// What is sent for a question: system prompt (task + mode + preferences +
  /// the current document), the conversation, then the new message.
  List<AiMessage> questionMessages({
    required AiDetection detection,
    required AiPreferences prefs,
    required String documentName,
    required List<EditItem> items,
    required List<int> selectedIds,
    required List<AiChatMessage> history,
    required String instruction,
    AiResponseMode? modeOverride,
  }) {
    final system = [
      strategy.system(
        task: detection.task,
        prefs: prefs,
        language: detection.language,
        modeOverride: modeOverride,
      ),
      AiChatPrompts.documentSection(
        documentName,
        AiChatPrompts.context(items, selectedIds, query: instruction),
        cite:
            detection.task != AiTask.translation &&
            detection.task != AiTask.rewriting,
      ),
    ].join('\n\n');
    return [
      AiMessage('system', system),
      ...AiChatPrompts.history(history),
      AiMessage('user', instruction),
    ];
  }

  /// Whether summarising [items] needs several passes: the whole document
  /// does not fit in one request and nothing is selected.
  static bool needsChunks(
    List<EditItem> items,
    List<int> selectedIds,
    AiDetection detection,
  ) =>
      detection.task == AiTask.summarization &&
      selectedIds.isEmpty &&
      AiRetriever.size(AiRetriever.paragraphs(items)) >
          AiChatPrompts.maxDocumentChars;

  /// Summarises a long document in pieces: each piece is condensed on its
  /// own (so nothing is cut off), then the condensed notes are used to
  /// answer. [progress] is told how many pieces are done.
  Stream<String> summarizeInChunks({
    required AiDetection detection,
    required AiPreferences prefs,
    required String documentName,
    required List<EditItem> items,
    required List<AiChatMessage> history,
    required String instruction,
    AiResponseMode? modeOverride,
    void Function(int done, int total)? progress,
  }) async* {
    final all = AiRetriever.paragraphs(items);
    final pieces = AiRetriever.chunks(all);
    final notes = StringBuffer();
    for (var i = 0; i < pieces.length; i++) {
      progress?.call(i, pieces.length);
      final text = pieces[i].map((p) => '[${p.label}] ${p.text}').join('\n');
      final part = await client.chat([
        AiMessage(
          'system',
          'You condense one part of a longer document. Keep every fact, '
              'name, number, date and decision; drop repetition. Write short '
              'bullet points in the language of the text and keep the paragraph '
              'markers like [¶3] after the points they support. Part ${i + 1} of '
              '${pieces.length}.',
        ),
        AiMessage('user', text),
      ], temperature: temperatures.temperature(AiTask.summarization, prefs));
      notes.writeln('PART ${i + 1}:\n${part.trim()}\n');
    }
    progress?.call(pieces.length, pieces.length);
    final system = [
      strategy.system(
        task: detection.task,
        prefs: prefs,
        language: detection.language,
        modeOverride: modeOverride,
      ),
      'DOCUMENT: $documentName\n\nThe document is long, so these are '
          'condensed notes of all its parts, in order, with paragraph '
          'markers. Write the answer from them as one coherent text.\n\n'
          '$notes',
      AiChatPrompts.citationRule,
    ].join('\n\n');
    yield* client.streamChat([
      AiMessage('system', system),
      ...AiChatPrompts.history(history),
      AiMessage('user', instruction),
    ], temperature: temperatures.temperature(detection.task, prefs));
  }

  Stream<String> answer({
    required AiDetection detection,
    required AiPreferences prefs,
    required String documentName,
    required List<EditItem> items,
    required List<int> selectedIds,
    required List<AiChatMessage> history,
    required String instruction,
    AiResponseMode? modeOverride,
  }) => client.streamChat(
    questionMessages(
      detection: detection,
      prefs: prefs,
      documentName: documentName,
      items: items,
      selectedIds: selectedIds,
      history: history,
      instruction: instruction,
      modeOverride: modeOverride,
    ),
    temperature: temperatures.temperature(detection.task, prefs),
  );

  /// Asks the model for operations on [engine]'s document. Nothing is
  /// changed in the editor; the caller shows the result as a proposal.
  Future<AiEditResult> edit({
    required AiEditEngine engine,
    required AiDetection detection,
    required AiPreferences prefs,
    required String documentName,
    required bool plain,
    required List<int> selectedIds,
    required List<AiChatMessage> history,
    required String instruction,
    AiResponseMode? modeOverride,
  }) => AiEditor(client).edit(
    engine,
    instruction: instruction,
    documentName: documentName,
    plain: plain,
    selection: selectedIds,
    style: strategy.editStyle(
      task: detection.task,
      prefs: prefs,
      language: detection.language,
      modeOverride: modeOverride,
    ),
    conversation: AiChatPrompts.historyText(history),
    // Operations must stay exact, so editing never goes above a low value.
    temperature: _capped(temperatures.temperature(detection.task, prefs)),
  );

  static double? _capped(double? value) =>
      value == null ? null : (value > 0.4 ? 0.4 : value);
}
