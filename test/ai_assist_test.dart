import 'dart:convert';
import 'dart:io';

import 'package:document_core/document_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/data/models/document_group.dart';
import 'package:midad/data/models/document_record.dart';
import 'package:midad/features/ai/ai_blocks.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_helper.dart';
import 'package:midad/features/ai/ai_planner.dart';
import 'package:midad/features/ai/ai_session.dart';
import 'package:midad/features/ai/ai_source_text.dart';
import 'package:midad/features/ai/ai_web_chat.dart';

DocumentRecord record(
  String id,
  String name, {
  int opened = 1,
  String? parent,
  String? label,
}) => DocumentRecord(
  id: id,
  name: name,
  kind: DocumentKind.docx,
  originalPath: '/x/$id',
  payloadPath: '/x/$id.json',
  lastOpened: opened,
  updatedAt: opened,
  favorite: false,
  dirty: false,
  encoding: 'utf-8',
  eol: '\n',
  parentId: parent,
  label: label,
);

class FakeDriver implements AiChatDriver {
  FakeDriver({this.hasInput = true, this.replies = const []});

  final bool hasInput;
  final List<String> replies;
  final sent = <String>[];
  var _state = 0;

  @override
  Future<void> load(Uri address) async {}

  @override
  Future<String> eval(String script) async {
    if (script.contains('if (window.__midad) return')) return 'ready';
    if (script.contains('hasInput()')) return hasInput ? 'yes' : 'no';
    if (script.contains('count()')) return '1';
    if (script.contains('send(')) {
      sent.add(script);
      return 'typed';
    }
    if (script.contains('click()')) return 'clicked';
    if (script.contains('landed()')) return 'yes';
    if (script.contains('state()')) {
      final i = _state < replies.length ? _state : replies.length - 1;
      _state++;
      return replies[i];
    }
    return '';
  }
}

String state(int count, String text, {bool busy = false}) =>
    jsonEncode({'count': count, 'text': text, 'busy': busy});

AiWebChatBridge bridge(FakeDriver driver) => AiWebChatBridge(
  Uri.parse('https://chat.example.com'),
  driver: driver,
  poll: Duration.zero,
  settle: Duration.zero,
  inputWait: const Duration(milliseconds: 50),
  loginWait: Duration.zero,
  replyStart: const Duration(seconds: 2),
  replyLimit: const Duration(seconds: 5),
);

