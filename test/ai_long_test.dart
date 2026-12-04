import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_attachment.dart';
import 'package:midad/features/ai/ai_blocks.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_planner.dart';
import 'package:midad/features/ai/ai_session.dart';
import 'package:midad/features/ai/ai_source_text.dart';

String sseWith(List<String> pieces, String finish) {
  final out = StringBuffer();
  for (final p in pieces) {
    out.write(
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': p},
            'finish_reason': null,
          },
        ],
      })}\n\n',
    );
  }
  out.write(
    'data: ${jsonEncode({
      'choices': [
        {'delta': <String, dynamic>{}, 'finish_reason': finish},
      ],
    })}\n\ndata: [DONE]\n\n',
  );
  return out.toString();
}

class Reply {
  const Reply(this.status, this.body, {this.stream = false});
  final int status;
  final String body;
  final bool stream;
}

void main() {
  group('long documents', () {
    late HttpServer server;
    final bodies = <Map<String, dynamic>>[];
    final replies = <Reply>[];

    setUp(() async {
      bodies.clear();
      replies.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        bodies.add(jsonDecode(body) as Map<String, dynamic>);
        final reply = replies.isEmpty
            ? const Reply(500, '{"error":"no more replies"}')
            : replies.removeAt(0);
        final response = request.response..statusCode = reply.status;
        if (reply.stream) {
          response.headers.contentType = ContentType('text', 'event-stream');
        }
        response.add(utf8.encode(reply.body));
        await response.close();
      });
    });

    tearDown(() => server.close(force: true));

    AiConfig config() => AiConfig(
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
      apiKey: 'k',
      model: 'm',
    );

    test('parses finish reasons and smaller token caps', () {
      expect(
        AiClient.parseFinishReason(
          '{"choices":[{"message":{"content":"x"},"finish_reason":"length"}]}',
        ),
        'length',
      );
      expect(
        AiClient.parseFinishReasonLine(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
        ),
        'stop',
      );
      expect(AiClient.parseFinishReasonLine('data: [DONE]'), isNull);
      const tooBig = AiException('max_tokens is too large', status: 400);
      expect(AiClient.smallerCap(tooBig, 12000), 6000);
      expect(AiClient.smallerCap(tooBig, 3000), 2048);
      expect(AiClient.smallerCap(tooBig, 2048), isNull);
      expect(AiClient.smallerCap(tooBig, null), isNull);
      expect(
        AiClient.smallerCap(const AiException('bad key', status: 401), 12000),
        isNull,
      );
      expect(const AiConfig().timeoutMinutes, 15);
      expect(const AiConfig(timeoutMinutes: 30).timeout.inMinutes, 30);
    });

    test('a refused max_tokens is retried with a smaller value', () async {
      replies
        ..add(
          const Reply(400, '{"error":{"message":"max_tokens is too large"}}'),
        )
        ..add(
          Reply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'تم'},
                  'finish_reason': 'stop',
                },
              ],
            }),
          ),
        );
      final text = await AiClient(config())
          .chat([const AiMessage('user', 'hi')], maxTokens: 12000);
      expect(text, 'تم');
      expect(bodies.map((b) => b['max_tokens']), [12000, 6000]);
    });

    test('a busy server is retried, a wrong key is not', () async {
      replies
        ..add(const Reply(503, '{"error":"busy"}'))
        ..add(const Reply(429, '{"error":"slow down"}'))
        ..add(
          Reply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'تم'},
                  'finish_reason': 'stop',
                },
              ],
            }),
          ),
        );
      final client = AiClient(
        config(),
        retryDelays: const [Duration.zero, Duration.zero],
      );
      expect(await client.chat([const AiMessage('user', 'hi')]), 'تم');
      expect(bodies.length, 3);

      replies
        ..clear()
        ..add(const Reply(401, '{"error":"bad key"}'))
        ..add(const Reply(200, '{}'));
      bodies.clear();
      await expectLater(
        AiClient(
          config(),
          retryDelays: const [Duration.zero],
        ).chat([const AiMessage('user', 'hi')]),
        throwsA(isA<AiException>()),
      );
      expect(bodies.length, 1);
    });

    test(
      'a big document is planned, then written section by section',
      () async {
        Reply sse(List<String> lines) =>
            Reply(200, sseWith(lines, 'stop'), stream: true);
        replies
          ..add(
            Reply(
              200,
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content': jsonEncode({
                        'sections': [
                          {
                            'title': 'الأول',
                            'pages': 3,
                            'points': ['أ'],
                          },
                          {'title': 'الثاني', 'pages': 3},
                        ],
                      }),
                    },
                    'finish_reason': 'stop',
                  },
                ],
              }),
            ),
          )
          ..add(
            sse([
              '{"t":"meta","title":"كبير","lang":"ar","dir":"rtl","theme":"ocean"}\n',
              '{"t":"h","level":1,"text":"الأول"}\n{"t":"p","text":"نص 1"}\n',
            ]),
          )
          ..add(
            sse([
              // Later sections must not repeat the meta line.
              '{"t":"meta","title":"مكرر"}\n',
              '{"t":"h","level":1,"text":"الثاني"}\n{"t":"p","text":"نص 2"}\n',
            ]),
          );
        final blocks = await AiPlanner(AiClient(config()))
            .generate(
              const AiRequest(
                name: 'x',
                format: AiFormat.pdf,
                pages: 14,
                prompt: 'تقرير',
              ),
              const AiAnalysis(docType: 'report'),
              const {},
            )
            .toList();
        expect(blocks.whereType<MetaBlock>().length, 1);
        expect(blocks.whereType<HeadingBlock>().map((h) => h.text), [
          'الأول',
          'الثاني',
        ]);
        expect(bodies.length, 3);
      },
    );

    test('a cut answer is continued from the last complete block', () async {
      replies
        ..add(
          Reply(
            200,
            sseWith([
              '{"t":"meta","title":"كبير","lang":"ar","dir":"rtl"}\n',
              '{"t":"h","level":1,"text":"أول"}\n{"t":"p","text":"cut he',
            ], 'length'),
            stream: true,
          ),
        )
        ..add(
          Reply(
            200,
            sseWith([
              '{"t":"meta","title":"مكرر"}\n{"t":"p","text":"آخر"}\n',
            ], 'stop'),
            stream: true,
          ),
        );
      final blocks = await AiPlanner(AiClient(config()))
          .generate(
            const AiRequest(
              name: 'x',
              format: AiFormat.txt,
              pages: 10,
              prompt: 'كبير',
            ),
            const AiAnalysis(),
            const {},
          )
          .toList();
      expect(blocks.map((b) => b.runtimeType.toString()), [
        'MetaBlock',
        'HeadingBlock',
        'ParagraphBlock',
      ]);
      expect((blocks.last as ParagraphBlock).text, 'آخر');
      final messages = bodies.last['messages'] as List;
      expect(messages[messages.length - 2]['role'], 'assistant');
      expect(
        messages[messages.length - 2]['content'],
        isNot(contains('cut he')),
      );
      expect(messages.last['content'], contains('cut off'));
    });

    test('a failure after real content keeps the written part', () async {
      replies
        ..add(
          Reply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': '{"doc_type":"report","language":"ar"}',
                  },
                },
              ],
            }),
          ),
        )
        ..add(
          Reply(
            200,
            sseWith([
              '{"t":"meta","title":"تقرير","lang":"ar","dir":"rtl"}\n',
              '{"t":"h","level":1,"text":"أول"}\n{"t":"p","text":"نص"}\n',
            ], 'length'),
            stream: true,
          ),
        )
        ..add(const Reply(500, '{"error":"boom"}'));
      final session = AiSession(
        planner: AiPlanner(AiClient(config())),
        request: const AiRequest(
          name: 'x',
          format: AiFormat.txt,
          pages: 10,
          prompt: 'تقرير كبير',
        ),
      );
      await session.start();
      expect(session.phase, AiPhase.done);
      expect(session.error, isNull);
      expect(session.partialError, isNotNull);
      expect(session.blocks.length, 3);
    });

    test('attached files reach the writing prompt', () async {
      replies
        ..add(
          Reply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': '{"doc_type":"report","language":"ar"}',
                  },
                },
              ],
            }),
          ),
        )
        ..add(
          Reply(
            200,
            sseWith([
              '{"t":"meta","title":"ت"}\n{"t":"p","text":"أ"}\n',
            ], 'stop'),
            stream: true,
          ),
        );
      final session = AiSession(
        planner: AiPlanner(AiClient(config())),
        request: const AiRequest(
          name: 'x',
          format: AiFormat.txt,
          pages: 2,
          prompt: 'كمّل هذا الملف',
          attachments: [
            AiAttachment(name: 'draft.md', text: 'الفصل الأول: مقدمة'),
          ],
        ),
      );
      await session.start();
      expect(session.error, isNull);
      final analysisPrompt = '${bodies.first['messages']}';
      expect(analysisPrompt, contains('draft.md'));
      final writing = '${bodies.last['messages']}';
      expect(writing, contains('=== FILE: draft.md ==='));
      expect(writing, contains('الفصل الأول: مقدمة'));
      expect(writing, contains('CONTINUE'));
    });
  });

  group('attachments', () {
    test('share the text budget equally', () {
      final long = 'س' * 60000;
      final (files, cut) = AiAttachment.fit([
        AiAttachment(name: 'a', text: long),
        const AiAttachment(name: 'b', text: 'قصير'),
      ]);
      expect(cut, isTrue);
      expect(files[0].text.length, AiAttachment.totalBudget ~/ 2);
      expect(files[1].text, 'قصير');
      expect(AiAttachment.fit(const []).$1, isEmpty);
    });

    test('reads text, markdown and html files', () async {
      Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));
      final txt = await readAttachment('n.txt', bytes('مرحبا\nعالم'));
      expect(txt.text, 'مرحبا\nعالم');
      final html = await readAttachment(
        'p.html',
        bytes(
          '<html><style>p{}</style><body><h1>عنوان</h1><p>فقرة &amp; نص</p>'
          '<script>x()</script></body></html>',
        ),
      );
      expect(html.text, contains('عنوان'));
      expect(html.text, contains('فقرة & نص'));
      expect(html.text, isNot(contains('x()')));
      expect(
        readAttachment('empty.txt', bytes('  ')),
        throwsA(isA<AiException>()),
      );
      expect(
        readAttachment('movie.mp4', bytes('x')),
        throwsA(isA<AiException>()),
      );
    });
  });
}
