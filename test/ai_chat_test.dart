import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:midad/features/ai/ai_blocks.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_edit_adapters.dart';
import 'package:midad/features/ai/chat/ai_assistant_panel.dart';
import 'package:midad/features/ai/chat/ai_chat_controller.dart';
import 'package:midad/features/ai/chat/ai_chat_message.dart';
import 'package:midad/features/ai/chat/ai_chat_prompts.dart';
import 'package:midad/features/ai/chat/ai_chat_text.dart';
import 'package:midad/features/ai/chat/ai_custom_commands.dart';
import 'package:midad/features/ai/chat/ai_doc_translator.dart';
import 'package:midad/features/ai/ai_edit.dart';
import 'package:midad/features/document_editor/table/table_model.dart';
import 'package:midad/features/ai/chat/ai_retriever.dart';
import 'package:midad/features/ai/chat/ai_document_handle.dart';
import 'package:midad/features/ai/preferences/ai_preferences.dart';
import 'package:midad/features/ai/strategy/ai_task_detector.dart';
import 'package:midad/l10n/app_localizations.dart';

/// Scripted model: streams [chunks] for questions, answers [reply] to chat().
class _Model extends AiClient {
  _Model({this.chunks = const [], this.reply = '', this.failWith})
    : super(const AiConfig());
  List<String> chunks;
  String reply;
  Object? failWith;
  final List<List<AiMessage>> streamed = [];
  final List<List<AiMessage>> chatted = [];
  final List<double?> temperatures = [];
  Completer<void>? hold;
  Future<String> Function(List<AiMessage> messages)? onChat;

  @override
  Stream<String> streamChat(
    List<AiMessage> messages, {
    double? temperature = 0.3,
    int? maxTokens,
  }) async* {
    streamed.add(messages);
    temperatures.add(temperature);
    if (failWith != null) throw failWith!;
    for (final chunk in chunks) {
      if (hold != null) await hold!.future;
      yield chunk;
    }
  }

  @override
  Future<String> chat(
    List<AiMessage> messages, {
    double? temperature = 0.2,
    int? maxTokens,
  }) async {
    chatted.add(messages);
    temperatures.add(temperature);
    if (failWith != null) throw failWith!;
    if (onChat != null) return onChat!(messages);
    return reply;
  }
}

class _Doc {
  _Doc(String text) : text = text;
  String text;
  (int, int) selection = (0, 0);
  int undos = 0;
  final changes = ValueNotifier<int>(0);

  void select(int start, int end) {
    selection = (start, end);
    changes.value++;
  }

  AiDocumentHandle handle({bool canEdit = true}) => AiDocumentHandle(
    key: 'doc-1',
    name: 'ملاحظات.txt',
    plain: true,
    read: () async => textToItems(text),
    selection: () => selection,
    write: canEdit ? (items) => text = itemsToText(items) : null,
    undo: canEdit ? () => undos++ : null,
    insertAtCursor: canEdit
        ? (t) {
            final (a, b) = selection;
            text = text.replaceRange(a, b, t);
            selection = (a + t.length, a + t.length);
          }
        : null,
    selectedText: () {
      final (a, b) = selection;
      return b > a && b <= text.length ? text.substring(a, b) : '';
    },
    selectionChanges: changes,
  );
}

AiAssistantController controllerFor(
  _Doc doc,
  _Model? model, {
  AiPreferences prefs = const AiPreferences(),
  bool canEdit = true,
}) {
  return AiAssistantController(
    key: 'doc-1',
    preferences: () => prefs,
    clientFactory: () => model,
  )..attach(doc.handle(canEdit: canEdit));
}

