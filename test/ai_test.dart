import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_blocks.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_diagram.dart';
import 'package:midad/features/ai/ai_planner.dart';
import 'package:midad/features/ai/ai_session.dart';

String sse(List<String> pieces) =>
    '${pieces.map((p) => 'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': p},
        },
      ],
    })}\n\n').join()}data: [DONE]\n\n';

void main() {
  group('block parser', () {
    test('reads one object per line, fences, chatter and split chunks', () {
      final parser = AiBlockParser();
      final out = <AiBlock>[
        ...parser.feed(
          'Sure!\n```json\n{"t":"meta","title":"بحث","dir":"rtl"}\n{"t":"h","lev',
        ),
        ...parser.feed('el":1,"text":"مقدمة {بين} أقواس"}\n'),
        ...parser.feed(
          '{"t":"p","text":"نص **غامق**"}\n{"t":"nope"}\n{bad json}\n```',
        ),
      ];
      expect(out.length, 3);
      expect(out[0], isA<MetaBlock>());
      expect((out[1] as HeadingBlock).text, 'مقدمة {بين} أقواس');
      expect(
        parseInline((out[2] as ParagraphBlock).text).any((r) => r.bold),
        isTrue,
      );
    });

    test('tables, lists and diagrams are validated', () {
      final blocks = AiBlockParser.parseAll(
        '{"t":"list","items":["a","","b"]}'
        '{"t":"diagram","nodes":["A"],"edges":[]}'
        '{"t":"diagram","nodes":["A","B"],"edges":[["A","B"]]}'
        '{"t":"image"}',
      );
      expect((blocks.first as ListBlock).items, ['a', 'b']);
      expect(blocks.length, 2); // one-node diagram and empty image dropped
    });
  });

  group('invoice maths is done by the app', () {
    test('line totals, subtotal, discount and net total', () {
      final table = TableBlock(
        const ['#', 'item', 'qty', 'price', 'total'],
        const [
          ['1', 'A', '2', '10', '=C2*D2'],
          ['2', 'B', '1', '5', '=C3*D3'],
          ['', '', '', 'Subtotal', '=SUM(E2:E3)'],
          ['', '', '', 'Discount', '=E4*0.10'],
          ['', '', '', 'Net', '=E4-E5'],
        ],
        totalRows: 3,
      ).toTableData(const AiStyle());
      String shown(int r) => table.rows[r][4].shown;
      expect(shown(1), '20');
      expect(shown(2), '5');
      expect(shown(3), '25');
      expect(shown(4), '2.50');
      expect(shown(5), '22.50');
    });
  });

  group('analysis', () {
    test('extracts JSON from prose and caps questions', () {
      final a = AiAnalysis.parse(
        'Here you go: {"doc_type":"Invoice","language":"ar","title":"فاتورة",'
        '"missing":[{"id":"company","label":"اسم الشركة"},'
        '{"id":"company","label":"dup"},{"label":"رقم التاجر","multiline":true}],'
        '"search_queries":[]} thanks',
      );
      expect(a.docType, 'invoice');
      expect(a.questions.map((q) => q.id), ['company', 'q2']);
      expect(a.questions.last.multiline, isTrue);
    });

    test('garbage means no questions, not a crash', () {
      expect(AiAnalysis.parse('no json').questions, isEmpty);
      expect(AiAnalysis.parse('{"missing": 5').questions, isEmpty);
    });
  });

  group('diagram layout', () {
    test('layers follow edges and survive cycles', () {
      final layers = AiDiagram.layout(
        ['A', 'B', 'C'],
        [('A', 'B'), ('B', 'C'), ('C', 'A')],
      );
      expect(layers.expand((l) => l).toSet(), {0, 1, 2});
      final chain = AiDiagram.layout(['A', 'B', 'C'], [('A', 'B'), ('B', 'C')]);
      expect(chain, [
        [0],
        [1],
        [2],
      ]);
    });
  });

  group('client and session against a local server', () {
    late HttpServer server;
    final bodies = <String>[];
    var mode = 'ok';

    String reply(String body) {
      final system =
          (jsonDecode(body)['messages'] as List).first['content'] as String;
      if (system.contains('planning step')) {
        return jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'doc_type': 'assignment',
                  'language': 'ar',
                  'title': 'تكليف',
                  'missing': [
                    {'id': 'student', 'label': 'اسم الطالب'},
                  ],
                  'search_queries': <String>[],
                }),
              },
            },
          ],
        });
      }
      return sse([
        '{"t":"meta","title":"تكليف","lang":"ar","dir":"rtl"}\n{"t":"cover","lines":[{"text":"جامعة القاهرة","size":20,"bold":true}]}\n',
        system.contains('revision engine')
            ? '{"t":"h","level":1,"text":"بعد التعديل"}\n'
            : '{"t":"h","level":1,"text":"مقدمة"}\n{"t":"image","query":"cairo"}\n{"t":"diagram","nodes":["A","B"],"edges":[["A","B"]]}\n',
        '{"t":"p","text":"نص"}',
      ]);
    }

    setUp(() async {
      bodies.clear();
      mode = 'ok';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        final response = request.response;
        void send(String text) => response.add(utf8.encode(text));
        if (mode == 'denied') {
          response.statusCode = 401;
          send('{"error":{"message":"bad key"}}');
        } else if (request.uri.path == '/v1/models') {
          send(
            jsonEncode({
              'data': [
                {'id': 'zeta'},
                {'id': 'alpha'},
              ],
            }),
          );
        } else if (request.uri.path == '/v1/chat/completions') {
          bodies.add(body);
          final text = reply(body);
          if (text.startsWith('data:')) {
            response.headers.contentType = ContentType('text', 'event-stream');
          }
          send(text);
        } else {
          response.statusCode = 404;
          send('{}');
        }
        await response.close();
      });
    });

    tearDown(() => server.close(force: true));

    AiConfig config([String suffix = '/v1']) => AiConfig(
      baseUrl: 'http://127.0.0.1:${server.port}$suffix',
      apiKey: 'k',
      model: 'alpha',
    );

    test('lists models, also when /v1 is missing from the Base URL', () async {
      expect(await AiClient(config()).listModels(), ['alpha', 'zeta']);
      expect(await AiClient(config('')).listModels(), ['alpha', 'zeta']);
    });

    test('a rejected key gives a readable error', () async {
      mode = 'denied';
      expect(
        AiClient(config()).listModels(),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('401'),
          ),
        ),
      );
    });

    test(
      'full run: one questions form, live blocks, photos off drops images',
      () async {
        final session = AiSession(
          planner: AiPlanner(AiClient(config())),
          request: const AiRequest(
            name: 'x',
            format: AiFormat.pdf,
            pages: 2,
            prompt: 'تكليف',
          ),
        );
        final phases = <AiPhase>[];
        session.addListener(() {
          if (phases.isEmpty || phases.last != session.phase)
            phases.add(session.phase);
          if (session.phase == AiPhase.asking) {
            session.submitAnswers({'student': 'أحمد علي'});
          }
        });
        await session.start();
        expect(session.error, isNull);
        expect(
          phases,
          containsAllInOrder([
            AiPhase.analyzing,
            AiPhase.asking,
            AiPhase.writing,
            AiPhase.done,
          ]),
        );
        expect(session.blocks.whereType<ImageBlock>(), isEmpty);
        expect(session.blocks.whereType<DiagramBlock>(), isEmpty);
        expect(session.blocks.whereType<CoverBlock>().length, 1);
        // The user's answer reached the writing prompt together with its label.
        expect(bodies.last, contains('أحمد علي'));
        expect(bodies.last, contains('اسم الطالب'));
        // The writing engine was told photos are off.
        expect(bodies.last, contains('IMAGES: off'));

        await session.revise('غيّر العنوان');
        expect(session.error, isNull);
        expect(session.blocks.whereType<HeadingBlock>().map((h) => h.text), [
          'بعد التعديل',
        ]);
      },
    );

    test('an unreachable key ends in failed, not a hang', () async {
      mode = 'denied';
      final session = AiSession(
        planner: AiPlanner(AiClient(config())),
        request: const AiRequest(
          name: 'x',
          format: AiFormat.txt,
          pages: 1,
          prompt: 'p',
        ),
      );
      await session.start();
      expect(session.phase, AiPhase.failed);
      expect('${session.error}', contains('401'));
    });
  });
}
