import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/preferences/ai_preferences.dart';
import 'package:midad/features/ai/strategy/ai_prompt_strategy.dart';
import 'package:midad/features/ai/strategy/ai_task_detector.dart';
import 'package:midad/features/ai/strategy/ai_temperature_strategy.dart';

void main() {
  const detector = AiTaskDetector();

  group('task detection (Arabic)', () {
    final cases = <String, AiTask>{
      'ترجم النص ده': AiTask.translation,
      'ترجمة الفقرة دي للانجليزية': AiTask.translation,
      'حل المسألة دي بالخطوات': AiTask.problemSolving,
      'احسب 25 × 4 + 10': AiTask.problemSolving,
      'لخص الملف': AiTask.summarization,
      'اختصر لي الفقرة الثانية': AiTask.summarization,
      'ابحث عن أفضل طرق المذاكرة': AiTask.research,
      'حسن صياغة الكلام ده': AiTask.rewriting,
      'أعد صياغة هذه الجملة': AiTask.rewriting,
      'صحح الأخطاء الإملائية': AiTask.rewriting,
      'اشرح لي الفكرة': AiTask.explanation,
      'وضح لي معنى الاقتصاد': AiTask.explanation,
      'مرحبا كيف حالك': AiTask.general,
      'ما هي عاصمة فرنسا؟': AiTask.general,
    };
    cases.forEach((text, task) {
      test(text, () => expect(detector.detect(text).task, task));
    });

    test('diacritics and alef variants do not matter', () {
      expect(detector.detect('لَخِّصْ المقال').task, AiTask.summarization);
      expect(detector.detect('إشرح الدرس').task, AiTask.explanation);
    });
  });

  group('task detection (English)', () {
    final cases = <String, AiTask>{
      'Translate this paragraph to Arabic': AiTask.translation,
      'Solve the equation 3x + 5 = 20': AiTask.problemSolving,
      'Summarize the report': AiTask.summarization,
      'Research the best note taking methods': AiTask.research,
      'Rewrite this sentence to sound more formal': AiTask.rewriting,
      'Please proofread my text': AiTask.rewriting,
      'Explain how a loan works': AiTask.explanation,
      'Hello there': AiTask.general,
      'What is the capital of France?': AiTask.general,
    };
    cases.forEach((text, task) {
      test(text, () => expect(detector.detect(text).task, task));
    });
  });

  group('language, intent and overrides', () {
    test('language is read from the script', () {
      expect(detector.detect('لخص الملف').language, AiLanguage.ar);
      expect(detector.detect('Summarize it').language, AiLanguage.en);
      expect(AiTaskDetector.languageOf('مرحبا hello'), AiLanguage.ar);
    });

    test('editing verbs make an edit, questions stay questions', () {
      expect(detector.detect('أضف فقرة عن الميزانية').intent, AiIntent.edit);
      expect(
        detector.detect('Add a paragraph about budget').intent,
        AiIntent.edit,
      );
      expect(detector.detect('حسن صياغة الكلام ده').intent, AiIntent.edit);
      expect(detector.detect('لخص الملف').intent, AiIntent.ask);
      expect(detector.detect('اشرح لي الفكرة').intent, AiIntent.ask);
    });

    test(
      'translating a selection edits it, without a selection it answers',
      () {
        expect(detector.detect('ترجم النص ده').intent, AiIntent.ask);
        expect(
          detector.detect('ترجم النص ده', hasSelection: true).intent,
          AiIntent.edit,
        );
      },
    );

    test('the user can force task and intent', () {
      final forced = detector.detect(
        'لخص الملف',
        forcedTask: AiTask.translation,
        forcedIntent: AiIntent.edit,
      );
      expect(forced.task, AiTask.translation);
      expect(forced.intent, AiIntent.edit);
      expect(forced.byUser, isTrue);
    });

    test('a request for a whole new file is pointed to the generator', () {
      expect(
        detector.detect('اعمل لي ملف pdf عن الطب').documentRequest,
        isTrue,
      );
      expect(
        detector.detect('Create a new report about sales').documentRequest,
        isTrue,
      );
      expect(detector.detect('لخص الملف').documentRequest, isFalse);
    });
  });

  group('prompts', () {
    const strategy = AiPromptStrategy();
    const prefs = AiPreferences();

    test('every task has its own instructions', () {
      final blocks = {for (final t in AiTask.values) t: strategy.taskBlock(t)};
      expect(blocks.values.toSet().length, AiTask.values.length);
      expect(blocks[AiTask.translation], contains('no explanations'));
      expect(blocks[AiTask.problemSolving], contains('check the final answer'));
      expect(blocks[AiTask.summarization], contains('repetition'));
      expect(blocks[AiTask.research], contains('Never invent citations'));
      expect(blocks[AiTask.rewriting], contains('original meaning'));
      expect(blocks[AiTask.general], contains('Do not force'));
    });

    test('research mentions search only when it is enabled', () {
      expect(
        strategy.taskBlock(AiTask.research, searchEnabled: true),
        contains('search results'),
      );
      expect(
        strategy.taskBlock(AiTask.research),
        contains('no live web access'),
      );
    });

    test('chat prompts never ask for JSON blocks', () {
      for (final task in AiTask.values) {
        final text = strategy.system(
          task: task,
          prefs: prefs,
          language: AiLanguage.en,
        );
        expect(text, contains('Never answer with JSON, NDJSON'));
        expect(text, isNot(contains('"t":')));
        expect(text, isNot(contains('NDJSON block')));
      }
    });

    test('language rule follows the user', () {
      expect(
        strategy.system(
          task: AiTask.general,
          prefs: prefs,
          language: AiLanguage.ar,
        ),
        contains('writes Arabic'),
      );
      expect(
        strategy.system(
          task: AiTask.general,
          prefs: prefs,
          language: AiLanguage.en,
        ),
        contains('writes English'),
      );
    });

    test('mode and every preference reach the prompt', () {
      final base = strategy.system(
        task: AiTask.general,
        prefs: prefs,
        language: AiLanguage.en,
      );
      for (final mode in AiResponseMode.values) {
        final text = strategy.system(
          task: AiTask.general,
          prefs: prefs.copyWith(mode: mode),
          language: AiLanguage.en,
        );
        expect(text, contains('RESPONSE MODE: ${mode.name}'));
        expect(text, contains(strategy.modeBlock(mode)));
      }
      final tweaks = <String, AiPreferences>{
        'detail': prefs.copyWith(detail: 5),
        'length': prefs.copyWith(length: 1),
        'formality': prefs.copyWith(formality: 5),
        'creativity': prefs.copyWith(creativity: 1),
        'depth': prefs.copyWith(depth: 5),
        'technical': prefs.copyWith(technical: 1),
      };
      tweaks.forEach((name, changed) {
        final text = strategy.system(
          task: AiTask.general,
          prefs: changed,
          language: AiLanguage.en,
        );
        expect(text, isNot(equals(base)), reason: name);
      });
    });

    test('an explicit mode wins over the saved one', () {
      final text = strategy.system(
        task: AiTask.general,
        prefs: prefs.copyWith(mode: AiResponseMode.concise),
        language: AiLanguage.en,
        modeOverride: AiResponseMode.analytical,
      );
      expect(text, contains('RESPONSE MODE: analytical'));
      expect(text, isNot(contains('RESPONSE MODE: concise')));
    });

    test('edit style carries the task, the mode and the preferences', () {
      final text = strategy.editStyle(
        task: AiTask.rewriting,
        prefs: prefs.copyWith(formality: 5),
        language: AiLanguage.ar,
      );
      expect(text, contains('Rewriting'));
      expect(text, contains('very formal'));
      expect(text, contains('Arabic'));
    });
  });

  group('temperature', () {
    const temps = AiTemperatureStrategy();
    const prefs = AiPreferences();

    test('default values per task', () {
      expect(temps.temperature(AiTask.translation, prefs), 0.15);
      expect(temps.temperature(AiTask.problemSolving, prefs), 0.15);
      expect(temps.temperature(AiTask.summarization, prefs), 0.25);
      expect(temps.temperature(AiTask.research, prefs), 0.30);
      expect(temps.temperature(AiTask.rewriting, prefs), 0.55);
      expect(temps.temperature(AiTask.general, prefs), 0.45);
    });

    test('creativity moves it inside safe limits', () {
      expect(
        temps.temperature(AiTask.general, prefs.copyWith(creativity: 5))!,
        greaterThan(0.45),
      );
      expect(
        temps.temperature(AiTask.general, prefs.copyWith(creativity: 1))!,
        lessThan(0.45),
      );
      // Precise tasks never get hot, whatever the slider says.
      expect(
        temps.temperature(AiTask.translation, prefs.copyWith(creativity: 5))!,
        lessThanOrEqualTo(0.35),
      );
      expect(
        temps.temperature(
          AiTask.problemSolving,
          prefs.copyWith(creativity: 5),
        )!,
        lessThanOrEqualTo(0.35),
      );
      for (final task in AiTask.values) {
        for (var level = 1; level <= 5; level++) {
          final value = temps.temperature(
            task,
            prefs.copyWith(creativity: level),
          )!;
          expect(value, inInclusiveRange(0.0, 1.0));
        }
      }
    });

    test('nothing is sent when the provider does not accept it', () {
      expect(
        temps.temperature(
          AiTask.general,
          prefs.copyWith(sendTemperature: false),
        ),
        isNull,
      );
    });
  });
}
