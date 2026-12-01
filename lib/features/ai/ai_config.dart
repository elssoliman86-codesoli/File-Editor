import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Connection to the user's own OpenAI-compatible endpoint.
class AiConfig {
  const AiConfig({this.baseUrl = '', this.apiKey = '', this.model = ''});

  final String baseUrl;
  final String apiKey;
  final String model;

  /// Everything needed to start a generation.
  bool get ready =>
      baseUrl.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      model.trim().isNotEmpty;

  bool get insecure => baseUrl.trim().toLowerCase().startsWith('http://');

  AiConfig copyWith({String? baseUrl, String? apiKey, String? model}) =>
      AiConfig(
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
      );
}

final aiConfigProvider = NotifierProvider<AiConfigController, AiConfig>(
  AiConfigController.new,
);

class AiConfigController extends Notifier<AiConfig> {
  Future<void>? _loading;

  @override
  AiConfig build() {
    _loading = _load();
    return const AiConfig();
  }

  /// The stored configuration, once it has been read from the device.
  Future<AiConfig> loaded() async {
    await _loading;
    return state;
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    state = AiConfig(
      baseUrl: p.getString('ai.base') ?? '',
      apiKey: p.getString('ai.key') ?? '',
      model: p.getString('ai.model') ?? '',
    );
  }

  Future<void> save(AiConfig next) async {
    state = next;
    final p = await SharedPreferences.getInstance();
    await Future.wait([
      p.setString('ai.base', next.baseUrl.trim()),
      p.setString('ai.key', next.apiKey.trim()),
      p.setString('ai.model', next.model.trim()),
    ]);
  }
}
