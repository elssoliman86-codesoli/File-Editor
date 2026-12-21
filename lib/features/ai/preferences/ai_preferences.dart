import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How the chat assistant shapes its answers.
enum AiResponseMode { adaptive, analytical, educational, concise }

/// What the user's AI preferences are. Every field reaches the system prompt
/// (see `AiPromptStrategy`), and [creativity] also moves the temperature.
class AiPreferences {
  const AiPreferences({
    this.mode = AiResponseMode.adaptive,
    this.detail = 3,
    this.length = 3,
    this.formality = 3,
    this.creativity = 3,
    this.depth = 3,
    this.technical = 3,
    this.sendTemperature = true,
  });

  /// Every slider goes from [minLevel] to [maxLevel]; 3 is "balanced".
  static const minLevel = 1;
  static const maxLevel = 5;

  final AiResponseMode mode;
  final int detail;
  final int length;
  final int formality;
  final int creativity;
  final int depth;
  final int technical;

  /// Some providers reject `temperature`; when false it is never sent.
  final bool sendTemperature;

  static int level(int value) => value.clamp(minLevel, maxLevel);

  AiPreferences copyWith({
    AiResponseMode? mode,
    int? detail,
    int? length,
    int? formality,
    int? creativity,
    int? depth,
    int? technical,
    bool? sendTemperature,
  }) => AiPreferences(
    mode: mode ?? this.mode,
    detail: level(detail ?? this.detail),
    length: level(length ?? this.length),
    formality: level(formality ?? this.formality),
    creativity: level(creativity ?? this.creativity),
    depth: level(depth ?? this.depth),
    technical: level(technical ?? this.technical),
    sendTemperature: sendTemperature ?? this.sendTemperature,
  );

  @override
  bool operator ==(Object other) =>
      other is AiPreferences &&
      other.mode == mode &&
      other.detail == detail &&
      other.length == length &&
      other.formality == formality &&
      other.creativity == creativity &&
      other.depth == depth &&
      other.technical == technical &&
      other.sendTemperature == sendTemperature;

  @override
  int get hashCode => Object.hash(
    mode,
    detail,
    length,
    formality,
    creativity,
    depth,
    technical,
    sendTemperature,
  );

  // -- storage ------------------------------------------------------------

  static const _prefix = 'aiprefs.';

  static AiPreferences read(SharedPreferences p) {
    final modeName = p.getString('${_prefix}mode');
    return AiPreferences(
      mode: AiResponseMode.values.firstWhere(
        (m) => m.name == modeName,
        orElse: () => AiResponseMode.adaptive,
      ),
      detail: level(p.getInt('${_prefix}detail') ?? 3),
      length: level(p.getInt('${_prefix}length') ?? 3),
      formality: level(p.getInt('${_prefix}formality') ?? 3),
      creativity: level(p.getInt('${_prefix}creativity') ?? 3),
      depth: level(p.getInt('${_prefix}depth') ?? 3),
      technical: level(p.getInt('${_prefix}technical') ?? 3),
      sendTemperature: p.getBool('${_prefix}temperature') ?? true,
    );
  }

  Future<void> write(SharedPreferences p) => Future.wait([
    p.setString('${_prefix}mode', mode.name),
    p.setInt('${_prefix}detail', detail),
    p.setInt('${_prefix}length', length),
    p.setInt('${_prefix}formality', formality),
    p.setInt('${_prefix}creativity', creativity),
    p.setInt('${_prefix}depth', depth),
    p.setInt('${_prefix}technical', technical),
    p.setBool('${_prefix}temperature', sendTemperature),
  ]);
}

final aiPreferencesProvider =
    NotifierProvider<AiPreferencesController, AiPreferences>(
      AiPreferencesController.new,
    );

class AiPreferencesController extends Notifier<AiPreferences> {
  Future<void>? _loading;

  @override
  AiPreferences build() {
    _loading = _load();
    return const AiPreferences();
  }

  /// The stored preferences, once they have been read from the device.
  Future<AiPreferences> loaded() async {
    await _loading;
    return state;
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    state = AiPreferences.read(p);
  }

  Future<void> save(AiPreferences next) async {
    state = next;
    final p = await SharedPreferences.getInstance();
    await next.write(p);
  }

  Future<void> reset() => save(const AiPreferences());
}
