import '../ai_client.dart';
import '../ai_edit.dart';
import '../ai_editor.dart';
import '../preferences/ai_preferences.dart';
import '../strategy/ai_prompt_strategy.dart';
import '../strategy/ai_task_detector.dart';
import '../strategy/ai_temperature_strategy.dart';
import 'ai_chat_message.dart';
import 'ai_chat_prompts.dart';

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
        AiChatPrompts.context(items, selectedIds),
      ),
    ].join('\n\n');
    return [
      AiMessage('system', system),
      ...AiChatPrompts.history(history),
      AiMessage('user', instruction),
    ];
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
