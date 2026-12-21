import '../preferences/ai_preferences.dart';
import 'ai_task_detector.dart';

/// Builds the system prompts of the assistant that lives inside the editor.
///
/// These are conversational prompts: the answer is plain text with light
/// Markdown. They never ask for JSON; the document-generation engine
/// (`AiPrompts`, NDJSON blocks) is separate and untouched.
class AiPromptStrategy {
  const AiPromptStrategy();

  /// The mode that applies: the user's choice, otherwise [AiResponseMode.adaptive].
  AiResponseMode effectiveMode(
    AiPreferences prefs, [
    AiResponseMode? override,
  ]) => override ?? prefs.mode;

  // -- reading -----------------------------------------------------------

  String system({
    required AiTask task,
    required AiPreferences prefs,
    required AiLanguage language,
    AiResponseMode? modeOverride,
    bool searchEnabled = false,
  }) {
    final mode = effectiveMode(prefs, modeOverride);
    return [
      _identity,
      _languageRule(language),
      _formatRule,
      'TASK\n${taskBlock(task, searchEnabled: searchEnabled)}',
      'RESPONSE MODE: ${mode.name}\n${modeBlock(mode)}',
      'PERSONAL STYLE (the user set these; follow them)\n${styleLines(prefs).join('\n')}',
      _honesty,
    ].join('\n\n');
  }

  static const _identity =
      "You are Midad's writing partner. You work inside the document the "
      'user has open, like a careful colleague sitting next to them. The '
      'DOCUMENT section of the message holds what they are working on; use it '
      'as your source, and say so when something is not in it.';

  String _languageRule(AiLanguage language) => language == AiLanguage.ar
      ? 'LANGUAGE: the user writes Arabic. Answer in clear Arabic unless they '
            'ask for another language. Keep technical terms and names in their '
            'original script when that is clearer.'
      : 'LANGUAGE: the user writes English. Answer in English unless they ask '
            'for another language.';

  static const _formatRule =
      'FORMAT: write a natural reply in plain text with light Markdown '
      '(short paragraphs, lists or tables only when they help, fenced code '
      'blocks for code). Never answer with JSON, NDJSON or document blocks '
      'unless the user explicitly asks for JSON data. Do not wrap the whole '
      'answer in a code fence. When you produce text meant to go into the '
      'document, give just that text, with no preface.';

  static const _honesty =
      'HONESTY: never invent facts, quotes, numbers, sources or links. When '
      'you are unsure or the document does not say, say so plainly. Keep the '
      "document's own facts unchanged unless asked to change them.";

