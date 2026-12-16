import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_edit.dart';
import 'package:midad/features/ai/ai_edit_adapters.dart';
import 'package:midad/features/ai/ai_editor.dart';
import 'package:midad/features/document_editor/table/table_model.dart';

class _FakeClient extends AiClient {
  _FakeClient(this.answers) : super(const AiConfig());
  final List<String> answers;
  int calls = 0;
  final List<List<AiMessage>> seen = [];

  @override
  Future<String> chat(
    List<AiMessage> messages, {
    double? temperature = 0.2,
    int? maxTokens,
  }) async {
    seen.add(messages);
    return answers[calls++ < answers.length ? calls - 1 : answers.length - 1];
  }
}

List<Map<String, dynamic>> sampleDoc({int rows = 4}) {
  final table = TableData.blank(rows, 2);
  table.rows[0][0] = table.rows[0][0].copyWith(text: 'الاسم');
  table.rows[0][1] = table.rows[0][1].copyWith(text: 'الحضور');
  return [
    {'insert': 'التقرير'},
    {
      'insert': '\n',
      'attributes': {'header': 1},
    },
    {'insert': 'مقدمة '},
    {
      'insert': 'مهمة',
      'attributes': {'bold': true},
    },
    {'insert': '\n'},
    {
      'insert': {kTableEmbed: table.toJson()},
    },
    {'insert': '\n'},
    {'insert': 'بند أول'},
    {
      'insert': '\n',
      'attributes': {'list': 'bullet'},
    },
  ];
}