void main() {
  group('reply cleaning', () {
    test('plain text stays as it is', () {
      expect(AiChatText.clean('  مرحبا بك  '), 'مرحبا بك');
    });

    test('reasoning tags are removed, even half-written ones', () {
      expect(AiChatText.clean('<think>hmm</think>Answer'), 'Answer');
      expect(AiChatText.clean('Answer<think>still thinking'), 'Answer');
    });

    test('a whole answer wrapped in a markdown fence is unwrapped', () {
      expect(
        AiChatText.clean('```markdown\n# Title\ntext\n```'),
        '# Title\ntext',
      );
      // Real code blocks inside an answer are kept.
      const code = 'Use:\n```dart\nprint(1);\n```';
      expect(AiChatText.clean(code), code);
    });

    test('document blocks sent by mistake become readable text', () {
      const blocks =
          '{"t":"heading","text":"عنوان","level":1}\n'
          '{"t":"p","text":"فقرة"}\n'
          '{"t":"table","header":["أ","ب"],"rows":[["1","2"]]}';
      expect(AiChatText.looksLikeBlocks(blocks), isTrue);
      final text = AiChatText.clean(blocks);
      expect(text, contains('# عنوان'));
      expect(text, contains('فقرة'));
      expect(text, contains('| أ | ب |'));
      expect(text, isNot(contains('"t"')));
      expect(AiChatText.looksLikeBlocks('Here is {"a":1} inline'), isFalse);
    });

    test('markdown becomes document lines with styles', () {
      final lines = AiChatText.toLines(
        '# عنوان\n\n- بند **مهم**\n1. أول\nنص `code`',
        plain: false,
      );
      expect(lines.map((l) => l['style']), [
        'heading1',
        'normal',
        'bullet',
        'number',
        'normal',
      ]);
      expect(lines[2]['text'], 'بند مهم');
      expect(lines.last['text'], 'نص code');
      // Plain files keep the markdown as written.
      expect(
        AiChatText.toLines('# a\n- b', plain: true).map((l) => l['text']),
        ['# a', '- b'],
      );
    });
  });

  group('conversation (questions)', () {
    test(
      'streams the answer and sends the document, prefs and history',
      () async {
        final doc = _Doc('الميزانية 500 جنيه\nالمصروفات 200 جنيه');
        final model = _Model(chunks: ['المجموع', ' هو 700']);
        final c = controllerFor(
          doc,
          model,
          prefs: const AiPreferences(
            mode: AiResponseMode.concise,
            formality: 5,
          ),
        );
        await c.send('لخص الملف');
        expect(c.messages.map((m) => m.role), [
          AiChatRole.user,
          AiChatRole.assistant,
        ]);
        expect(c.messages.last.text, 'المجموع هو 700');
        expect(c.messages.last.task, AiTask.summarization);
        expect(c.messages.last.streaming, isFalse);
        expect(c.busy, isFalse);

        final sent = model.streamed.single;
        final system = sent.first.content;
        expect(sent.first.role, 'system');
        expect(system, contains('Summarization'));
        expect(system, contains('RESPONSE MODE: concise'));
        expect(system, contains('very formal'));
        expect(system, contains('الميزانية 500 جنيه'));
        expect(system, contains('writes Arabic'));
        expect(sent.last.content, 'لخص الملف');
        // Summarising uses the summarisation temperature (0.25 by default).
        expect(model.temperatures.single, 0.25);

        // A follow-up keeps the conversation in context.
        await c.send('وبالإنجليزية؟');
        final second = model.streamed.last;
        expect(
          second.map((m) => m.content),
          containsAll(['لخص الملف', 'المجموع هو 700']),
        );
        expect(second.last.content, 'وبالإنجليزية؟');
      },
    );

    test('the selection is passed along', () async {
      final doc = _Doc('first line\nsecond line\nthird line')
        ..selection = (11, 22);
      final model = _Model(chunks: ['ok']);
      final c = controllerFor(doc, model);
      await c.send('explain this');
      expect(model.streamed.single.first.content, contains('SELECTED TEXT'));
      expect(model.streamed.single.first.content, contains('second line'));
    });

    test('a model that answers in blocks still shows normal text', () async {
      final doc = _Doc('x');
      final model = _Model(chunks: ['{"t":"p","text":"إجابة"}']);
      final c = controllerFor(doc, model);
      await c.send('hello there');
      expect(c.messages.last.text, 'إجابة');
    });

    test('errors are shown, not thrown, and can be retried', () async {
      final doc = _Doc('x');
      final model = _Model(failWith: const AiException('الخدمة غير متاحة'));
      final c = controllerFor(doc, model);
      await c.send('hello there');
      expect(c.messages.last.error, isTrue);
      expect(c.messages.last.text, 'الخدمة غير متاحة');
      expect(c.busy, isFalse);

      model
        ..failWith = null
        ..chunks = ['fine'];
      await c.regenerate();
      expect(c.messages.where((m) => !m.isUser).single.text, 'fine');
      expect(c.messages.where((m) => m.isUser), hasLength(1));
    });

    test('without a saved connection the user is told to set it up', () async {
      final c = controllerFor(_Doc('x'), null);
      await c.send('hello there');
      expect(c.messages.last.notConfigured, isTrue);
    });

    test('stop ends the stream and keeps what was written', () async {
      final doc = _Doc('x');
      final model = _Model(chunks: ['one ', 'two ', 'three'])
        ..hold = Completer<void>();
      final c = controllerFor(doc, model);
      final sending = c.send('hello there');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.busy, isTrue);
      await c.stop();
      model.hold!.complete();
      await sending;
      expect(c.busy, isFalse);
      expect(c.messages.where((m) => m.streaming), isEmpty);
    });

    test('clear empties the conversation', () async {
      final c = controllerFor(_Doc('x'), _Model(chunks: ['a']));
      await c.send('hello there');
      await c.clear();
      expect(c.messages, isEmpty);
    });

    test(
      'a request for a new file points to the generator, no model call',
      () async {
        final model = _Model(chunks: ['unused']);
        final c = controllerFor(_Doc('x'), model);
        await c.send('اعمل لي ملف pdf عن الطب');
        expect(c.messages.last.hint, AiHint.generator);
        expect(model.streamed, isEmpty);
      },
    );

    test('a read-only document answers instead of editing', () async {
      final model = _Model(chunks: ['done']);
      final c = controllerFor(_Doc('x'), model, canEdit: false);
      await c.send('أضف فقرة عن الميزانية');
      expect(model.chatted, isEmpty);
      expect(c.messages.last.proposal, isNull);
      expect(c.messages.last.text, 'done');
    });

    test('inserting an answer puts it after the selection', () async {
      final doc = _Doc('one\ntwo\nthree')..selection = (0, 3);
      final c = controllerFor(doc, _Model(chunks: ['new line']));
      await c.send('hello there');
      expect(await c.insertAnswer(c.messages.last), isTrue);
      expect(doc.text, 'one\nnew line\ntwo\nthree');
    });
  });

  group('edit proposals', () {
    const names =
        '{"summary":"تمت الإضافة","ops":[{"op":"insert_after","id":2,"text":"سطر جديد"}]}';

    test('nothing changes until the proposal is applied', () async {
      final doc = _Doc('أول\nثاني');
      final model = _Model(reply: names);
      final c = controllerFor(doc, model);
      await c.send('أضف سطرا بعد السطر الثاني');
      final reply = c.messages.last;
      expect(reply.intent, AiIntent.edit);
      expect(reply.proposal, isNotNull);
      expect(reply.proposal!.changes.single.after, 'سطر جديد');
      expect(reply.text, 'تمت الإضافة');
      expect(doc.text, 'أول\nثاني');

      // The edit prompt carries the user's style choices.
      final system = model.chatted.single.first.content;
      expect(system, contains('WRITING STYLE'));
      expect(system, contains('IN PLACE'));

      expect(await c.apply(reply), isTrue);
      expect(doc.text, 'أول\nثاني\nسطر جديد');
      expect(reply.proposal!.state, AiProposalState.applied);

      c.undo(reply);
      expect(doc.undos, 1);
      expect(reply.proposal!.state, AiProposalState.undone);
    });

    test('a rejected proposal leaves the file alone', () async {
      final doc = _Doc('أول\nثاني');
      final c = controllerFor(doc, _Model(reply: names));
      await c.send('أضف سطرا بعد السطر الثاني');
      c.reject(c.messages.last);
      expect(c.messages.last.proposal!.state, AiProposalState.rejected);
      expect(await c.apply(c.messages.last), isFalse);
      expect(doc.text, 'أول\nثاني');
    });

    test('a proposal is not applied if the file changed meanwhile', () async {
      final doc = _Doc('أول\nثاني');
      final c = controllerFor(doc, _Model(reply: names));
      await c.send('أضف سطرا بعد السطر الثاني');
      doc.text = 'أول\nثاني\nثالث';
      expect(await c.apply(c.messages.last), isFalse);
      expect(c.messages.last.proposal!.state, AiProposalState.stale);
      expect(doc.text, 'أول\nثاني\nثالث');
    });

    test(
      'revising replaces the earlier proposal and keeps the context',
      () async {
        final doc = _Doc('أول\nثاني');
        final model = _Model(reply: names);
        final c = controllerFor(doc, model);
        await c.send('أضف سطرا بعد السطر الثاني');
        final first = c.messages.last;
        model.reply = '{"summary":"عدّلت","ops":[{"op":"insert_after","id":1,"text":"آخر"}]}';
        await c.send('لا، ضعه بعد الأول', intent: AiIntent.edit);
        expect(first.proposal!.state, AiProposalState.superseded);
        final second = c.messages.last;
        expect(second.proposal!.state, AiProposalState.pending);
        final prompt = model.chatted.last.last.content;
        expect(prompt, contains('EARLIER IN THIS CONVERSATION'));
        expect(prompt, contains('أضف سطرا بعد السطر الثاني'));
        await c.apply(second);
        expect(doc.text, 'أول\nآخر\nثاني');
      },
    );

    test('a request the model cannot do is explained, not applied', () async {
      final doc = _Doc('x');
      final c = controllerFor(
        doc,
        _Model(reply: '{"summary":"لا أستطيع ذلك","ops":[]}'),
      );
      await c.send('أضف صورة');
      expect(c.messages.last.proposal, isNull);
      expect(c.messages.last.text, 'لا أستطيع ذلك');
    });
  });

  group('sources and long documents', () {
    test('an answer that cites paragraphs lists them as sources', () async {
      final doc = _Doc('المقدمة\nالميزانية 500 جنيه\nالمصروفات 200 جنيه');
      final model = _Model(
        chunks: ['الميزانية 500 [¶2] ', 'والمصروفات 200 [¶3] [¶9]'],
      );
      final c = controllerFor(doc, model);
      await c.send('ما الميزانية؟');
      final sources = c.messages.last.sources;
      expect(sources.map((s) => s.paragraph.number), [2, 3]);
      expect(sources.first.quote, 'الميزانية 500 جنيه');
      // The prompt told the model how to cite.
      final system = model.streamed.single.first.content;
      expect(system, contains('[¶2] الميزانية 500 جنيه'));
      expect(system, contains('SOURCES'));
    });

    test('translation answers are not asked to cite', () async {
      final doc = _Doc('مرحبا بالعالم');
      final model = _Model(chunks: ['Hello world']);
      final c = controllerFor(doc, model);
      await c.send('ترجم الملف إلى الإنجليزية', intent: AiIntent.ask);
      expect(model.streamed.single.first.content, isNot(contains('SOURCES')));
    });

    test('a long document is cut down to what the question needs', () async {
      final lines = [
        for (var i = 1; i <= 700; i++)
          'الفقرة رقم $i تتحدث عن موضوع عادي لا علاقة له بالسؤال تماما.',
      ];
      lines[417] = 'سعر الإيجار السنوي للمخزن هو 90000 جنيه.';
      final doc = _Doc(lines.join('\n'));
      final model = _Model(chunks: ['90000 [¶418]']);
      final c = controllerFor(doc, model);
      await c.send('كم سعر الإيجار؟');
      final system = model.streamed.single.first.content;
      expect(system, contains('90000 جنيه'));
      expect(system, contains('[… paragraphs left out …]'));
      expect(system.length, lessThan(AiChatPrompts.maxDocumentChars + 6000));
      expect(c.messages.last.sources.single.paragraph.number, 418);
    });

    test('a long document is summarised in pieces, none dropped', () async {
      final lines = [
        for (var i = 1; i <= 1200; i++) 'سطر رقم $i من المستند الطويل جدا هنا.',
      ];
      final doc = _Doc(lines.join('\n'));
      final model = _Model(chunks: ['الخلاصة'], reply: '- نقطة');
      final c = controllerFor(doc, model);
      await c.send('لخص الملف');
      final pieces = AiRetriever.chunks(
        AiRetriever.paragraphs(textToItems(doc.text)),
      );
      expect(pieces.length, greaterThan(1));
      expect(model.chatted.length, pieces.length);
      // Every piece was read in full: the last line is in the last request.
      expect(model.chatted.last.last.content, contains('سطر رقم 1200'));
      expect(model.chatted.first.last.content, contains('سطر رقم 1 '));
      final system = model.streamed.single.first.content;
      expect(system, contains('PART ${pieces.length}'));
      expect(c.messages.last.text, 'الخلاصة');
      expect(c.messages.last.status, '');
    });
  });

  group('changes one by one', () {
    const three =
        '{"summary":"عدّلت","ops":['
        '{"op":"replace","id":1,"text":"واحد"},'
        '{"op":"replace","id":2,"text":"اثنان"},'
        '{"op":"replace","id":3,"text":"ثلاثة"}]}';

    test('each operation is its own change that can be dropped', () async {
      final doc = _Doc('1\n2\n3');
      final c = controllerFor(doc, _Model(reply: three));
      await c.send('اكتب الأرقام بالحروف', intent: AiIntent.edit);
      final proposal = c.messages.last.proposal!;
      expect(proposal.groups.length, 3);
      expect(proposal.groups[1].changes.single.before, '2');
      expect(proposal.groups[1].changes.single.after, 'اثنان');

      c.setChangeAccepted(c.messages.last, 1, false);
      expect(proposal.acceptedCount, 2);
      expect(await c.apply(c.messages.last), isTrue);
      expect(doc.text, 'واحد\n2\nثلاثة');
    });

    test('with nothing accepted, nothing is applied', () async {
      final doc = _Doc('1\n2\n3');
      final c = controllerFor(doc, _Model(reply: three));
      await c.send('اكتب الأرقام بالحروف', intent: AiIntent.edit);
      for (var i = 0; i < 3; i++) {
        c.setChangeAccepted(c.messages.last, i, false);
      }
      expect(await c.apply(c.messages.last), isFalse);
      expect(doc.text, '1\n2\n3');
      expect(c.messages.last.proposal!.state, AiProposalState.pending);
    });

    test('a single operation has no per-change list', () async {
      final doc = _Doc('1\n2');
      final c = controllerFor(
        doc,
        _Model(
          reply: '{"summary":"x","ops":[{"op":"replace","id":1,"text":"a"}]}',
        ),
      );
      await c.send('غيّر الأول', intent: AiIntent.edit);
      expect(c.messages.last.proposal!.groups, isEmpty);
    });
  });

  group('custom commands', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('are saved, reloaded, edited and deleted', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(aiCustomCommandsProvider.notifier);
      await notifier.loaded();
      await notifier.upsert(
        const AiCustomCommand(
          id: 'a',
          name: 'محضر',
          prompt: 'حوّل الملاحظات إلى محضر اجتماع',
          edit: true,
        ),
      );
      await notifier.upsert(
        const AiCustomCommand(id: 'b', name: 'Tweet', prompt: 'Make a tweet'),
      );
      expect(container.read(aiCustomCommandsProvider).length, 2);

      // A new container reads what is on the device.
      final again = ProviderContainer();
      addTearDown(again.dispose);
      final loaded = await again
          .read(aiCustomCommandsProvider.notifier)
          .loaded();
      expect(loaded.map((c) => c.name), ['محضر', 'Tweet']);
      expect(loaded.first.edit, isTrue);

      await notifier.upsert(loaded.last.copyWith(name: 'Post'));
      await notifier.remove('a');
      final last = await ProviderContainer()
          .read(aiCustomCommandsProvider.notifier)
          .loaded();
      expect(last.map((c) => c.name), ['Post']);
    });

    test('broken stored data is ignored', () {
      expect(AiCustomCommandsController.decode('not json'), isEmpty);
      expect(
        AiCustomCommandsController.decode(
          '[{"id":"x","name":"","prompt":"p"}, 3]',
        ),
        isEmpty,
      );
    });
  });

  group('whole-document translation', () {
    /// Answers each request with its strings prefixed by "EN:".
    Future<String> echo(List<AiMessage> messages) async {
      final texts = (jsonDecode(messages.last.content) as List).cast<String>();
      return jsonEncode([for (final t in texts) 'EN:$t']);
    }

    test(
      'every paragraph is translated into a proposal that applies',
      () async {
        final doc = _Doc('عنوان\nفقرة أولى\n\nفقرة ثانية');
        final model = _Model()..onChat = echo;
        final c = controllerFor(doc, model);
        await c.send(
          'ترجم المستند كاملا إلى الإنجليزية',
          intent: AiIntent.edit,
        );
        final reply = c.messages.last;
        expect(reply.proposal, isNotNull);
        expect(reply.text, contains('3'));
        expect(await c.apply(reply), isTrue);
        expect(doc.text, 'EN:عنوان\nEN:فقرة أولى\n\nEN:فقرة ثانية');
        // The system prompt names the language it was asked for.
        expect(model.chatted.single.first.content, contains('English'));
      },
    );

    test(
      'a long document goes in batches, each told how the last ended',
      () async {
        final doc = _Doc(
          [for (var i = 1; i <= 200; i++) 'الفقرة رقم $i من المستند الطويل جدا']
              .join('\n'),
        );
        final model = _Model()..onChat = echo;
        final c = controllerFor(doc, model);
        await c.send('ترجم الملف كله', intent: AiIntent.edit);
        expect(model.chatted.length, greaterThan(1));
        final second = model.chatted[1];
        expect(second.length, 3); // system, context, strings
        expect(second[1].content, contains('EN:'));
        expect(await c.apply(c.messages.last), isTrue);
        final lines = doc.text.split('\n');
        expect(lines.length, 200);
        expect(lines.first, startsWith('EN:الفقرة رقم 1 '));
        expect(lines.last, startsWith('EN:الفقرة رقم 200 '));
      },
    );

    test('a reply with the wrong count is retried in halves', () async {
      final doc = _Doc('واحد\nاثنان\nثلاثة\nأربعة');
      final model = _Model()
        ..onChat = (messages) async {
          final texts = (jsonDecode(messages.last.content) as List)
              .cast<String>();
          if (texts.length > 2) return jsonEncode(['only one']);
          return jsonEncode([for (final t in texts) 'EN:$t']);
        };
      final c = controllerFor(doc, model);
      await c.send('ترجم المستند كاملا', intent: AiIntent.edit);
      expect(await c.apply(c.messages.last), isTrue);
      expect(doc.text, 'EN:واحد\nEN:اثنان\nEN:ثلاثة\nEN:أربعة');
    });

    test('stopping halfway keeps the document as it was', () async {
      final doc = _Doc(
        [for (var i = 1; i <= 200; i++) 'الفقرة رقم $i من المستند الطويل جدا']
            .join('\n'),
      );
      late AiAssistantController c;
      final model = _Model();
      model.onChat = (messages) async {
        unawaited(c.stop());
        return echo(messages);
      };
      c = controllerFor(doc, model);
      await c.send('ترجم المستند كاملا', intent: AiIntent.edit);
      expect(model.chatted.length, 1);
      expect(c.busy, isFalse);
      expect(doc.text.startsWith('الفقرة رقم 1 '), isTrue);
    });

    test('the target follows the message, else the other language', () {
      final arabic = textToItems('مرحبا بكم');
      final english = textToItems('Hello and welcome');
      expect(
        AiAssistantController.targetOf('translate it to Arabic', english).$1,
        'Arabic',
      );
      expect(
        AiAssistantController.targetOf('ترجم إلى الانجليزية', arabic).$1,
        'English',
      );
      expect(AiAssistantController.targetOf('translate', arabic).$1, 'English');
      expect(AiAssistantController.targetOf('translate', english).$1, 'Arabic');
    });

    test('segments skip numbers, formulas and images; cells are kept', () {
      final table = TableData(
        rows: [
          [
            const TableCellData(text: 'الاسم'),
            const TableCellData(text: '120'),
          ],
          [
            const TableCellData(text: 'محمد'),
            const TableCellData(text: '=B1*2'),
          ],
        ],
      );
      final items = [
        EditItem.line('عنوان')..id = 1,
        EditItem.line('2024')..id = 2,
        EditItem.table(table)..id = 3,
        EditItem.opaque('image')..id = 4,
      ];
      final segments = AiDocTranslator.segments(items);
      expect(segments.map((s) => (s.item, s.row, s.column)), [
        (1, null, null),
        (3, 0, 0),
        (3, 1, 0),
      ]);
    });

    test('model replies are read out of fences and chatter', () {
      expect(AiDocTranslator.parse('```json\n["a","b"]\n```'), ['a', 'b']);
      expect(AiDocTranslator.parse('Here: ["x"] done'), ['x']);
      expect(AiDocTranslator.parse('not json'), isNull);
      expect(AiDocTranslator.parse('[1,2]'), isNull);
    });

    test(
      'table cells become set_cells and direction follows the language',
      () async {
        final table = TableData(
          rows: [
            [
              const TableCellData(text: 'Name'),
              const TableCellData(text: 'Price'),
            ],
          ],
        );
        final items = [
          EditItem.line('Hello')..id = 1,
          EditItem.table(table)..id = 2,
        ];
        final plan = await AiDocTranslator(_Model()..onChat = echo)
            .plan(items, target: 'Arabic', targetLanguage: AiLanguage.ar);
        expect(plan.ops.first, {
          'op': 'replace',
          'id': 1,
          'text': 'EN:Hello',
          'direction': 'rtl',
        });
        expect(plan.ops.last['op'], 'set_cells');
        expect((plan.ops.last['cells'] as List).length, 2);
      },
    );

    test('a paragraph set to rtl is written with rtl attributes', () {
      final items = quillToItems([
        {'insert': 'Hello'},
        {'insert': '\n'},
      ]);
      final result = AiEditEngine(items).apply(
        const AiEditPlan('', [
          {'op': 'replace', 'id': 1, 'text': 'مرحبا', 'direction': 'rtl'},
        ]),
      );
      final ops = itemsToQuill(result.items);
      expect(ops.last['attributes'], {'direction': 'rtl', 'align': 'right'});
      final back = AiEditEngine(quillToItems(ops)).apply(
        const AiEditPlan('', [
          {'op': 'replace', 'id': 1, 'text': 'Hello', 'direction': 'ltr'},
        ]),
      );
      expect(itemsToQuill(back.items).last.containsKey('attributes'), isFalse);
    });
  });

  group('completion and suggestions', () {
    test('the text around the cursor is cut at the cursor', () {
      final items = textToItems('abc\ndef\nghi');
      final (before, after) = AiAssistantController.aroundCursor(items, 6);
      expect(before, 'abc\nde');
      expect(after, 'f\nghi\n');
    });

    test(
      'a continuation waits for acceptance, then lands at the cursor',
      () async {
        final doc = _Doc('The meeting is on Monday')..selection = (24, 24);
        final model = _Model()..onChat = (_) async => 'and will start at nine.';
        final c = controllerFor(doc, model);
        await c.complete();
        final m = c.messages.last;
        expect(m.completion, ' and will start at nine.');
        expect(doc.text, 'The meeting is on Monday'); // nothing written yet
        final user = model.chatted.single.last.content;
        expect(user, contains('TEXT BEFORE THE CURSOR'));
        expect(user, contains('Monday'));
        expect(c.acceptCompletion(m), isTrue);
        expect(doc.text, 'The meeting is on Monday and will start at nine.');
        expect(m.completionState, AiProposalState.applied);
        expect(c.acceptCompletion(m), isFalse); // only once
      },
    );

    test('a rejected continuation changes nothing', () async {
      final doc = _Doc('مرحبا بكم')..selection = (9, 9);
      final c = controllerFor(
        doc,
        _Model()..onChat = (_) async => 'في اجتماعنا.',
      );
      await c.complete();
      c.dismissCompletion(c.messages.last);
      expect(c.messages.last.completionState, AiProposalState.rejected);
      expect(doc.text, 'مرحبا بكم');
    });

    test('an empty document gets a hint, not a request', () async {
      final model = _Model()..onChat = (_) async => 'x';
      final c = controllerFor(_Doc(''), model);
      await c.complete();
      expect(c.messages.last.hint, AiHint.needsText);
      expect(model.chatted, isEmpty);
    });

    test('suggestions are listed, and one runs as a reviewed edit', () async {
      final doc = _Doc('اجتماع الأحد\nسنناقش الميزانية');
      final model = _Model()
        ..onChat = (messages) async {
          if (messages.first.content.contains('review a document')) {
            return '["أضف عنوانا واضحا", "", "اذكر موعد الاجتماع"]';
          }
          return '{"summary":"s","ops":[{"op":"replace","id":1,"text":"محضر اجتماع الأحد"}]}';
        };
      final c = controllerFor(doc, model);
      await c.suggest();
      final m = c.messages.last;
      expect(m.tips.map((t) => t.text), [
        'أضف عنوانا واضحا',
        'اذكر موعد الاجتماع',
      ]);
      expect(doc.text, startsWith('اجتماع الأحد'));
      await c.applyTip(m, 0);
      expect(m.tips[0].applied, isTrue);
      final proposal = c.messages.last.proposal;
      expect(proposal, isNotNull);
      expect(
        doc.text,
        startsWith('اجتماع الأحد'),
      ); // still waiting for approval
      expect(await c.apply(c.messages.last), isTrue);
      expect(doc.text, startsWith('محضر اجتماع الأحد'));
      c.dismissTip(m, 1);
      expect(m.tips[1].dismissed, isTrue);
    });

    test('suggestions that are not a list are an error, not a crash', () async {
      final c = controllerFor(
        _Doc('نص'),
        _Model()..onChat = (_) async => 'Sorry, I cannot.',
      );
      await c.suggest();
      expect(c.messages.last.error, isTrue);
      expect(c.messages.last.tips, isEmpty);
    });

    test('a read-only document offers no insertion', () async {
      final doc = _Doc('نص')..selection = (2, 2);
      final c = controllerFor(
        doc,
        _Model()..onChat = (_) async => 'x',
        canEdit: false,
      );
      await c.complete();
      expect(c.acceptCompletion(c.messages.last), isFalse);
    });
  });

  group('documents keep NDJSON', () {
    test('the block parser used by the generator is unchanged', () {
      final blocks = AiBlockParser.parseAll(
        '{"t":"meta","title":"x"}\n{"t":"p","text":"a"}\n',
      );
      expect(blocks.whereType<ParagraphBlock>().single.text, 'a');
    });
  });

  group('panel (widget)', () {
    Future<(AiAssistantController, _Doc)> pump(
      WidgetTester tester, {
      required Locale locale,
      required _Model model,
      String text = 'مرحبا',
    }) async {
      final doc = _Doc(text);
      final controller = controllerFor(doc, model);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: AiAssistantPanel(
                controller: controller,
                onClose: () {},
                expanded: false,
                onToggleExpand: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (controller, doc);
    }

    testWidgets('Arabic UI: ask, see the streamed answer right-to-left', (
      tester,
    ) async {
      final (_, _) = await pump(
        tester,
        locale: const Locale('ar'),
        model: _Model(chunks: ['الإجابة ', 'جاهزة']),
      );
      expect(find.text('لخّص'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('ai-composer')),
        'لخص الملف',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ai-send')));
      await tester.pumpAndSettle();
      expect(find.text('لخص الملف'), findsOneWidget);
      expect(
        find.textContaining('الإجابة جاهزة', findRichText: true),
        findsOneWidget,
      );
      final direction = Directionality.of(
        tester.element(
          find.textContaining('الإجابة جاهزة', findRichText: true),
        ),
      );
      expect(direction, TextDirection.rtl);
    });

    testWidgets('English UI: left-to-right answer and quick actions', (
      tester,
    ) async {
      await pump(
        tester,
        locale: const Locale('en'),
        model: _Model(chunks: ['All good']),
        text: 'Hello',
      );
      expect(find.text('Summarise'), findsOneWidget);
      expect(find.text('Proofread'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('ai-composer')),
        'Summarize it',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ai-send')));
      await tester.pumpAndSettle();
      final direction = Directionality.of(
        tester.element(find.textContaining('All good', findRichText: true)),
      );
      expect(direction, TextDirection.ltr);
    });

    testWidgets('a proposal shows Apply / Reject / Revise and applies', (
      tester,
    ) async {
      final (controller, doc) = await pump(
        tester,
        locale: const Locale('en'),
        model: _Model(
          reply: '{"summary":"Added a line","ops":[{"op":"insert_after","id":1,"text":"Added"}]}',
        ),
        text: 'First',
      );
      await tester.enterText(
        find.byKey(const ValueKey('ai-composer')),
        'Add a line after the first',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ai-send')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ai-apply')), findsOneWidget);
      expect(find.byKey(const ValueKey('ai-reject')), findsOneWidget);
      expect(find.byKey(const ValueKey('ai-revise')), findsOneWidget);
      expect(doc.text, 'First');
      await tester.tap(find.byKey(const ValueKey('ai-apply')));
      await tester.pumpAndSettle();
      expect(doc.text, 'First\nAdded');
      expect(find.byKey(const ValueKey('ai-undo')), findsOneWidget);
      expect(controller.messages.last.proposal!.state, AiProposalState.applied);
    });

    testWidgets('selected text shows actions that act on it', (tester) async {
      final model = _Model(
        reply: '{"summary":"Fixed","ops":[{"op":"replace","id":1,"text":"Hello world"}]}',
      );
      final (controller, doc) = await pump(
        tester,
        locale: const Locale('en'),
        model: model,
        text: 'Helo wrld',
      );
      expect(find.byKey(const ValueKey('ai-selection-bar')), findsNothing);
      doc.select(0, 9);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ai-selection-bar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ai-sel-fix')));
      await tester.pumpAndSettle();
      expect(controller.messages.first.text, contains('Fix the spelling'));
      expect(controller.messages.last.proposal, isNotNull);
      expect(model.chatted.single.last.content, contains('Helo wrld'));
    });

    testWidgets('changes have checkboxes and only ticked ones apply', (
      tester,
    ) async {
      final (controller, doc) = await pump(
        tester,
        locale: const Locale('en'),
        model: _Model(
          reply: '{"summary":"s","ops":[{"op":"replace","id":1,"text":"A"},{"op":"replace","id":2,"text":"B"}]}',
        ),
        text: 'a\nb',
      );
      unawaited(controller.send('Capitalise the lines', intent: AiIntent.edit));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ai-change-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('ai-change-1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ai-change-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ai-apply')));
      await tester.pumpAndSettle();
      expect(doc.text, 'a\nB');
    });

    testWidgets('a custom command is created, shown, run and deleted', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final model = _Model(chunks: ['Done']);
      final (controller, _) = await pump(
        tester,
        locale: const Locale('en'),
        model: model,
        text: 'notes',
      );
      await tester.tap(find.byKey(const ValueKey('ai-cmd-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('ai-cmd-name')),
        'Bullets',
      );
      await tester.enterText(
        find.byKey(const ValueKey('ai-cmd-prompt')),
        'Turn the notes into bullet points',
      );
      await tester.tap(find.byKey(const ValueKey('ai-cmd-save')));
      await tester.pumpAndSettle();
      expect(find.text('Bullets'), findsOneWidget);
      await tester.tap(find.text('Bullets'));
      await tester.pumpAndSettle();
      expect(
        controller.messages.first.text,
        'Turn the notes into bullet points',
      );
      expect(controller.messages.last.text, 'Done');

      await tester.longPress(find.text('Bullets'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ai-cmd-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Bullets'), findsNothing);
    });

    testWidgets('sources appear under an answer and open the paragraph', (
      tester,
    ) async {
      await pump(
        tester,
        locale: const Locale('en'),
        model: _Model(chunks: ['The rent is 900 [¶2].']),
        text: 'Intro\nRent: 900 per month',
      );
      await tester.enterText(
        find.byKey(const ValueKey('ai-composer')),
        'What is the rent?',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ai-send')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ai-source-2')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ai-source-2')));
      await tester.pumpAndSettle();
      expect(find.text('Rent: 900 per month'), findsOneWidget);
    });

    testWidgets('the mode menu and preferences are reachable in the panel', (
      tester,
    ) async {
      await pump(
        tester,
        locale: const Locale('en'),
        model: _Model(chunks: ['x']),
      );
      expect(find.byKey(const ValueKey('ai-mode-menu')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ai-prefs-button')));
      await tester.pumpAndSettle();
      expect(find.text('AI preferences'), findsOneWidget);
      expect(find.byKey(const ValueKey('ai-mode-concise')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ai-mode-concise')));
      await tester.pumpAndSettle();
    });
  });
}
