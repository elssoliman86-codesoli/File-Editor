import 'dart:convert';

import 'package:docx_engine/docx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_blocks.dart';
import 'package:midad/features/ai/ai_diagram.dart';
import 'package:midad/features/ai/ai_render.dart';
import 'package:midad/features/ai/ai_render_pdf.dart';

List<AiBlock> sample() => AiBlockParser.parseAll('''
{"t":"meta","title":"تكليف","lang":"ar","dir":"rtl","accent":"#0F766E"}
{"t":"cover","lines":[{"text":"جامعة القاهرة","size":20,"bold":true},{"text":"كلية الحاسبات","size":16}]}
{"t":"pagebreak"}
{"t":"h","level":1,"text":"مقدمة"}
{"t":"p","text":"هذا **نص** تجريبي طويل بما يكفي.","align":"justify"}
{"t":"list","ordered":true,"items":["الأول","الثاني"]}
{"t":"table","header":["#","الصنف","الكمية","السعر","الإجمالي"],"rows":[["1","قلم","2","10","=C2*D2"],["","","","المجموع","=SUM(E2:E2)"]],"total_rows":1}
{"t":"box","title":"تنبيه","text":"فكرة مهمة"}
{"t":"slide","title":"شريحة","bullets":["نقطة 1","نقطة 2"]}
{"t":"sources","items":["ويكيبيديا - https://ar.wikipedia.org"]}
''');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Word: operations survive a real DOCX round trip with the table', () {
    const style = AiStyle(colors: true, accent: '#0F766E');
    final ops = AiRender.word(sample(), style);
    expect(ops.last['insert'], isA<String>());
    expect(
      ops.any(
        (o) =>
            o['attributes'] is Map && (o['attributes'] as Map)['header'] == 1,
      ),
      isTrue,
    );
    final bytes = const DocxEngine().save(ops).bytes;
    final reopened = const DocxEngine().open(bytes);
    final tables = reopened.operations
        .where(
          (o) =>
              o['insert'] is Map &&
              (o['insert'] as Map).containsKey('midad-table'),
        )
        .toList();
    expect(tables, isNotEmpty);
    final first = jsonDecode(
      (tables.first['insert'] as Map)['midad-table'] as String,
    );
    // The formula result (2 × 10) was written by the app.
    expect(jsonEncode(first), contains('20'));
  });

  test('Markdown and text keep tables and computed totals', () {
    const style = AiStyle();
    final md = AiRender.markdown(sample(), style);
    expect(md, contains('| # | الصنف |'));
    expect(md, contains('| 20 |'));
    expect(md, contains('# مقدمة'));
    final txt = AiRender.plainText(sample(), style);
    expect(txt, contains('المجموع'));
    expect(txt, isNot(contains('**')));
  });

  testWidgets('diagram renders a PNG', (tester) async {
    final block = DiagramBlock(
      nodes: const ['A', 'B', 'C'],
      edges: const [('A', 'B'), ('A', 'C')],
    );
    final bytes = (await tester.runAsync(
      () => AiDiagram.render(block, rtl: true),
    ))!;
    expect(bytes.sublist(1, 4), utf8.encode('PNG'));
  });

  testWidgets('PDF is produced with a cover, flow pages and slides', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () =>
          AiPdf.build(sample(), const AiStyle(colors: true, accent: '#0F766E')),
    ))!;
    expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(2000));
  });
}
