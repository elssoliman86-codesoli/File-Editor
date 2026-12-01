import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:document_core/document_core.dart';
import 'package:flutter/foundation.dart';

import '../../data/models/document_record.dart';
import '../../data/repositories/workspace_repository.dart';
import 'ai_blocks.dart';
import 'ai_diagram.dart';
import 'ai_helper.dart';
import 'ai_planner.dart';
import 'ai_prompts.dart';
import 'ai_render.dart';
import 'ai_render_pdf.dart';
import 'ai_web.dart';

enum AiPhase {
  analyzing,
  asking,
  researching,
  writing,
  finishing,
  done,
  failed,
}

/// One generation: plan → single questions form → research → live writing →
/// photos and diagrams → saved document. Also handles later revisions.
class AiSession extends ChangeNotifier {
  AiSession({
    required this.planner,
    required this.request,
    this.assist,
    this.helper,
    AiWeb? web,
  }) : _web = web ?? planner.web;

  final AiPlanner planner;
  final AiRequest request;

  /// Set when this run works on an existing file (AI assistant).
  final AiAssistTask? assist;

  /// Optional web chat that researches first (null = API model only).
  final AiHelper? helper;
  final AiWeb _web;

  /// Why the helper chat was skipped, if it failed (shown, not fatal).
  Object? helperError;

  AiPhase phase = AiPhase.analyzing;
  AiAnalysis analysis = const AiAnalysis();
  final List<AiBlock> blocks = [];
  Object? error;
  bool revising = false;

  /// Set when the model failed half-way but a usable part of the document
  /// had already been written: the part is kept and can be saved.
  Object? partialError;

  Map<String, String> _answers = {};
  Completer<Map<String, String>>? _asking;
  final List<Future<void>> _media = [];
  bool _cancelled = false;
  bool _busy = false;

  AiStyle get style {
    final info = AiDocumentInfo.of(
      blocks,
      fallback: AiStyle(rtl: analysis.arabic, colors: request.colors),
    );
    return AiStyle(colors: request.colors, accent: info.accent, rtl: info.rtl);
  }

  bool get isBusy => _busy;

  void _set(AiPhase next) {
    phase = next;
    notifyListeners();
  }

  void cancel() {
    _cancelled = true;
    if (_asking?.isCompleted == false) _asking!.complete(const {});
  }

  /// Runs the whole first generation. Errors end in [AiPhase.failed].
  Future<void> start() async {
    if (_busy) return;
    _busy = true;
    _cancelled = false;
    error = null;
    partialError = null;
    blocks.clear();
    try {
      _set(AiPhase.analyzing);
      final task = assist;
      if (task != null) {
        analysis = AiAnalysis(
          language: RegExp(r'[\u0600-\u06FF]').hasMatch(task.sourceText)
              ? 'ar'
              : 'en',
        );
        var helped = '';
        if (helper != null) {
          _set(AiPhase.researching);
          helped = await _askHelper(
            AiPrompts.helperForAssist(
              instruction: task.instruction,
              source: task.sourceText,
            ),
          );
          if (_cancelled) return;
        }
        _set(AiPhase.writing);
        await _consumeKeepingPartial(
          planner.assist(request, task, helper: helped),
        );
        if (_cancelled) return;
        _set(AiPhase.finishing);
        await _finishMedia();
        _set(AiPhase.done);
        return;
      }
      analysis = await planner.analyze(request);
      if (_cancelled) return;
      if (analysis.questions.isNotEmpty) {
        _asking = Completer<Map<String, String>>();
        _set(AiPhase.asking);
        _answers = await _asking!.future;
        if (_cancelled) return;
      }
      _set(AiPhase.researching);
      final sources = await planner.research(analysis);
      if (_cancelled) return;
      final helped = helper == null
          ? ''
          : await _askHelper(
              planner.helperQuestion(request, analysis, _answers),
            );
      if (_cancelled) return;
      _set(AiPhase.writing);
      await _consumeKeepingPartial(
        planner.generate(
          request,
          analysis,
          _answers,
          sources: sources,
          helper: helped,
        ),
      );
      if (_cancelled) return;
      _set(AiPhase.finishing);
      await _finishMedia();
      _set(AiPhase.done);
    } on Object catch (e) {
      error = e;
      _set(AiPhase.failed);
    } finally {
      _busy = false;
    }
  }

  /// Fewest blocks worth keeping when the model fails half-way.
  static const _minPartialBlocks = 3;

  /// Like [_consume], but a failure after some real content keeps that
  /// content (see [partialError]) instead of losing the whole document.
  Future<void> _consumeKeepingPartial(Stream<AiBlock> stream) async {
    try {
      await _consume(stream);
    } on Object catch (e) {
      if (_cancelled || blocks.length < _minPartialBlocks) rethrow;
      partialError = e;
      notifyListeners();
    }
  }

  /// Asks the web chat; a failure never stops the run, the API model simply
  /// writes without the extra material.
  Future<String> _askHelper(String prompt) async {
    helperError = null;
    try {
      return (await helper!.ask(prompt)).trim();
    } on Object catch (e) {
      helperError = e;
      notifyListeners();
      return '';
    }
  }

