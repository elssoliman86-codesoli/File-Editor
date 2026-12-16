import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/strategy/ai_task_detector.dart';
import 'package:midad/features/voice/voice_services.dart';
import 'package:midad/features/voice/voice_text.dart';
import 'package:midad/features/voice/voice_ui.dart';
import 'package:midad/l10n/app_localizations.dart';

class _Speech implements TextToSpeech {
  final spoken = <String>[];
  final _speaking = ValueNotifier<bool>(false);
  Completer<void>? _done;
  Object? failWith;
  bool hold = false;

  @override
  ValueListenable<bool> get speaking => _speaking;

  @override
  Future<void> speak(String text) async {
    if (failWith != null) throw failWith!;
    spoken.add(text);
    _speaking.value = true;
    if (hold) {
      _done = Completer<void>();
      await _done!.future;
    }
    _speaking.value = false;
  }

  @override
  Future<void> stop() async {
    _speaking.value = false;
    _done?.complete();
  }
}

class _Mic implements Dictation {
  bool ok = true;
  List<String> offered = ['ar_EG', 'en_US'];
  String? usedLocale;
  int starts = 0;
  void Function(DictationResult)? _onResult;
  void Function(String?)? _onEnd;
  bool _listening = false;

  @override
  bool get listening => _listening;

  @override
  Future<bool> initialize() async => ok;

  @override
  Future<List<String>> locales() async => offered;

  @override
  Future<void> listen({
    required String localeId,
    required void Function(DictationResult result) onResult,
    required void Function(String? error) onEnd,
  }) async {
    usedLocale = localeId;
    starts++;
    _listening = true;
    _onResult = onResult;
    _onEnd = onEnd;
  }

  @override
  Future<void> stop() async {
    _listening = false;
    _onEnd = null;
  }

  void say(String text, {bool isFinal = false}) =>
      _onResult!(DictationResult(text, isFinal: isFinal));

  /// The recogniser stops by itself after a pause.
  void pause([String? error]) {
    final end = _onEnd;
    _onEnd = null;
    _listening = false;
    end?.call(error);
  }
}

Widget app(Widget home, List<Override> overrides, {Locale? locale}) =>
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        locale: locale ?? const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(body: home),
      ),
    );

