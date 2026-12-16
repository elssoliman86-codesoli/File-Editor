import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai_client.dart';
import '../ai_config.dart';
import '../ai_edit.dart';
import '../ai_edit_diff.dart';
import '../ai_source_text.dart' show AiNoTextException;
import '../preferences/ai_preferences.dart';
import '../strategy/ai_task_detector.dart';
import 'ai_chat_message.dart';
import 'ai_chat_prompts.dart';
import 'ai_chat_service.dart';
import 'ai_chat_text.dart';
import 'ai_doc_translator.dart';
import 'ai_document_handle.dart';
import 'ai_retriever.dart';

/// One conversation: the assistant panel of one open document.
class AiAssistantController extends ChangeNotifier {
  AiAssistantController({
    required this.key,
    required this.preferences,
    required this.clientFactory,
    this.detector = const AiTaskDetector(),
  });

  final String key;

  /// Current preferences (read on every message).
  final AiPreferences Function() preferences;

  /// A client for the saved connection, or null when it is not set up.
  final AiClient? Function() clientFactory;
  final AiTaskDetector detector;

  final List<AiChatMessage> messages = [];
  AiDocumentHandle? handle;

  /// What the user picked in the panel; null means "decide automatically".
  AiResponseMode? modeOverride;
  AiTask? taskOverride;
  AiIntent? intentOverride;

  bool busy = false;
  int _nextId = 1;
  int _run = 0;
  StreamSubscription<String>? _sub;
  Completer<void>? _streamDone;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  /// The editor attaches itself while it is open.
  void attach(AiDocumentHandle value) {
    handle = value;
  }

  void setMode(AiResponseMode? mode) {
    modeOverride = mode;
    notifyListeners();
  }

  void setTask(AiTask? task) {
    taskOverride = task;
    notifyListeners();
  }

  void setIntent(AiIntent? intent) {
    intentOverride = intent;
    notifyListeners();
  }

  AiChatMessage? get pendingProposalMessage {
    for (final m in messages.reversed) {
      if (m.proposal?.state == AiProposalState.pending) return m;
    }
    return null;
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    _lastNotify = DateTime.now();
    super.notifyListeners();
  }

  void _notifyThrottled() {
    if (DateTime.now().difference(_lastNotify).inMilliseconds >= 60) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    super.dispose();
  }

  // -- sending -------------------------------------------------------------