void main() {
  group('grouping', () {
    test('derived files hang under their original, newest group first', () {
      final groups = groupDocuments([
        record('c', 'C.docx', opened: 9),
        record('a', 'A.docx', opened: 5),
        record('a2', 'ملخص - A.docx', opened: 20, parent: 'a', label: 'ملخص'),
        record(
          'a1',
          'حل - A.docx',
          opened: 6,
          parent: 'a',
          label: 'حل الإجابات',
        ),
        record('z', 'Z.docx', opened: 1),
      ]);
      expect(groups.map((g) => g.root.id), ['a', 'c', 'z']);
      expect(groups.first.children.map((c) => c.id), ['a1', 'a2']);
      expect(groups[1].isGroup, isFalse);
    });

    test('a derived file whose original was removed stands alone', () {
      final groups = groupDocuments([
        record('x', 'ملخص - Gone.docx', parent: 'gone', label: 'ملخص'),
      ]);
      expect(groups.single.root.id, 'x');
      expect(groups.single.isGroup, isFalse);
    });

    test('parent and label survive the database map', () {
      final copy = DocumentRecord.fromMap(
        record('a', 'A.docx', parent: 'p', label: 'ملخص').toMap(),
      );
      expect(copy.parentId, 'p');
      expect(copy.label, 'ملخص');
      expect(copy.copyWith(favorite: true).label, 'ملخص');
    });

    test('baseName drops only the extension', () {
      expect(baseName('تقرير.final.docx'), 'تقرير.final');
      expect(baseName('noext'), 'noext');
    });
  });

  group('source text', () {
    test('Word operations become paragraphs and table rows', () {
      final text = opsToText([
        {'insert': 'السؤال الأول\n'},
        {
          'insert': {
            'midad-table': jsonEncode({
              'v': 1,
              'rtl': true,
              'header': true,
              'rows': [
                [
                  {'t': 'الصنف'},
                  {'t': 'السعر'},
                ],
                [
                  {'t': 'قلم'},
                  {'t': '=2*5'},
                ],
              ],
            }),
          },
        },
        {'insert': '\n'},
      ]);
      expect(text, contains('السؤال الأول'));
      expect(text, contains('الصنف | السعر'));
      expect(text, contains('قلم | 10'));
    });

    test('long text is clipped and flagged', () {
      final (clipped, truncated) = clipSource('a' * (kMaxSourceChars + 5));
      expect(clipped.length, kMaxSourceChars);
      expect(truncated, isTrue);
      expect(clipSource('short').$2, isFalse);
    });
  });

  group('web chat helper', () {
    test('address is normalised and needs the switch on', () {
      expect(const AiWebChatConfig(url: 'chatgpt.com').address, isNull);
      expect(
        const AiWebChatConfig(
          enabled: true,
          url: 'chatgpt.com',
        ).address.toString(),
        'https://chatgpt.com',
      );
      expect(
        const AiWebChatConfig(enabled: true, url: 'nonsense').address,
        isNull,
      );
      expect(const AiWebChatConfig(enabled: true, url: '').address, isNull);
    });

    test('waits for the reply to finish, then returns it', () async {
      final driver = FakeDriver(
        replies: [
          state(1, ''),
          state(2, 'Hel', busy: true),
          state(2, 'Hello'),
          state(2, 'Hello'),
          state(2, 'Hello'),
          state(2, 'Hello'),
        ],
      );
      final answer = await bridge(driver)
          .ask('question "quoted" \n second line');
      expect(answer, 'Hello');
      // The prompt reaches the page as one safe JSON string.
      expect(driver.sent.single, contains(r'\"quoted\"'));
      expect(driver.sent.single, contains(r'\n second line'));
    });

    test('a page without a chat box asks the user to sign in', () async {
      expect(
        bridge(FakeDriver(hasInput: false)).ask('x'),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('Sign in'),
          ),
        ),
      );
    });
  });

  group('assistant run', () {
    late HttpServer server;
    final bodies = <String>[];

    setUp(() async {
      bodies.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        bodies.add(body);
        final reply = [
          '{"t":"meta","title":"ملخص","dir":"rtl","label":"ملخص"}\n',
          '{"t":"p","text":"خلاصة الملف"}',
        ];
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.add(
          utf8.encode(
            '${reply.map((p) => 'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': p},
                },
              ],
            })}\n\n').join()}data: [DONE]\n\n',
          ),
        );
        await request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    AiSession session({AiHelper? helper}) => AiSession(
      planner: AiPlanner(
        AiClient(
          AiConfig(
            baseUrl: 'http://127.0.0.1:${server.port}/v1',
            apiKey: 'k',
            model: 'm',
          ),
        ),
      ),
      request: const AiRequest(
        name: 'ملف',
        format: AiFormat.docx,
        pages: 0,
        prompt: 'لخّص',
      ),
      assist: const AiAssistTask(
        sourceId: 'src',
        sourceName: 'ملف.docx',
        instruction: 'لخّص الملف بالكامل',
        sourceText: 'نص الملف الأصلي كامل',
      ),
      helper: helper,
    );

    test('sends instruction and source, keeps the model label', () async {
      final s = session();
      await s.start();
      expect(s.error, isNull);
      expect(s.phase, AiPhase.done);
      expect(s.label, 'ملخص');
      expect(s.blocks.whereType<ParagraphBlock>().single.text, 'خلاصة الملف');
      expect(bodies.single, contains('لخّص الملف بالكامل'));
      expect(bodies.single, contains('نص الملف الأصلي كامل'));
      expect(bodies.single, isNot(contains('from an assistant chat')));
    });

    test('the helper chat answer is passed to the writing model', () async {
      final s = session(helper: _Helper('معلومات من الشات'));
      await s.start();
      expect(s.phase, AiPhase.done);
      expect(bodies.single, contains('from an assistant chat'));
      expect(bodies.single, contains('معلومات من الشات'));
    });

    test('a failing helper never stops the run', () async {
      final s = session(helper: _Helper(null));
      await s.start();
      expect(s.phase, AiPhase.done);
      expect(s.helperError, isNotNull);
      expect(bodies.single, isNot(contains('from an assistant chat')));
    });
  });
}

class _Helper implements AiHelper {
  _Helper(this.answer);
  final String? answer;

  @override
  Future<String> ask(String prompt) async =>
      answer ?? (throw const AiException('chat down'));
}
