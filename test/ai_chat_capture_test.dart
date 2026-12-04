import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_web_chat.dart';

class ScriptedDriver implements AiChatDriver {
  ScriptedDriver(this.states, {this.failFirst = 0});

  final List<String> states;
  final int failFirst;
  var _i = 0;
  var _failed = 0;
  final marked = <String>[];

  @override
  Future<void> load(Uri address) async {}

  @override
  Future<String> eval(String script) async {
    if (script.contains('if (window.__midad) return')) return 'ready';
    if (script.contains('hasInput()')) return 'yes';
    if (script.contains('count()')) return '0';
    if (script.contains('.mark(')) {
      marked.add(script);
      return 'marked';
    }
    if (script.contains('send(')) return 'typed';
    if (script.contains('click()')) return 'clicked';
    if (script.contains('landed()')) return 'yes';
    if (script.contains('state()')) {
      if (_failed < failFirst) {
        _failed++;
        throw StateError('page is navigating');
      }
      final i = _i < states.length ? _i : states.length - 1;
      _i++;
      return states[i];
    }
    return '';
  }
}

String state({
  int count = 0,
  String text = '',
  bool busy = false,
  String fresh = '',
}) => jsonEncode({'count': count, 'text': text, 'busy': busy, 'fresh': fresh});

AiWebChatBridge bridge(ScriptedDriver driver) => AiWebChatBridge(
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
  test('the page is marked with the question before it is sent', () async {
    final driver = ScriptedDriver([state(count: 1, text: 'answer')]);
    await bridge(driver).ask('السؤال');
    expect(driver.marked, hasLength(1));
    expect(driver.marked.single, contains('السؤال'));
  });

  test(
    'a reply on a site with unknown elements is read from new text',
    () async {
      final long = List.filled(30, 'معلومة').join(' ');
      final driver = ScriptedDriver([
        state(fresh: 'Thinking'),
        state(fresh: long),
      ]);
      expect(await bridge(driver).ask('q'), long);
    },
  );

  test('a short placeholder is not taken for the answer', () async {
    final driver = ScriptedDriver([
      state(fresh: 'Thinking…'),
      state(fresh: 'Thinking…'),
      state(fresh: 'Thinking…'),
      state(fresh: 'Thinking…'),
      state(fresh: 'Thinking…'),
      state(count: 1, text: 'the real answer'),
    ]);
    expect(await bridge(driver).ask('q'), 'the real answer');
  });

  test('script errors while the page navigates do not end the wait', () async {
    final driver = ScriptedDriver([
      state(count: 1, text: 'done'),
    ], failFirst: 3);
    expect(await bridge(driver).ask('q'), 'done');
  });

  test('a busy chat is waited for, then its text is returned', () async {
    final driver = ScriptedDriver([
      state(count: 1, text: 'par', busy: true),
      state(count: 1, text: 'partial', busy: true),
      state(count: 1, text: 'partial answer', busy: false),
    ]);
    expect(await bridge(driver).ask('q'), 'partial answer');
  });
}