  /// The short name of the result chosen by the model ("ملخص"), if any.
  String get label {
    for (final block in blocks) {
      if (block is MetaBlock && block.label.isNotEmpty) return block.label;
    }
    return '';
  }

  /// The single questions form was filled in.
  void submitAnswers(Map<String, String> answers) {
    if (_asking?.isCompleted == false) _asking!.complete(answers);
  }

  /// Applies a modification asked by the user and streams the new document.
  Future<void> revise(String instruction) async {
    if (_busy || instruction.trim().isEmpty) return;
    _busy = true;
    revising = true;
    final before = List<AiBlock>.of(blocks);
    final cache = <String, Uint8List>{};
    for (final b in before) {
      final key = _mediaKey(b);
      if (key != null && _bytesOf(b) != null) cache[key] = _bytesOf(b)!;
    }
    try {
      blocks.clear();
      _set(AiPhase.writing);
      await _consume(
        planner.revise(request, before, instruction.trim()),
        cache: cache,
      );
      _set(AiPhase.finishing);
      await _finishMedia();
      error = null;
      _set(AiPhase.done);
    } on Object catch (e) {
      // Keep the previous document when a revision fails.
      blocks
        ..clear()
        ..addAll(before);
      error = e;
      _set(AiPhase.done);
    } finally {
      revising = false;
      _busy = false;
      notifyListeners();
    }
  }

  static String? _mediaKey(AiBlock b) => switch (b) {
    ImageBlock() => 'i|${b.url}|${b.query}',
    DiagramBlock() => 'd|${b.nodes.join(',')}|${b.edges.join(',')}',
    _ => null,
  };

  static Uint8List? _bytesOf(AiBlock b) => switch (b) {
    ImageBlock() => b.bytes,
    DiagramBlock() => b.bytes,
    _ => null,
  };

  Future<void> _consume(
    Stream<AiBlock> stream, {
    Map<String, Uint8List> cache = const {},
  }) async {
    _media.clear();
    await for (final block in stream) {
      if (_cancelled) return;
      if (block is ImageBlock) {
        if (!request.photos) continue;
        final cached = cache[_mediaKey(block)];
        if (cached != null) {
          block.bytes = cached;
        } else {
          _media.add(_loadImage(block));
        }
      } else if (block is DiagramBlock) {
        if (!request.diagrams) continue;
        final cached = cache[_mediaKey(block)];
        if (cached != null) {
          block.bytes = cached;
        } else {
          _media.add(_drawDiagram(block));
        }
      } else if (block is SlideBlock && block.imageQuery.isNotEmpty) {
        // Slide photos are not rendered; the query is kept for editing only.
      }
      blocks.add(block);
      notifyListeners();
    }
  }

  Future<void> _loadImage(ImageBlock block) async {
    try {
      block.bytes = await _web.photo(url: block.url, query: block.query);
    } on Object {
      block.bytes = null;
    }
    notifyListeners();
  }

  Future<void> _drawDiagram(DiagramBlock block) async {
    try {
      block.bytes = await AiDiagram.render(
        block,
        rtl: style.rtl,
        accent: style.colors ? style.accent : '#334155',
      );
    } on Object {
      block.bytes = null;
    }
    notifyListeners();
  }

  Future<void> _finishMedia() async {
    await Future.wait(_media);
    // A photo that could not be found leaves no hole in the document.
    blocks.removeWhere((b) => b is ImageBlock && b.bytes == null);
    blocks.removeWhere((b) => b is DiagramBlock && b.bytes == null);
    notifyListeners();
  }

  /// The final file bytes for [request.format].
  Future<Uint8List> buildBytes() async {
    switch (request.format) {
      case AiFormat.pdf:
        return AiPdf.build(blocks, style);
      case AiFormat.markdown:
        return Uint8List.fromList(
          utf8.encode(AiRender.markdown(blocks, style)),
        );
      case AiFormat.txt:
        return Uint8List.fromList(
          utf8.encode(AiRender.plainText(blocks, style)),
        );
      case AiFormat.docx || AiFormat.sheet:
        throw StateError('Word documents are written by persist().');
    }
  }

  /// Writes the document into the workspace (so it shows in the app) and
  /// returns its record.
  Future<DocumentRecord> persist(
    WorkspaceRepository workspace,
    String fileName, {
    String? parentId,
    String? label,
  }) async {
    final s = style;
    switch (request.format) {
      case AiFormat.docx || AiFormat.sheet:
        return workspace.create(
          kind: DocumentKind.docx,
          name: fileName,
          parentId: parentId,
          label: label,
          operations: AiRender.word(blocks, s),
          defaultRtl: s.rtl,
        );
      case AiFormat.pdf:
        return workspace.create(
          kind: DocumentKind.pdf,
          name: fileName,
          parentId: parentId,
          label: label,
          pdfBytes: await buildBytes(),
        );
      case AiFormat.markdown:
        return workspace.create(
          kind: DocumentKind.markdown,
          name: fileName,
          parentId: parentId,
          label: label,
          text: AiRender.markdown(blocks, s),
        );
      case AiFormat.txt:
        return workspace.create(
          kind: DocumentKind.txt,
          name: fileName,
          parentId: parentId,
          label: label,
          text: AiRender.plainText(blocks, s),
        );
    }
  }
}
