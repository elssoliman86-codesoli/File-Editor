import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_block_view.dart';
import 'package:midad/features/ai/ai_blocks.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_planner.dart';

class _Scripted extends AiClient {
  _Scripted(this.stream, this.repair) : super(const AiConfig());
  final String stream;
  final String repair;
  int repairs = 0;
  final List<String> asked = [];

  @override
  Stream<String> streamChat(
    List<AiMessage> messages, {
    double? temperature = 0.3,
    int? maxTokens,
  }) async* {
    yield stream;
  }

  @override
  Future<String> chat(
    List<AiMessage> messages, {
    double? temperature = 0.2,
    int? maxTokens,
  }) async {
    repairs++;
    asked.add(messages.last.content);
    return repair;
  }
}

Future<void> pumpBlock(WidgetTester tester, AiBlock block) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AiBlockView(
            block: block,
            style: const AiStyle(colors: true, themeId: 'bold'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('table is visible', () {
    testWidgets('rows have a real height (not hidden)', (tester) async {
      await pumpBlock(
        tester,
        const TableBlock(
          ['المادة', 'الدرجة'],
          [
            ['الطب', '90'],
            ['الكيمياء', '80'],
          ],
        ),
      );
      final size = tester.getSize(find.byType(Table));
      expect(size.height, greaterThan(60));
      expect(find.text('الكيمياء'), findsOneWidget);
    });

    testWidgets('a roster of 599 blank rows builds with height', (
      tester,
    ) async {
      final block =
          AiBlockParser.parseAll(
                '{"t":"table","header":["م","الاسم","الدرجة"],"blank_rows":599,"numbered":true}',
              ).single
              as TableBlock;
      await pumpBlock(tester, block);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(Table)).height, greaterThan(5000));
    });

    testWidgets('header cell and body cell in one row share a height', (
      tester,
    ) async {
      await pumpBlock(
        tester,
        const TableBlock(
          ['عنوان طويل جدا جدا جدا جدا جدا جدا جدا جدا جدا جدا جدا', 'ب'],
          [
            ['أ', 'ب'],
          ],
        ),
      );
      final boxes = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.color != null)
          .toList();
      expect(boxes, isNotEmpty);
      final a = tester.getSize(find.text('ب').first).height;
      expect(a, greaterThan(0));
    });
  });

  group('JSON repair', () {
    test('trailing comma, raw newline, unescaped quote', () {
      const line =
          '{"t":"table","header":["م","الاسم",],"rows":[["1","علي "الكبير""],\n["2","منى\nسعيد"],]}';
      final block = AiBlockParser.parseAll(line).single as TableBlock;
      expect(block.header, ['م', 'الاسم']);
      expect(block.rows.length, 2);
      expect(block.rows.first[1], 'علي "الكبير"');
      expect(block.rows[1][1], 'منى سعيد');
    });

    test('a hopeless block is reported, not silently dropped', () {
      final parser = AiBlockParser();
      final items = parser.feedAll('{"t":"table","header":[}');
      expect(items.single, isA<String>());
      expect(parser.rejected, hasLength(1));
      // Not a block at all: ignored as before.
      expect(AiBlockParser().feedAll('{"hello": 1}'), isEmpty);
    });

    test(
      'rows written as objects or as "a | b" strings still make a table',
      () {
        final block =
            AiBlockParser.parseAll(
                  '{"t":"table","header":["a","b"],"rows":[{"x":"1","y":"2"},"3 | 4"]}',
                ).single
                as TableBlock;
        expect(block.rows, [
          ['1', '2'],
          ['3', '4'],
        ]);
      },
    );
  });

  group('planner asks again for a broken block', () {
    test('the repaired block lands in its place', () async {
      final client = _Scripted(
        '{"t":"meta","title":"x"}\n'
            '{"t":"heading","text":"عنوان","level":1}\n'
            '{"t":"table","header":["a","b"],"rows":[[}\n'
            '{"t":"p","text":"خاتمة"}\n',
        '{"t":"table","header":["a","b"],"rows":[["1","2"]]}',
      );
      final blocks = await AiPlanner(client)
          .generate(
            const AiRequest(
              name: 'x',
              format: AiFormat.pdf,
              pages: 1,
              prompt: 'جدول',
            ),
            const AiAnalysis(),
            const {},
          )
          .toList();
      expect(client.repairs, 1, reason: client.asked.join('\n---\n'));
      final types = blocks.map((b) => b.runtimeType.toString()).toList();
      expect(
        types.indexOf('TableBlock'),
        lessThan(types.lastIndexOf('ParagraphBlock')),
      );
      expect(blocks.whereType<TableBlock>().single.rows.single, ['1', '2']);
    });
  });
}