void main() {
  group('plan parsing', () {
    test('takes the JSON object out of fences and chatter', () {
      final plan = AiEditPlan.parse(
        'Sure!\n```json\n{"summary":"تم","ops":[{"op":"delete","id":2}]}\n```',
      );
      expect(plan.summary, 'تم');
      expect(plan.ops.single['op'], 'delete');
    });

    test('rejects an answer without JSON', () {
      expect(() => AiEditPlan.parse('no idea'), throwsFormatException);
    });
  });

  group('sorting', () {
    test('Arabic names are ordered alphabetically, alef variants together', () {
      final names = ['يوسف', 'أحمد', 'ابراهيم', 'إسلام', 'بسمة', 'آية', 'سارة'];
      names.sort(compareCells);
      expect(names, [
        'ابراهيم',
        'أحمد',
        'إسلام',
        'آية',
        'بسمة',
        'سارة',
        'يوسف',
      ]);
    });

    test('numeric mode compares numbers, not text', () {
      final values = ['10', '9', '100'];
      values.sort((a, b) => compareCells(a, b, numeric: true));
      expect(values, ['9', '10', '100']);
    });
  });

  group('quill adapter', () {
    test('items: heading, paragraph, table, bullet', () {
      final items = quillToItems(sampleDoc());
      expect(items.map((i) => i.kind).toList(), [
        EditKind.line,
        EditKind.line,
        EditKind.table,
        EditKind.line,
      ]);
      expect(items[0].style, 'heading1');
      expect(items[1].text, 'مقدمة مهمة');
      expect(items[3].style, 'bullet');
    });

    test('nothing changed → operations come back identical', () {
      final doc = sampleDoc();
      final back = itemsToQuill(quillToItems(doc));
      expect(jsonEncode(back), jsonEncode(doc));
    });

    test('offsets follow the editor (embed counts as one)', () {
      final items = quillToItems(sampleDoc());
      final engine = AiEditEngine(items);
      // "التقرير\n" = 8 chars → the paragraph starts at 8.
      expect(items[1].start, 8);
      expect(engine.selectedIds(9, 12), [2]);
      expect(engine.selectedIds(0, 0), isEmpty);
    });
  });

  group('operations', () {
    AiEditEngine engineFor(List<Map<String, dynamic>> doc) =>
        AiEditEngine(quillToItems(doc));

    test('fill_column sorts the pasted names and grows the table', () {
      final engine = engineFor(sampleDoc(rows: 2));
      final result = engine.apply(
        AiEditPlan.parse(
          jsonEncode({
            'summary': 'ok',
            'ops': [
              {
                'op': 'fill_column',
                'table': 3,
                'col': 0,
                'values': ['يوسف', 'أحمد', 'سارة', 'بسمة'],
                'sort': 'asc',
              },
            ],
          }),
        ),
      );
      expect(result.applied, 1);
      final table = result.items[2].table!;
      expect(table.rowCount, 5);
      expect(table.rows.skip(1).map((r) => r[0].text).toList(), [
        'أحمد',
        'بسمة',
        'سارة',
        'يوسف',
      ]);
      expect(table.rows[0][0].text, 'الاسم');
      // The rebuilt delta carries the new table.
      final delta = itemsToQuill(result.items);
      expect(jsonEncode(delta), contains('أحمد'));
    });

    test('a big roster fits: 600 rows, sorted, header untouched', () {
      final engine = engineFor(sampleDoc(rows: 2));
      final names = [for (var i = 600; i > 0; i--) 'اسم $i'];
      final result = engine.apply(
        AiEditPlan('x', [
          {
            'op': 'fill_column',
            'table': 3,
            'col': 0,
            'values': names,
            'sort': 'asc',
            'numeric': false,
          },
        ]),
      );
      final table = result.items[2].table!;
      expect(table.rowCount, 601);
      expect(table.rows[1][0].text, 'اسم 1');
    });

    test('replace keeps heading and inline look; insert/delete/style work', () {
      final engine = engineFor(sampleDoc());
      final result = engine.apply(
        AiEditPlan('x', [
          {'op': 'replace', 'id': 1, 'text': 'التقرير النهائي'},
          {'op': 'insert_after', 'id': 2, 'text': 'سطر جديد\nسطر ثان'},
          {'op': 'set_style', 'id': 4, 'style': 'number'},
          {'op': 'delete', 'id': 4},
        ]),
      );
      expect(result.applied, 4);
      expect(result.items.map((i) => i.kind == EditKind.line ? i.text : 'T'), [
        'التقرير النهائي',
        'مقدمة مهمة',
        'سطر جديد',
        'سطر ثان',
        'T',
      ]);
      final delta = itemsToQuill(result.items);
      final heading = delta.firstWhere(
        (op) => op['insert'] == '\n' && op['attributes'] is Map,
      );
      expect((heading['attributes'] as Map)['header'], 1);
    });

    test('sort_rows reorders whole rows and keeps empty rows last', () {
      final table = TableData.blank(5, 2);
      table.rows[1][0] = table.rows[1][0].copyWith(text: 'ب');
      table.rows[1][1] = table.rows[1][1].copyWith(text: '1');
      table.rows[2][0] = table.rows[2][0].copyWith(text: 'أ');
      table.rows[2][1] = table.rows[2][1].copyWith(text: '2');
      final engine = AiEditEngine([EditItem.table(table)]);
      engine.apply(
        const AiEditPlan('x', [
          {'op': 'sort_rows', 'table': 1, 'col': 0, 'order': 'asc'},
        ]),
      );
      expect(table.rows[1][1].text, '2');
      expect(table.rows[2][1].text, '1');
      expect(table.rows[3][0].text, '');
    });

    test('add_column numbered, delete_rows empty, set_cells, replace_text', () {
      final table = TableData.blank(4, 2);
      table.rows[1][0] = table.rows[1][0].copyWith(text: 'سارة');
      final engine = AiEditEngine([
        EditItem.line('سارة هنا'),
        EditItem.table(table),
      ]);
      final result = engine.apply(
        const AiEditPlan('x', [
          {
            'op': 'add_column',
            'table': 2,
            'header': 'م',
            'numbered': true,
            'index': 0,
          },
          {
            'op': 'set_cells',
            'table': 2,
            'cells': [
              {'r': 1, 'c': 2, 'text': 'حاضر'},
            ],
          },
          {'op': 'replace_text', 'find': 'سارة', 'replace': 'ساره'},
        ]),
      );
      expect(result.skipped, isEmpty);
      expect(table.columnCount, 3);
      expect(table.rows[0][0].text, 'م');
      expect(table.rows[1].map((c) => c.text), ['1', 'ساره', 'حاضر']);
      expect(table.rowCount, 4);
      expect(engine.items[0].text, 'ساره هنا');
    });

    test('delete_rows with empty:true removes only blank body rows', () {
      final table = TableData.blank(4, 2);
      table.rows[1][0] = table.rows[1][0].copyWith(text: 'x');
      AiEditEngine([EditItem.table(table)]).apply(
        const AiEditPlan('x', [
          {'op': 'delete_rows', 'table': 1, 'empty': true},
        ]),
      );
      expect(table.rowCount, 2);
    });

    test('insert_table adds a real table', () {
      final engine = AiEditEngine([EditItem.line('عنوان')]);
      final result = engine.apply(
        const AiEditPlan('x', [
          {
            'op': 'insert_table',
            'after': 1,
            'rows': [
              ['أ', 'ب'],
              ['1', '2'],
            ],
          },
        ]),
      );
      expect(result.items.last.kind, EditKind.table);
      expect(result.items.last.table!.rows[1][1].text, '2');
    });

    test('bad operations are skipped, not fatal', () {
      final engine = engineFor(sampleDoc());
      final result = engine.apply(
        const AiEditPlan('x', [
          {'op': 'replace', 'id': 99, 'text': 'x'},
          {
            'op': 'fill_column',
            'table': 1,
            'col': 0,
            'values': ['a'],
          },
          {'op': 'dance'},
          {'op': 'delete', 'id': 1},
        ]),
      );
      expect(result.applied, 1);
      expect(result.skipped, hasLength(3));
    });
  });

  group('outline', () {
    test('a table of 600 empty rows is summarised, not dumped', () {
      final table = TableData.blank(601, 3);
      final engine = AiEditEngine([
        EditItem.line('عنوان'),
        EditItem.table(table),
      ]);
      final outline = engine.outline();
      expect(outline, contains('[2] TABLE 601 rows x 3 columns'));
      expect(outline, contains('completely empty'));
      expect(outline.length, lessThan(4000));
    });
  });

  group('plain text', () {
    test('round trip and multi-line replace', () {
      const text = 'one\ntwo\nthree\n';
      final engine = AiEditEngine(textToItems(text));
      expect(itemsToText(engine.items), text);
      engine.apply(
        const AiEditPlan('x', [
          {'op': 'replace', 'id': 2, 'text': '2a\n2b'},
          {'op': 'delete', 'id': 1},
        ]),
      );
      expect(itemsToText(engine.items), '2a\n2b\nthree\n');
    });
  });

  group('AiEditor', () {
    test('retries once when the answer is not JSON, then applies', () async {
      final client = _FakeClient([
        'sorry',
        '{"summary":"تم","ops":[{"op":"replace","id":1,"text":"جديد"}]}',
      ]);
      final engine = AiEditEngine(textToItems('قديم'));
      final result = await AiEditor(
        client,
      ).edit(engine, instruction: 'غيّر', documentName: 'a.txt', plain: true);
      expect(client.calls, 2);
      expect(result.applied, 1);
      expect(itemsToText(result.items), 'جديد');
      final user = client.seen.first.last.content;
      expect(user, contains('[1] قديم'));
      expect(user, contains('INSTRUCTION:\nغيّر'));
    });

    test('gives up with an error after two bad answers', () async {
      final client = _FakeClient(['no', 'still no']);
      expect(
        () => AiEditor(client).edit(
          AiEditEngine(textToItems('x')),
          instruction: 'y',
          documentName: 'a',
          plain: true,
        ),
        throwsA(isA<AiException>()),
      );
    });
  });
}