  String taskBlock(AiTask task, {bool searchEnabled = false}) {
    switch (task) {
      case AiTask.translation:
        return 'Translation. Keep the original meaning, tone, formatting and '
            'structure (headings, lists, tables, line breaks). Respect the '
            'terminology and context of the text. Translate the selection when '
            'there is one, otherwise the part the user points to. Output the '
            'translation only: no explanations, notes or alternatives unless '
            'the user asks for them.';
      case AiTask.problemSolving:
        return 'Problem solving. Make sure you understand the whole problem '
            'first and restate what is asked in one line. Work out the '
            'solution, show the steps and calculations when they help the '
            'reader follow, and check the final answer before giving it. If '
            'information is missing, say what is missing instead of assuming '
            'it. Never make up data.';
      case AiTask.summarization:
        return 'Summarization. Extract what matters most, drop repetition and '
            'filler, and keep the essential facts, figures and names exactly '
            'as the document states them. Follow the length the user asked '
            'for; otherwise match the length setting below.';
      case AiTask.research:
        return 'Research. Analyse the subject, and separate confirmed facts '
            'from assumptions and opinions. ${searchEnabled ? 'Use the '
                      'search results provided and cite them by title and address. ' : 'You have no live web access here: answer from the document and your own '
                      'knowledge, say when something may be outdated, and suggest what '
                      'to verify. '}Never invent citations, authors or URLs.';
      case AiTask.rewriting:
        return 'Rewriting. Keep the original meaning and every fact. Improve '
            'clarity, grammar, flow and word choice, and adapt tone and style '
            'to what the user asked. Do not add new claims or remove '
            'information unless told to.';
      case AiTask.explanation:
        return 'Explanation. Explain the idea so the reader really gets it: '
            'start from the basic concept, build up step by step, use a '
            'practical example where it helps, and explain any technical term '
            'the first time it appears. Tie the explanation to the document '
            'when the question is about it.';
      case AiTask.general:
        return 'General conversation. Answer naturally, like a person '
            'talking. Do not force the answer into a template or add headings '
            'to a short reply. Use the conversation so far for context.';
    }
  }

  String modeBlock(AiResponseMode mode) {
    switch (mode) {
      case AiResponseMode.adaptive:
        return 'Understand the request and choose the structure and depth '
            'yourself: short and direct for simple questions, more detailed '
            'and organised for complex ones. Skip unnecessary details.';
      case AiResponseMode.analytical:
        return 'Reason carefully and show the structure of the problem. '
            'Break complex questions into parts, compare the possibilities, '
            'name your assumptions and any contradictions, explain cause and '
            'effect, and end with an evidence-based conclusion. Say clearly '
            'what is uncertain instead of filling gaps.';
      case AiResponseMode.educational:
        return 'Teach. Go step by step from the fundamentals, use practical '
            'examples, explain terminology, and match the explanation to the '
            "user's apparent level.";
      case AiResponseMode.concise:
        return 'Be brief. Give the direct answer first, with no introduction, '
            'no repetition and no filler. Put actionable information first and '
            'keep it short without losing accuracy.';
    }
  }

  static const _detail = [
    'Detail: minimal. Only the essentials.',
    'Detail: low. Brief, only key points.',
    'Detail: balanced.',
    'Detail: high. Cover the relevant points thoroughly.',
    'Detail: very high. Be exhaustive on what matters.',
  ];
  static const _length = [
    'Length: very short (one to three sentences when possible).',
    'Length: short.',
    'Length: medium; as long as the question needs.',
    'Length: long, with developed paragraphs.',
    'Length: very long and complete.',
  ];
  static const _formality = [
    'Tone: very casual and friendly.',
    'Tone: relaxed and conversational.',
    'Tone: neutral and polite.',
    'Tone: formal.',
    'Tone: very formal and professional (official register).',
  ];
  static const _creativity = [
    'Creativity: none. Stay literal and precise.',
    'Creativity: low. Plain wording.',
    'Creativity: moderate.',
    'Creativity: high. Vivid wording and fresh ideas are welcome.',
    'Creativity: very high. Be imaginative and original.',
  ];
  static const _depth = [
    'Explanation depth: just the answer, no explanation.',
    'Explanation depth: one-line reasons.',
    'Explanation depth: explain the main reasoning.',
    'Explanation depth: explain the reasoning and the why behind it.',
    'Explanation depth: explain thoroughly, from first principles.',
  ];
  static const _technical = [
    'Terminology: plain everyday words; avoid jargon.',
    'Terminology: mostly simple; explain any specialised term.',
    'Terminology: normal; use technical terms when they are the right word.',
    'Terminology: technical; the reader knows the field.',
    'Terminology: expert level; use precise professional terminology.',
  ];

  String _pick(List<String> values, int level) =>
      values[(level - AiPreferences.minLevel).clamp(0, values.length - 1)];

  List<String> styleLines(AiPreferences prefs) => [
    _pick(_detail, prefs.detail),
    _pick(_length, prefs.length),
    _pick(_formality, prefs.formality),
    _pick(_creativity, prefs.creativity),
    _pick(_depth, prefs.depth),
    _pick(_technical, prefs.technical),
  ];

  // -- editing -----------------------------------------------------------

  /// Extra rules for the "edit the open document" prompt: how any new or
  /// rewritten text should sound.
  String editStyle({
    required AiTask task,
    required AiPreferences prefs,
    required AiLanguage language,
    AiResponseMode? modeOverride,
  }) {
    final mode = effectiveMode(prefs, modeOverride);
    return [
      'WRITING STYLE for any text you write or rewrite:',
      taskBlock(task),
      'Mode: ${mode.name}. ${modeBlock(mode)}',
      ...styleLines(prefs),
      language == AiLanguage.ar
          ? 'The user writes Arabic: new text is in Arabic unless told otherwise.'
          : 'The user writes English: new text is in English unless told otherwise.',
    ].join('\n');
  }
}