  /// Sends [text]. [task]/[intent] override the automatic detection (the
  /// quick-action buttons use them).
  Future<void> send(
    String text, {
    AiTask? task,
    AiIntent? intent,
    bool addUser = true,
  }) async {
    final instruction = text.trim();
    if (instruction.isEmpty || busy) return;
    final user = AiChatMessage(
      id: _nextId++,
      role: AiChatRole.user,
      text: instruction,
      forcedTask: task ?? taskOverride,
      forcedIntent: intent ?? intentOverride,
    );
    if (addUser) messages.add(user);
    final previous = [
      for (final m in messages)
        if (!identical(m, user)) m,
    ];
    final reply = AiChatMessage(
      id: _nextId++,
      role: AiChatRole.assistant,
      streaming: true,
    );
    messages.add(reply);
    busy = true;
    final run = ++_run;
    notifyListeners();

    try {
      final h = handle;
      final client = clientFactory();
      if (h == null) throw const AiException('No document is open.');
      if (client == null) {
        reply
          ..notConfigured = true
          ..error = true;
        return;
      }
      final prefs = preferences();
      final items = await h.read();
      if (run != _run) return;
      final engine = AiEditEngine(items);
      final (start, end) = h.selection();
      final selected = engine.selectedIds(start, end);
      final detection = detector.detect(
        instruction,
        hasSelection: selected.isNotEmpty,
        forcedTask: user.forcedTask,
        forcedIntent: user.forcedIntent,
      );
      reply
        ..task = detection.task
        ..intent = detection.intent;

      if (detection.documentRequest && user.forcedIntent == null) {
        reply
          ..hint = AiHint.generator
          ..streaming = false;
        return;
      }

      final service = AiChatService(client);
      final canEdit = detection.intent == AiIntent.edit && h.canEdit;
      reply.intent = canEdit ? AiIntent.edit : AiIntent.ask;
      if (canEdit && detection.task == AiTask.translation && selected.isEmpty) {
        await _translateDocument(
          service,
          client,
          engine,
          detection,
          prefs,
          h,
          previous,
          instruction,
          reply,
          run,
        );
      } else if (canEdit) {
        await _edit(
          service,
          engine,
          detection,
          prefs,
          h,
          selected,
          previous,
          instruction,
          reply,
          run,
        );
      } else {
        await _ask(
          service,
          detection,
          prefs,
          h,
          items,
          selected,
          previous,
          instruction,
          reply,
          run,
        );
      }
    } on Object catch (e) {
      if (run == _run) {
        reply
          ..error = true
          ..text = describeError(e);
      }
    } finally {
      if (run == _run) {
        reply.streaming = false;
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _ask(
    AiChatService service,
    AiDetection detection,
    AiPreferences prefs,
    AiDocumentHandle h,
    List<EditItem> items,
    List<int> selected,
    List<AiChatMessage> previous,
    String instruction,
    AiChatMessage reply,
    int run,
  ) async {
    final buffer = StringBuffer();
    final done = Completer<void>();
    _streamDone = done;
    final paragraphs = AiRetriever.paragraphs(items);
    final stream = AiChatService.needsChunks(items, selected, detection)
        ? service.summarizeInChunks(
            detection: detection,
            prefs: prefs,
            documentName: h.name,
            items: items,
            history: previous,
            instruction: instruction,
            modeOverride: modeOverride,
            progress: (n, total) {
              if (run != _run) return;
              reply.status = n >= total ? '' : '${n + 1}/$total';
              _notifyThrottled();
            },
          )
        : service.answer(
            detection: detection,
            prefs: prefs,
            documentName: h.name,
            items: items,
            selectedIds: selected,
            history: previous,
            instruction: instruction,
            modeOverride: modeOverride,
          );
    _sub = stream.listen(
      (chunk) {
        if (run != _run) return;
        buffer.write(chunk);
        reply
          ..status = ''
          ..text = AiChatText.clean(buffer.toString());
        _notifyThrottled();
      },
      onError: (Object e) {
        if (run == _run) {
          reply
            ..error = true
            ..text = describeError(e);
        }
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future;
    _sub = null;
    if (run == _run && !reply.error && reply.text.trim().isEmpty) {
      reply
        ..error = true
        ..text = 'The model returned an empty answer.';
    }
    if (run == _run && !reply.error) {
      reply.sources = AiRetriever.sources(reply.text, paragraphs);
    }
  }

  Future<void> _edit(
    AiChatService service,
    AiEditEngine engine,
    AiDetection detection,
    AiPreferences prefs,
    AiDocumentHandle h,
    List<int> selected,
    List<AiChatMessage> previous,
    String instruction,
    AiChatMessage reply,
    int run,
  ) async {
    final outline = engine.outline();
    final snapshot = AiEditSnapshot.of(engine.items);
    // A new proposal replaces any that is still waiting.
    for (final m in previous) {
      if (m.proposal?.state == AiProposalState.pending) {
        m.proposal!.state = AiProposalState.superseded;
      }
    }
    final result = await service.edit(
      engine: engine,
      detection: detection,
      prefs: prefs,
      documentName: h.name,
      plain: h.plain,
      selectedIds: selected,
      history: previous,
      instruction: instruction,
      modeOverride: modeOverride,
    );
    if (run != _run) return;
    reply.text = result.summary;
    if (result.changedAnything) {
      reply.proposal = AiProposal(
        plan: result.plan,
        outline: outline,
        changes: diffEdit(snapshot, result.items),
        skipped: result.skipped.length,
        groups: await _groups(h, result.plan, snapshot),
      );
    } else if (result.summary.isEmpty) {
      reply.text = result.skipped.isEmpty
          ? ''
          : result.skipped.take(2).join('\n');
    }
  }

  /// Translates the whole open document in pieces and offers the result as
  /// a proposal to apply or reject.
  Future<void> _translateDocument(
    AiChatService service,
    AiClient client,
    AiEditEngine engine,
    AiDetection detection,
    AiPreferences prefs,
    AiDocumentHandle h,
    List<AiChatMessage> previous,
    String instruction,
    AiChatMessage reply,
    int run,
  ) async {
    final outline = engine.outline();
    final snapshot = AiEditSnapshot.of(engine.items);
    for (final m in previous) {
      if (m.proposal?.state == AiProposalState.pending) {
        m.proposal!.state = AiProposalState.superseded;
      }
    }
    final (name, language) = targetOf(instruction, engine.items);
    reply.translating = true;
    final plan =
        await AiDocTranslator(
          client,
          temperature: service.temperatures.temperature(
            AiTask.translation,
            prefs,
          ),
        ).plan(
          engine.items,
          target: name,
          targetLanguage: language,
          arabicSummary: detection.language == AiLanguage.ar,
          cancelled: () => run != _run,
          progress: (done, total) {
            if (run != _run) return;
            reply.status = done >= total ? '' : '${done + 1}/$total';
            _notifyThrottled();
          },
        );
    if (run != _run) return;
    reply
      ..translating = false
      ..status = '';
    final result = engine.apply(plan);
    reply.text = plan.summary;
    if (result.changedAnything) {
      reply.proposal = AiProposal(
        plan: result.plan,
        outline: outline,
        changes: diffEdit(snapshot, result.items),
        skipped: result.skipped.length,
        groups: await _groups(h, result.plan, snapshot),
      );
    } else {
      reply.text = detection.language == AiLanguage.ar
          ? 'لا يوجد نص يحتاج إلى ترجمة.'
          : 'There is no text to translate.';
    }
  }

  /// The language to translate into: the one the message names, otherwise
  /// the opposite of the document's own language.
  static (String, AiLanguage) targetOf(String message, List<EditItem> items) {
    final text = AiTaskDetector.normalize(message);
    if (RegExp(r'انجليز|english').hasMatch(text)) {
      return ('English', AiLanguage.en);
    }
    if (RegExp(r'عربي|عربيه|arabic').hasMatch(text)) {
      return ('Arabic', AiLanguage.ar);
    }
    final sample = items
        .where((i) => i.kind == EditKind.line)
        .map((i) => i.text)
        .join(' ');
    return AiTaskDetector.languageOf(sample) == AiLanguage.ar
        ? ('English', AiLanguage.en)
        : ('Arabic', AiLanguage.ar);
  }

  // -- completion and suggestions -------------------------------------------

  /// The text before and after [cursor] (editor offsets), cut to what a
  /// continuation needs.
  static (String, String) aroundCursor(
    List<EditItem> items,
    int cursor, {
    int before = 1500,
    int after = 300,
  }) {
    final b = StringBuffer();
    final a = StringBuffer();
    String textOf(EditItem i) => switch (i.kind) {
      EditKind.line => i.text,
      EditKind.table => i.table!.rows
          .map((r) => r.map((c) => c.text).join(' | '))
          .join('\n'),
      EditKind.opaque => '',
    };
    for (final item in items) {
      final text = textOf(item);
      if (item.end <= cursor) {
        b
          ..write(text)
          ..write('\n');
      } else if (item.start >= cursor) {
        a
          ..write(text)
          ..write('\n');
      } else {
        final cut = (cursor - item.start).clamp(0, text.length);
        b.write(text.substring(0, cut));
        a
          ..write(text.substring(cut))
          ..write('\n');
      }
    }
    var bs = b.toString();
    var as = a.toString();
    if (bs.length > before) bs = bs.substring(bs.length - before);
    if (as.length > after) as = as.substring(0, after);
    return (bs, as);
  }

  /// Suggests a few words to continue the text at the cursor. Nothing is
  /// written to the document until the user accepts.
  Future<void> complete() async {
    if (busy) return;
    final reply = AiChatMessage(
      id: _nextId++,
      role: AiChatRole.assistant,
      streaming: true,
    );
    messages.add(reply);
    busy = true;
    final run = ++_run;
    notifyListeners();
    try {
      final h = handle;
      final client = clientFactory();
      if (h == null) throw const AiException('No document is open.');
      if (client == null) {
        reply
          ..notConfigured = true
          ..error = true;
        return;
      }
      final items = await h.read();
      if (run != _run) return;
      final (cursor, _) = h.selection();
      final (before, after) = aroundCursor(items, cursor);
      if (before.trim().isEmpty) {
        reply.hint = AiHint.needsText;
        return;
      }
      final prefs = preferences();
      final language = AiTaskDetector.languageOf(before);
      final service = AiChatService(client);
      final text = await client.chat(
        [
          AiMessage(
            'system',
            [
              'You continue a text the user is writing, exactly where the '
                  'cursor is. Write only the continuation: one or two '
                  'sentences in the same language, voice and tense, that '
                  'follow naturally. Do not repeat what is already written, '
                  'do not answer questions, do not use quotes, headings or '
                  'lists, and do not explain.',
              service.strategy.editStyle(
                task: AiTask.general,
                prefs: prefs,
                language: language,
                modeOverride: modeOverride,
              ),
            ].join('\n\n'),
          ),
          AiMessage(
            'user',
            'TEXT BEFORE THE CURSOR:\n$before\n'
            '${after.trim().isEmpty ? '' : '\nTEXT AFTER THE CURSOR (do not repeat it):\n$after\n'}'
            '\nWrite the continuation now.',
          ),
        ],
        temperature: service.temperatures.temperature(AiTask.general, prefs),
        maxTokens: 160,
      );
      if (run != _run) return;
      var out = AiChatText.clean(text).trim();
      if (out.length > 600) out = out.substring(0, 600);
      if (out.isEmpty) {
        reply
          ..error = true
          ..text = 'The model returned an empty answer.';
        return;
      }
      // A space between the existing word and the new one.
      final needsSpace =
          RegExp(r'[\p{L}\p{N}.,;:!?؟،]$', unicode: true).hasMatch(before) &&
          RegExp(r'^[\p{L}\p{N}]', unicode: true).hasMatch(out);
      reply.completion = needsSpace ? ' $out' : out;
    } on Object catch (e) {
      if (run == _run) {
        reply
          ..error = true
          ..text = describeError(e);
      }
    } finally {
      if (run == _run) {
        reply.streaming = false;
        busy = false;
        notifyListeners();
      }
    }
  }

  /// Puts an offered continuation into the document at the cursor.
  bool acceptCompletion(AiChatMessage message) {
    final insert = handle?.insertAtCursor;
    if (insert == null ||
        message.completion.isEmpty ||
        message.completionState != AiProposalState.pending) {
      return false;
    }
    insert(message.completion);
    message.completionState = AiProposalState.applied;
    notifyListeners();
    return true;
  }

  void dismissCompletion(AiChatMessage message) {
    if (message.completionState != AiProposalState.pending) return;
    message.completionState = AiProposalState.rejected;
    notifyListeners();
  }

  /// Asks for a few concrete improvements to the selection (or the whole
  /// document). They are only listed; each one is applied through the normal
  /// review when the user taps it.
  Future<void> suggest() async {
    if (busy) return;
    final reply = AiChatMessage(
      id: _nextId++,
      role: AiChatRole.assistant,
      streaming: true,
    );
    messages.add(reply);
    busy = true;
    final run = ++_run;
    notifyListeners();
    try {
      final h = handle;
      final client = clientFactory();
      if (h == null) throw const AiException('No document is open.');
      if (client == null) {
        reply
          ..notConfigured = true
          ..error = true;
        return;
      }
      final items = await h.read();
      if (run != _run) return;
      final (start, end) = h.selection();
      final selected = AiEditEngine(items).selectedIds(start, end);
      final context = AiChatPrompts.context(
        items,
        selected,
        budget: 6000,
      );
      final body = context.selection.isNotEmpty
          ? context.selection
          : context.text;
      if (body.trim().isEmpty) {
        reply.hint = AiHint.needsText;
        return;
      }
      final language = AiTaskDetector.languageOf(body);
      final text = await client.chat(
        [
          AiMessage(
            'system',
            'You review a document and suggest at most 5 concrete '
            'improvements: clarity, structure, missing information, tone, '
            'mistakes. Answer with ONLY a JSON array of strings. Each string '
            'is one short instruction (under 120 characters) that could be '
            'given to an editor, written in ${language == AiLanguage.ar ? 'Arabic' : 'the language of the document'}, '
            'for example "Add a one-sentence summary at the top". Do not '
            'suggest what the text already does and do not repeat yourself.',
          ),
          AiMessage('user', body),
        ],
        temperature: 0.4,
        maxTokens: 500,
      );
      if (run != _run) return;
      final parsed = AiDocTranslator.parse(text) ?? const <String>[];
      final tips = [
        for (final t in parsed)
          if (t.trim().isNotEmpty) AiTip(t.trim()),
      ].take(5).toList();
      if (tips.isEmpty) {
        reply
          ..error = true
          ..text = 'The model did not return usable suggestions.';
        return;
      }
      reply.tips = tips;
    } on Object catch (e) {
      if (run == _run) {
        reply
          ..error = true
          ..text = describeError(e);
      }
    } finally {
      if (run == _run) {
        reply.streaming = false;
        busy = false;
        notifyListeners();
      }
    }
  }

  /// Runs a suggestion as an edit request (which then waits for approval).
  Future<void> applyTip(AiChatMessage message, int index) async {
    if (busy || index < 0 || index >= message.tips.length) return;
    final tip = message.tips[index];
    if (tip.applied || tip.dismissed) return;
    tip.applied = true;
    notifyListeners();
    await send(tip.text, intent: AiIntent.edit);
  }

  void dismissTip(AiChatMessage message, int index) {
    if (index < 0 || index >= message.tips.length) return;
    message.tips[index].dismissed = true;
    notifyListeners();
  }

  /// Plans with more operations than this are shown as one change.
  static const maxSplitOps = 60;

  /// Applies every operation on its own to a fresh copy of the document to
  /// find out what each one changes.
  Future<List<AiOpChange>> _groups(
    AiDocumentHandle h,
    AiEditPlan plan,
    AiEditSnapshot snapshot,
  ) async {
    if (plan.ops.length < 2 || plan.ops.length > maxSplitOps) return const [];
    final out = <AiOpChange>[];
    for (var i = 0; i < plan.ops.length; i++) {
      final engine = AiEditEngine(await h.read());
      final result = engine.apply(AiEditPlan('', [plan.ops[i]]));
      if (!result.changedAnything) continue;
      final changes = diffEdit(snapshot, result.items);
      if (changes.isNotEmpty) out.add(AiOpChange(i, changes));
    }
    return out.length < 2 ? const [] : out;
  }

  /// Accepts or rejects one change of a pending proposal.
  void setChangeAccepted(AiChatMessage message, int group, bool accepted) {
    final proposal = message.proposal;
    if (proposal == null ||
        proposal.state != AiProposalState.pending ||
        group < 0 ||
        group >= proposal.groups.length) {
      return;
    }
    proposal.groups[group].accepted = accepted;
    notifyListeners();
  }

  // -- stopping, clearing, regenerating -----------------------------------

  Future<void> stop() async {
    if (!busy) return;
    _run++;
    // Not awaited: a generator that is waiting on the network only finishes
    // cancelling at its next chunk, and the user must not wait for that.
    unawaited(_sub?.cancel());
    _sub = null;
    if (!(_streamDone?.isCompleted ?? true)) _streamDone!.complete();
    for (final m in messages) {
      m.streaming = false;
    }
    if (messages.isNotEmpty &&
        !messages.last.isUser &&
        messages.last.text.trim().isEmpty &&
        messages.last.completion.isEmpty &&
        messages.last.tips.isEmpty &&
        messages.last.proposal == null) {
      messages.removeLast();
    }
    busy = false;
    notifyListeners();
  }

  Future<void> clear() async {
    await stop();
    messages.clear();
    notifyListeners();
  }

  /// Asks the same thing again and replaces the last answer.
  Future<void> regenerate() async {
    if (busy) return;
    final lastAssistant = messages.lastIndexWhere((m) => !m.isUser);
    if (lastAssistant < 0) return;
    final userIndex = messages.lastIndexWhere((m) => m.isUser, lastAssistant);
    if (userIndex < 0) return;
    final user = messages[userIndex];
    if (messages[lastAssistant].proposal?.state == AiProposalState.applied) {
      return; // an applied change is undone first
    }
    messages.removeRange(lastAssistant, messages.length);
    await send(
      user.text,
      task: user.forcedTask,
      intent: user.forcedIntent,
      addUser: false,
    );
  }

  // -- proposals and answers ----------------------------------------------

  /// Applies a proposal to the document as it is now. Returns false when the
  /// document changed since the proposal was made (the user should ask again
  /// or revise).
  Future<bool> apply(AiChatMessage message) async {
    final proposal = message.proposal;
    final h = handle;
    if (proposal == null ||
        h == null ||
        proposal.state != AiProposalState.pending) {
      return false;
    }
    final engine = AiEditEngine(await h.read());
    if (engine.outline() != proposal.outline) {
      proposal.state = AiProposalState.stale;
      notifyListeners();
      return false;
    }
    if (proposal.groups.isNotEmpty && proposal.acceptedCount == 0) return false;
    final result = engine.apply(proposal.effectivePlan);
    if (!result.changedAnything) return false;
    h.write!(result.items);
    proposal.state = AiProposalState.applied;
    notifyListeners();
    return true;
  }

  void reject(AiChatMessage message) {
    final proposal = message.proposal;
    if (proposal == null || proposal.state != AiProposalState.pending) return;
    proposal.state = AiProposalState.rejected;
    notifyListeners();
  }

  void undo(AiChatMessage message) {
    final proposal = message.proposal;
    if (proposal == null || proposal.state != AiProposalState.applied) return;
    handle?.undo?.call();
    proposal.state = AiProposalState.undone;
    notifyListeners();
  }

  /// Puts the text of an answer into the document, after the selection or
  /// at the end. Returns false when nothing could be inserted.
  Future<bool> insertAnswer(AiChatMessage message) async {
    final h = handle;
    if (h == null || !h.canEdit || message.text.trim().isEmpty) return false;
    final engine = AiEditEngine(await h.read());
    final (start, end) = h.selection();
    final selected = engine.selectedIds(start, end);
    final lines = AiChatText.toLines(message.text, plain: h.plain);
    if (lines.isEmpty) return false;
    final result = engine.apply(
      AiEditPlan('', [
        {
          'op': 'insert_lines',
          if (selected.isNotEmpty) 'id': selected.last,
          'lines': lines,
        },
      ]),
    );
    if (!result.changedAnything) return false;
    h.write!(result.items);
    return true;
  }
}

/// An error as the user should read it.
String describeError(Object e) {
  if (e is AiException) return e.message;
  if (e is AiNoTextException) {
    return 'This file has no readable text (it may be a scan).';
  }
  return '$e';
}

/// Keeps one conversation per open document for as long as the app runs.
class AiAssistantRegistry {
  AiAssistantRegistry(this._ref);
  final Ref _ref;
  final Map<String, AiAssistantController> _controllers = {};

  AiAssistantController of(String key) => _controllers.putIfAbsent(
    key,
    () => AiAssistantController(
      key: key,
      preferences: () => _ref.read(aiPreferencesProvider),
      clientFactory: () {
        final config = _ref.read(aiConfigProvider);
        return config.ready ? AiClient(config) : null;
      },
    ),
  );

  void forget(String key) => _controllers.remove(key)?.dispose();
}

final aiAssistantRegistryProvider = Provider<AiAssistantRegistry>(
  AiAssistantRegistry.new,
);