void main() {
  group('VoiceText.split', () {
    test('short text stays whole', () {
      expect(VoiceText.split('Hello there.'), ['Hello there.']);
    });

    test('long text is cut at sentence ends, nothing lost', () {
      final text = List.generate(
        40,
        (i) => 'Sentence number $i is here.',
      ).join(' ');
      final parts = VoiceText.split(text, max: 200);
      expect(parts.length, greaterThan(4));
      for (final p in parts) {
        expect(p.length, lessThanOrEqualTo(200));
        expect(p.endsWith('.'), isTrue);
      }
      expect(parts.join(' '), text);
    });

    test('Arabic question marks and new lines count as ends', () {
      final parts = VoiceText.split('كيف حالك؟ أنا بخير\nشكرا', max: 12);
      expect(parts, ['كيف حالك؟', 'أنا بخير', 'شكرا']);
    });

    test('one huge sentence is cut at spaces', () {
      final text = List.filled(100, 'word').join(' ');
      final parts = VoiceText.split(text, max: 50);
      expect(parts.every((p) => p.length <= 50), isTrue);
      expect(parts.join(' ').replaceAll(RegExp(r'\s+'), ' '), text);
    });

    test('empty input gives nothing to read', () {
      expect(VoiceText.split('  \n '), isEmpty);
    });
  });

  group('VoiceText languages', () {
    test('each piece is read in its own language', () {
      expect(VoiceText.languageOf('مرحبا بكم في المستند'), AiLanguage.ar);
      expect(VoiceText.languageOf('Welcome to the document'), AiLanguage.en);
    });

    test('the recognition locale comes from what the device offers', () {
      expect(
        VoiceText.pickLocale(['en_US', 'ar_SA', 'ar_EG'], AiLanguage.ar),
        'ar_EG',
      );
      expect(VoiceText.pickLocale(['ar-SA', 'en-GB'], AiLanguage.ar), 'ar-SA');
      expect(VoiceText.pickLocale(['en_GB', 'en_US'], AiLanguage.en), 'en_US');
      expect(VoiceText.pickLocale(['fr_FR'], AiLanguage.ar), isNull);
      expect(VoiceText.pickLocale(['ar'], AiLanguage.ar), 'ar');
    });
  });

  group('read aloud', () {
    testWidgets('reads the text and shows a bar that disappears at the end', (
      tester,
    ) async {
      final tts = _Speech();
      await tester.pumpWidget(
        app(
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => readAloud(context, ref, 'Hello world'),
              child: const Text('go'),
            ),
          ),
          [textToSpeechProvider.overrideWithValue(tts)],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(tts.spoken, ['Hello world']);
      expect(find.text('Reading aloud…'), findsNothing);
    });

    testWidgets('while reading, the bar has Stop; nothing to read is said', (
      tester,
    ) async {
      final tts = _Speech()..hold = true;
      await tester.pumpWidget(
        app(
          Consumer(
            builder: (context, ref, _) => Column(
              children: [
                TextButton(
                  onPressed: () => readAloud(context, ref, 'Long text'),
                  child: const Text('go'),
                ),
                TextButton(
                  onPressed: () => readAloud(context, ref, '   '),
                  child: const Text('empty'),
                ),
              ],
            ),
          ),
          [textToSpeechProvider.overrideWithValue(tts)],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Reading aloud…'), findsOneWidget);
      expect(tts.speaking.value, isTrue);
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(tts.speaking.value, isFalse);
      expect(find.text('Reading aloud…'), findsNothing);

      await tester.tap(find.text('empty'));
      await tester.pumpAndSettle();
      expect(find.text('There is no text to read.'), findsOneWidget);
      expect(tts.spoken.length, 1);
    });

    testWidgets('a missing voice is explained', (tester) async {
      final tts = _Speech()
        ..failWith = const VoiceException('No Arabic voice.');
      await tester.pumpWidget(
        app(
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => readAloud(context, ref, 'مرحبا'),
              child: const Text('go'),
            ),
          ),
          [textToSpeechProvider.overrideWithValue(tts)],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('No Arabic voice.'), findsOneWidget);
    });
  });

  group('dictation sheet', () {
    Future<void> open(
      WidgetTester tester,
      _Mic mic,
      List<String> inserted, {
      Locale locale = const Locale('en'),
    }) async {
      await tester.pumpWidget(
        app(DictationSheet(onInsert: inserted.add), [
          dictationProvider.overrideWithValue(mic),
        ], locale: locale),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('words appear while speaking and are inserted when accepted', (
      tester,
    ) async {
      final mic = _Mic();
      final inserted = <String>[];
      await open(tester, mic, inserted);
      await tester.tap(find.byKey(const ValueKey('dictation-toggle')));
      await tester.pumpAndSettle();
      expect(mic.usedLocale, 'en_US');
      mic.say('hello', isFinal: false);
      await tester.pump();
      mic.say('hello world', isFinal: true);
      await tester.pump();
      expect(find.text('hello world'), findsOneWidget);
      // A pause: the recogniser ends and is started again, text is kept.
      mic.pause();
      await tester.pumpAndSettle();
      expect(mic.starts, 2);
      mic.say('how are you', isFinal: true);
      await tester.pump();
      expect(find.text('hello world how are you'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dictation-insert')));
      await tester.pumpAndSettle();
      expect(inserted, ['hello world how are you']);
      expect(mic.listening, isFalse);
    });

    testWidgets('Arabic UI listens in the Arabic locale; text can be fixed', (
      tester,
    ) async {
      final mic = _Mic();
      final inserted = <String>[];
      await open(tester, mic, inserted, locale: const Locale('ar'));
      await tester.tap(find.byKey(const ValueKey('dictation-toggle')));
      await tester.pumpAndSettle();
      expect(mic.usedLocale, 'ar_EG');
      mic.say('مرحبا بكم', isFinal: true);
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('dictation-text')),
        'أهلا بكم',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('dictation-insert')));
      await tester.pumpAndSettle();
      expect(inserted, ['أهلا بكم']);
    });

    testWidgets('no recogniser or permission gives a message, no crash', (
      tester,
    ) async {
      final mic = _Mic()..ok = false;
      await open(tester, mic, []);
      await tester.tap(find.byKey(const ValueKey('dictation-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dictation-error')), findsOneWidget);
      expect(mic.starts, 0);
    });

    testWidgets('a language the device lacks is explained', (tester) async {
      final mic = _Mic()..offered = ['en_US'];
      await open(tester, mic, [], locale: const Locale('ar'));
      await tester.tap(find.byKey(const ValueKey('dictation-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dictation-error')), findsOneWidget);
      expect(mic.starts, 0);
    });

    testWidgets('a recogniser error stops listening and shows it', (
      tester,
    ) async {
      final mic = _Mic();
      await open(tester, mic, []);
      await tester.tap(find.byKey(const ValueKey('dictation-toggle')));
      await tester.pumpAndSettle();
      mic.pause('error_network');
      await tester.pumpAndSettle();
      expect(find.text('error_network'), findsOneWidget);
      expect(mic.starts, 1);
    });

    testWidgets('nothing can be inserted before something is said', (
      tester,
    ) async {
      await open(tester, _Mic(), []);
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('dictation-insert')),
      );
      expect(button.onPressed, isNull);
    });
  });
}
