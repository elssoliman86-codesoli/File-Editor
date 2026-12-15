import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_edit_adapters.dart';
import 'package:midad/features/ai/chat/ai_retriever.dart';

List<AiParagraph> paragraphsOf(String text) =>
    AiRetriever.paragraphs(textToItems(text));

void main() {
  group('paragraphs', () {
    test('are numbered, empty lines skipped', () {
      final all = paragraphsOf('أول\n\n  \nثاني\nثالث');
      expect(all.map((p) => p.number), [1, 2, 3]);
      expect(all.map((p) => p.text), ['أول', 'ثاني', 'ثالث']);
      expect(all.first.label, '¶1');
    });

    test('PDF page markers give the page and are not paragraphs', () {
      final all = paragraphsOf('--- 1 ---\nأول\n--- 2 ---\nثاني');
      expect(all.length, 2);
      expect(all[0].page, 1);
      expect(all[1].page, 2);
      expect(all[1].label, 'p.2 ¶2');
    });

    test('a very long paragraph is clipped', () {
      final all = paragraphsOf('x' * 5000);
      expect(all.single.text.length, AiRetriever.maxParagraphChars + 1);
    });
  });

  group('select', () {
    final lines = [
      for (var i = 1; i <= 500; i++)
        'The paragraph number $i is about weather.',
    ];

    test('a short document is sent whole', () {
      final all = paragraphsOf('a\nb\nc');
      expect(AiRetriever.select(all, 'anything', budget: 1000), all);
    });

    test('a long one keeps the matches, their neighbours and the opening', () {
      final copy = [...lines];
      copy[299] = 'The warehouse rent is 90000 per year.';
      final all = paragraphsOf(copy.join('\n'));
      final shown = AiRetriever.select(all, 'What is the rent?', budget: 3000);
      final numbers = shown.map((p) => p.number).toList();
      expect(numbers, containsAll([1, 299, 300, 301]));
      expect(numbers, orderedEquals([...numbers]..sort()));
      expect(AiRetriever.size(shown), lessThanOrEqualTo(3000));
      final text = AiRetriever.render(shown, all);
      expect(text, contains('[¶300] The warehouse rent'));
      expect(text, contains('[… paragraphs left out …]'));
    });

    test('Arabic words match despite the article and spelling', () {
      final copy = [
        for (var i = 1; i <= 500; i++) 'هذه الفقرة رقم $i عن الطقس والمناخ.',
      ];
      copy[99] = 'قيمة الإيجار السنوي للمخزن 90000 جنيه.';
      final all = paragraphsOf(copy.join('\n'));
      final shown = AiRetriever.select(all, 'كم ايجار المخزن؟', budget: 3000);
      expect(shown.map((p) => p.number), contains(100));
    });

    test('a general request spreads over the whole document', () {
      final all = paragraphsOf(lines.join('\n'));
      final shown = AiRetriever.select(all, 'summarise', budget: 4000);
      expect(shown.last.number, greaterThan(400));
      expect(shown.length, greaterThan(10));
      expect(AiRetriever.size(shown), lessThanOrEqualTo(4000));
    });

    test('the selection is always included', () {
      final all = paragraphsOf(lines.join('\n'));
      final forced = all[250].itemId;
      final shown = AiRetriever.select(
        all,
        'weather',
        budget: 2000,
        forced: {forced},
      );
      expect(shown.map((p) => p.itemId), contains(forced));
    });
  });

  group('chunks', () {
    test('cover every paragraph once, in order', () {
      final all = paragraphsOf(
        [for (var i = 1; i <= 300; i++) 'line $i of a long text'].join('\n'),
      );
      final chunks = AiRetriever.chunks(all, maxChars: 1000);
      expect(chunks.length, greaterThan(3));
      expect(chunks.expand((c) => c).map((p) => p.number), [
        for (var i = 1; i <= 300; i++) i,
      ]);
      for (final c in chunks) {
        expect(AiRetriever.size(c), lessThanOrEqualTo(1000));
      }
    });
  });

  group('sources', () {
    final all = paragraphsOf('a\nb\nc\nd\ne\nf');

    test('citations in several forms are found once, in order', () {
      final sources = AiRetriever.sources(
        'x [¶3] y [p.2 ¶5] z [¶3] w [¶1-2]',
        all,
      );
      expect(sources.map((s) => s.paragraph.number), [3, 5, 1, 2]);
    });

    test('a paragraph that does not exist is ignored', () {
      expect(AiRetriever.sources('[¶0] [¶7] [¶99]', all), isEmpty);
    });
  });
}
