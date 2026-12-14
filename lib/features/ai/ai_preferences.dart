import 'package:shared_preferences/shared_preferences.dart';

/// User-facing response preferences persisted on this device.
class AiPreferences {
  const AiPreferences({
    this.detail = .65,
    this.length = .55,
    this.formality = .55,
    this.creativity = .45,
    this.explanation = .65,
    this.style = 'adaptive',
  });

  final double detail, length, formality, creativity, explanation;
  final String style;

  static Future<AiPreferences> load() async {
    final p = await SharedPreferences.getInstance();
    return AiPreferences(
      detail: p.getDouble('ai.pref.detail') ?? .65,
      length: p.getDouble('ai.pref.length') ?? .55,
      formality: p.getDouble('ai.pref.formality') ?? .55,
      creativity: p.getDouble('ai.pref.creativity') ?? .45,
      explanation: p.getDouble('ai.pref.explanation') ?? .65,
      style: p.getString('ai.pref.style') ?? 'adaptive',
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await Future.wait([
      p.setDouble('ai.pref.detail', detail),
      p.setDouble('ai.pref.length', length),
      p.setDouble('ai.pref.formality', formality),
      p.setDouble('ai.pref.creativity', creativity),
      p.setDouble('ai.pref.explanation', explanation),
      p.setString('ai.pref.style', style),
    ]);
  }

  AiPreferences copyWith({
    double? detail, double? length, double? formality,
    double? creativity, double? explanation, String? style,
  }) => AiPreferences(
    detail: detail ?? this.detail,
    length: length ?? this.length,
    formality: formality ?? this.formality,
    creativity: creativity ?? this.creativity,
    explanation: explanation ?? this.explanation,
    style: style ?? this.style,
  );

  String instructions() {
    String level(double value, List<String> labels) =>
        labels[(value.clamp(0, 1) * (labels.length - 1)).round()];
    final mode = switch (style) {
      'analytical' => 'Analytical: interpret, infer carefully, compare alternatives, explain causes and state limitations.',
      'educational' => 'Educational: teach in logical sequential steps, define unfamiliar concepts and use examples when useful.',
      'concise' => 'Concise: answer directly, prioritize the result and remove filler.',
      _ => 'Adaptive: choose the most suitable style for each request; be analytical for comparisons, educational for explanations and concise for simple questions.',
    };
    return '''
Response preferences:
- Style: $mode
- Detail: ${level(detail, ['very brief', 'brief', 'balanced', 'detailed', 'comprehensive'])}
- Length: ${level(length, ['one or two sentences', 'short', 'moderate', 'long', 'as long as needed'])}
- Formality: ${level(formality, ['casual', 'friendly', 'neutral', 'professional', 'highly formal'])}
- Creativity: ${level(creativity, ['strictly factual', 'low', 'moderate', 'expressive', 'high'])}. Never invent facts.
- Explanation: ${level(explanation, ['answer only', 'short reasoning', 'explain the logic', 'step by step', 'deep teaching with examples'])}
Apply naturally. These preferences never override accuracy, safety, or task-specific requirements.
''';
  }
}
