import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../ai/strategy/ai_task_detector.dart';
import 'voice_text.dart';

/// Something went wrong with speech; [message] is fit to show the user.
class VoiceException implements Exception {
  const VoiceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads text aloud.
abstract class TextToSpeech {
  /// True while something is being read.
  ValueListenable<bool> get speaking;

  /// Reads [text] (in pieces, each in its own language) and completes when it
  /// is finished or stopped. Throws [VoiceException] when the device has no
  /// voice for the language.
  Future<void> speak(String text);

  Future<void> stop();
}

/// One result of dictation.
class DictationResult {
  const DictationResult(this.text, {required this.isFinal});
  final String text;
  final bool isFinal;
}

/// Turns speech into text.
abstract class Dictation {
  /// Asks for the microphone and checks the device can recognise speech.
  /// False when it cannot (permission refused, no recogniser installed).
  Future<bool> initialize();

  /// The recognition locale ids the device offers.
  Future<List<String>> locales();

  /// Starts listening; [onResult] gets partial and final text, [onEnd] is
  /// called when listening stopped (with an error message if it failed).
  Future<void> listen({
    required String localeId,
    required void Function(DictationResult result) onResult,
    required void Function(String? error) onEnd,
  });

  Future<void> stop();
  bool get listening;
}

/// The device's own text-to-speech engine (`flutter_tts`).
class DeviceTextToSpeech implements TextToSpeech {
  DeviceTextToSpeech() : _tts = FlutterTts();

  final FlutterTts _tts;
  final _speaking = ValueNotifier<bool>(false);
  var _run = 0;
  String? _language;

  @override
  ValueListenable<bool> get speaking => _speaking;

  @override
  Future<void> speak(String text) async {
    final pieces = VoiceText.split(text);
    if (pieces.isEmpty) return;
    final run = ++_run;
    _speaking.value = true;
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.setSpeechRate(0.45);
      for (final piece in pieces) {
        if (run != _run) break;
        await _use(VoiceText.languageOf(piece));
        await _tts.speak(piece);
      }
    } finally {
      if (run == _run) _speaking.value = false;
    }
  }

  Future<void> _use(AiLanguage language) async {
    final wanted = language == AiLanguage.ar ? 'ar' : 'en';
    if (_language == wanted) return;
    for (final tag in VoiceText.localesFor(language)) {
      final ok = await _tts.isLanguageAvailable(tag);
      if (ok == true || ok == 1) {
        await _tts.setLanguage(tag);
        _language = wanted;
        return;
      }
    }
    throw VoiceException(
      language == AiLanguage.ar
          ? 'No Arabic voice is installed on this device. Install one in the '
                'system text-to-speech settings.'
          : 'No English voice is installed on this device.',
    );
  }

  @override
  Future<void> stop() async {
    _run++;
    _speaking.value = false;
    await _tts.stop();
  }
}

/// The device's speech recogniser (`speech_to_text`).
class DeviceDictation implements Dictation {
  final _stt = stt.SpeechToText();
  var _ready = false;
  void Function(String? error)? _onEnd;
  String? _lastError;

  @override
  bool get listening => _stt.isListening;

  @override
  Future<bool> initialize() async {
    if (_ready) return true;
    _ready = await _stt.initialize(
      onError: (e) {
        _lastError = e.errorMsg;
      },
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          final end = _onEnd;
          _onEnd = null;
          final error = _lastError;
          _lastError = null;
          // Silence and "no match" are normal ends, not failures.
          final fatal =
              error != null &&
              !error.contains('no_match') &&
              !error.contains('speech_timeout');
          end?.call(fatal ? error : null);
        }
      },
    );
    return _ready;
  }

  @override
  Future<List<String>> locales() async => [
    for (final l in await _stt.locales()) l.localeId,
  ];

  @override
  Future<void> listen({
    required String localeId,
    required void Function(DictationResult result) onResult,
    required void Function(String? error) onEnd,
  }) async {
    _onEnd = onEnd;
    _lastError = null;
    await _stt.listen(
      localeId: localeId,
      listenFor: const Duration(minutes: 5),
      pauseFor: const Duration(seconds: 5),
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        listenMode: stt.ListenMode.dictation,
        cancelOnError: false,
      ),
      onResult: (r) =>
          onResult(DictationResult(r.recognizedWords, isFinal: r.finalResult)),
    );
  }

  @override
  Future<void> stop() async {
    _onEnd = null;
    await _stt.stop();
  }
}

final textToSpeechProvider = Provider<TextToSpeech>((ref) {
  final tts = DeviceTextToSpeech();
  ref.onDispose(tts.stop);
  return tts;
});

final dictationProvider = Provider<Dictation>((ref) {
  final dictation = DeviceDictation();
  ref.onDispose(dictation.stop);
  return dictation;
});
