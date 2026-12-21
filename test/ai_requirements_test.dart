import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_planner.dart';
import 'package:midad/features/ai/ai_prompts.dart';

const _prompt =
    'بحث عن الذكاء الاصطناعي في التعليم. الشروط: بدون غلاف، '
    'ثلاثة أقسام فقط، كل قسم يبدأ بمثال، لا تضع مصادر';

AiPlanner _planner() => AiPlanner(
  AiClient(
    AiConfig(baseUrl: 'http://127.0.0.1:1/v1', apiKey: 'k', model: 'm'),
  ),
);

void main() {
  group('the conditions the user writes are kept', () {
    test('the analysis returns them, and the cover choice', () {
      final a = AiAnalysis.parse(
        '{"doc_type":"research","language":"ar","cover":false,'
        '"requirements":["بدون غلاف","ثلاثة أقسام فقط","",'
        '"لا تضع مصادر"]}',
      );
      expect(a.requirements, ['بدون غلاف', 'ثلاثة أقسام فقط', 'لا تضع مصادر']);
      expect(a.cover, isFalse);
      final none = AiAnalysis.parse('{"doc_type":"research"}');
      expect(none.requirements, isEmpty);
      expect(none.cover, isTrue);
    });

    test('the writer receives the request and each condition', () {
      const request = AiRequest(
        name: 'x',
        format: AiFormat.pdf,
        pages: 4,
        prompt: _prompt,
      );
      const analysis = AiAnalysis(
        docType: 'research',
        requirements: ['ثلاثة أقسام فقط', 'كل قسم يبدأ بمثال'],
        cover: false,
      );
      final text = _planner().baseUser(request, analysis, const {}, '', '');
      expect(text, contains(_prompt));
      expect(text, contains('REQUIREMENTS'));
      expect(text, contains('- ثلاثة أقسام فقط'));
      expect(text, contains('- كل قسم يبدأ بمثال'));
      expect(text, contains('- No cover page'));
    });

    test('no conditions means no empty section', () {
      const request = AiRequest(
        name: 'x',
        format: AiFormat.pdf,
        pages: 2,
        prompt: 'ملزمة',
      );
      final text = _planner().baseUser(
        request,
        const AiAnalysis(docType: 'notes'),
        const {},
        '',
        '',
      );
      expect(text, isNot(contains('REQUIREMENTS')));
    });

    test('the prompts say the conditions beat the default layouts', () {
      expect(AiPrompts.generationSystem, contains("THE USER'S CONDITIONS"));
      expect(AiPrompts.generationSystem, contains('override the default'));
      expect(AiPrompts.analysisSystem, contains('"requirements"'));
      expect(AiPrompts.outlineSystem, contains('REQUIREMENTS'));
    });
  });
}
