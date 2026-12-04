import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:document_core/document_core.dart';
import 'package:flutter/foundation.dart';

import '../../data/models/document_record.dart';
import '../../data/repositories/workspace_repository.dart';
import 'ai_blocks.dart';
import 'ai_attachment.dart';
import 'ai_client.dart';
import 'ai_diagram.dart';
import 'ai_helper.dart';
import 'ai_ocr.dart';
import 'ai_planner.dart';
import 'ai_prompts.dart';
import 'ai_render.dart';
import 'ai_render_pdf.dart';
import 'ai_theme.dart';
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

  /// A short key (see the l10n table) describing a long step that is not a
  /// phase of its own ("reading the scan", "fitting the pages"), or null.
  String? note;

  /// Pages of the last PDF built while fitting the document to the request.
  int? pages;

  /// The request with scanned attachments already read.
  late AiRequest _req = request;
  List<String> _helperImages = const [];
  double _density = 1.0;

  Map<String, String> _answers = {};
  Completer<Map<String, String>>? _asking;
  final List<Future<void>> _media = [];
  bool _cancelled = false;
  bool _busy = false;

  /// A colour that reads well on white (dark enough), else null.
  static String? _usable(String? hex) =>
      hex != null && AiColors.onColor(hex) == '#FFFFFF' ? hex : null;

  AiStyle get style {
    final info = AiDocumentInfo.of(
      blocks,
      fallback: AiStyle(rtl: analysis.arabic, colors: request.colors),
    );
    final theme = AiTheme.resolve(
      request.themeId ?? info.themeId,
      '${info.title}|${analysis.docType}|${request.name}',
    );
    // A study sheet keeps its own red/blue scheme.
    return AiStyle(
      colors: request.colors,
      accent: theme.sheet
          ? theme.accent
          : _usable(info.metaAccent) ?? theme.accent,
      accent2: theme.sheet
          ? theme.accent2
          : _usable(info.metaAccent2) ?? theme.accent2,
      rtl: info.rtl,
      themeId: theme.id,
    );
  }

  bool get isBusy => _busy;

  void _set(AiPhase next, {String? note}) {
    phase = next;
    this.note = note;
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
    pages = null;
    _density = 1.0;
    _req = request;
    blocks.clear();
    try {
      _set(AiPhase.analyzing);
      var task = assist;
      if (task != null && task.needsOcr) {
        task = await _readScan(task);
        if (_cancelled) return;
      }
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
        _helperImages = AiWeb.imageLinks(helped);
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
      if (request.attachments.any((a) => a.needsOcr)) {
        await _readAttachments();
        if (_cancelled) return;
      }
      analysis = await planner.analyze(_req);
      if (_cancelled) return;
      if (analysis.questions.isNotEmpty) {
        _asking = Completer<Map<String, String>>();
        _set(AiPhase.asking);
        _answers = await _asking!.future;
        if (_cancelled) return;
      }
      // Tables, invoices and letters are written from the user's own data:
      // no web research and no research question to the chat.
      final research = AiPlanner.needsResearch(analysis, _req);
      _set(AiPhase.researching);
      final sources = research ? await planner.research(analysis) : '';
      if (_cancelled) return;
      final helped = helper == null || !research
          ? ''
          : await _askHelper(planner.helperQuestion(_req, analysis, _answers));
      if (_cancelled) return;
      _helperImages = AiWeb.imageLinks(helped);
      _set(AiPhase.writing);
      await _consumeKeepingPartial(
        planner.generate(
          _req,
          analysis,
          _answers,
          sources: sources,
          helper: helped,
        ),
      );
      if (_cancelled) return;
      // A sheet without its table is useless: ask once more, plainly.
      if (analysis.docType == AiPlanner.tableType &&
          !blocks.any((b) => b is TableBlock)) {
        blocks.clear();
        notifyListeners();
        await _consumeKeepingPartial(
          planner.generate(
            _req,
            analysis,
            _answers,
            sources: sources,
            helper: helped,
            note:
                'Your previous answer had no readable table. Write the '
                'table block(s) now: one valid JSON object per line, every '
                'string in double quotes, rows as arrays of strings.',
          ),
        );
        if (_cancelled) return;
        if (!blocks.any((b) => b is TableBlock)) {
          partialError = const AiException(
            'The model did not return the table. Try again or pick another model.',
          );
        }
      }
      _set(AiPhase.finishing);
      await _finishMedia();
      if (_cancelled) return;
      await _fitPages();
      _set(AiPhase.done);
    } on Object catch (e) {
      error = e;
      _set(AiPhase.failed);
    } finally {
      _busy = false;
    }
  }

  /// Reads a scanned source (page pictures) with the vision model.
  Future<AiAssistTask> _readScan(AiAssistTask task) async {
    note = 'aiReadingScan';
    notifyListeners();
    final text = await AiOcr(planner.client).read(
      task.scans,
      onProgress: (done, total) {
        note = 'aiReadingScan';
        notifyListeners();
      },
    );
    if (text.trim().isEmpty) {
      throw const AiException('No text could be read from the scanned file.');
    }
    return task.withText(text);
  }

  /// Reads scanned attachments (PDF without text, photos) with the vision
  /// model and replaces them with their text.
  Future<void> _readAttachments() async {
    final ocr = AiOcr(planner.client);
    final resolved = <AiAttachment>[];
    for (final file in request.attachments) {
      if (!file.needsOcr) {
        resolved.add(file);
        continue;
      }
      note = 'aiReadingScan';
      notifyListeners();
      final text = await ocr.read(file.images);
      if (text.trim().isEmpty) {
        throw AiException('No text could be read from "${file.name}".');
      }
      resolved.add(AiAttachment(name: file.name, text: text));
    }
    _req = request.copyWith(attachments: resolved);
  }

  // ----------------------------------------------------- page fitting ----

  /// Brings a PDF to the requested number of pages: the model is asked for
  /// more material while the file is too short, then the line density is
  /// adjusted a little. Word files get one extension round on an estimate.
  Future<void> _fitPages() async {
    final target = request.pages;
    if (assist != null || target <= 0) return;
    if (blocks.any((b) => b is SlideBlock) ||
        analysis.docType == 'presentation' ||
        analysis.docType == AiPlanner.tableType ||
        analysis.docType == 'invoice' ||
        analysis.docType == 'quotation') {
      return;
    }
    try {
      if (request.format == AiFormat.pdf) {
        _set(AiPhase.finishing, note: 'aiFitting');
        var result = await AiPdf.buildWithPages(blocks, style);
        for (var round = 0; round < 3 && !_cancelled; round++) {
          final missing = target - result.pages;
          if (missing < 1) break;
          final before = blocks.length;
          await _extend(result.pages, missing);
          if (blocks.length == before) break;
          result = await AiPdf.buildWithPages(blocks, style);
        }
        if (_cancelled) return;
        _density = await _bestDensity(result, target);
        pages = (await AiPdf.buildWithPages(
          blocks,
          style,
          density: _density,
        )).pages;
      } else if (request.format == AiFormat.docx) {
        final estimate = estimatePages(blocks, rtl: style.rtl);
        if (estimate < target * 0.8) {
          _set(AiPhase.finishing, note: 'aiFitting');
          await _extend(estimate.floor(), (target - estimate).round());
        }
      }
    } on Object catch (e) {
      // The document exists; failing to extend it must not lose it.
      partialError ??= e;
    }
  }

  /// Rough page count of the blocks (about 1500 characters per A4 page).
  static double estimatePages(List<AiBlock> blocks, {required bool rtl}) {
    final perPage = rtl ? 1500.0 : 1800.0;
    var pagesSoFar = 0.0;
    for (final b in blocks) {
      switch (b) {
        case CoverBlock():
          pagesSoFar = pagesSoFar.ceilToDouble() + 1;
        case PageBreakBlock():
          pagesSoFar = pagesSoFar.ceilToDouble();
        case HeadingBlock():
          pagesSoFar += b.level == 1 ? 0.07 : 0.045;
        case ParagraphBlock():
          pagesSoFar += b.text.length / perPage + 0.012;
        case ListBlock():
          pagesSoFar +=
              b.items.fold<int>(0, (n, i) => n + i.length) / perPage +
              0.012 * b.items.length;
        case TableBlock():
          pagesSoFar += 0.04 * (b.rows.length + 1);
        case BoxBlock():
          pagesSoFar += b.text.length / perPage + 0.06;
        case StatsBlock():
          pagesSoFar += 0.1;
        case ImageBlock():
          pagesSoFar += b.bytes == null ? 0 : 0.3;
        case DiagramBlock():
          pagesSoFar += b.bytes == null ? 0 : 0.38;
        case SourcesBlock():
          pagesSoFar += 0.05 * (b.items.length + 1);
        case MetaBlock() || LogoBlock() || SlideBlock():
          break;
      }
    }
    return pagesSoFar;
  }

  /// Asks the model for [missing] more pages and inserts them before the
  /// conclusion.
  Future<void> _extend(int currentPages, int missing) async {
    note = 'aiFitting';
    final at = _extensionPoint();
    await _consume(
      planner.expand(
        _req,
        analysis,
        List.of(blocks),
        currentPages: currentPages,
        missingPages: missing,
      ),
      insertAt: at,
      extra: true,
    );
    await _finishMedia();
  }

  static final _conclusion = RegExp(
    r'(خاتمة|الخاتمة|خلاصة|الخلاصة|الخلاصه|استنتاج|الاستنتاجات|conclusion|summary|final thoughts)',
    caseSensitive: false,
  );

  /// Where extra material goes: before the conclusion, else before the
  /// sources, else at the end.
  int _extensionPoint() {
    var end = blocks.length;
    final sources = blocks.lastIndexWhere((b) => b is SourcesBlock);
    if (sources >= 0 && blocks.skip(sources).every((b) => b is SourcesBlock)) {
      end = sources;
    }
    final lastH1 = blocks.lastIndexWhere(
      (b) => b is HeadingBlock && b.level == 1,
      end - 1 < 0 ? 0 : end - 1,
    );
    if (lastH1 > 0) {
      final heading = blocks[lastH1] as HeadingBlock;
      if (_conclusion.hasMatch(heading.text)) return lastH1;
    }
    return end;
  }

  /// A line density that makes the PDF's page count equal [target] (or as
  /// near as possible).
  Future<double> _bestDensity(AiPdfResult current, int target) async {
    if (current.pages == target) return 1.0;
    final candidates = current.pages > target
        ? const [0.96, 0.92, 0.88, 0.84]
        : const [1.04, 1.08, 1.12];
    var best = 1.0;
    var bestPages = current.pages;
    for (final density in candidates) {
      if (_cancelled) break;
      final trial = await AiPdf.buildWithPages(blocks, style, density: density);
      if ((trial.pages - target).abs() < (bestPages - target).abs()) {
        best = density;
        bestPages = trial.pages;
      }
      if (trial.pages == target) break;
    }
    return best;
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
      _density = 1.0;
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
    int? insertAt,
    bool extra = false,
  }) async {
    if (!extra) _media.clear();
    var at = insertAt;
    var hasLogo = blocks.any((b) => b is LogoBlock);
    await for (final block in stream) {
      if (_cancelled) return;
      // Extension rounds add body material only.
      if (extra &&
          (block is MetaBlock ||
              block is CoverBlock ||
              block is LogoBlock ||
              block is PageBreakBlock ||
              block is SourcesBlock ||
              block is SlideBlock)) {
        continue;
      }
      if (block is LogoBlock) {
        if (hasLogo) continue;
        hasLogo = true;
        _media.add(_loadLogo(block));
      } else if (block is ImageBlock) {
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
      }
      if (at == null) {
        blocks.add(block);
      } else {
        blocks.insert(at++, block);
      }
      notifyListeners();
    }
  }

  Future<void> _loadLogo(LogoBlock block) async {
    for (final name in block.names) {
      try {
        final bytes = await _web.logo(name);
        if (bytes != null) block.images.add(bytes);
      } on Object {
        // A logo that cannot be found is simply left out.
      }
    }
    notifyListeners();
  }

  Future<void> _loadImage(ImageBlock block) async {
    try {
      block.bytes = await _web.photo(
        url: block.url,
        query: block.query,
        pool: _helperImages,
      );
    } on Object {
      block.bytes = null;
    }
    notifyListeners();
  }

  Future<void> _drawDiagram(DiagramBlock block) async {
    try {
      final s = style;
      block.bytes = await AiDiagram.render(
        block,
        rtl: s.rtl,
        accent: s.accent,
        accent2: s.accent2,
        colors: s.colors,
      );
    } on Object {
      block.bytes = null;
    }
    notifyListeners();
  }

  Future<void> _finishMedia() async {
    await Future.wait(_media);
    _media.clear();
    // A photo that could not be found leaves no hole in the document, and the
    // same picture is never used twice.
    final seen = <String>{};
    blocks.removeWhere((b) {
      if (b is! ImageBlock) return false;
      final bytes = b.bytes;
      if (bytes == null) return true;
      final key =
          '${bytes.length}:${bytes.take(64).fold<int>(0, (h, v) => (h * 31 + v) & 0x7fffffff)}';
      return !seen.add(key);
    });
    blocks.removeWhere((b) => b is DiagramBlock && b.bytes == null);
    blocks.removeWhere((b) => b is LogoBlock && b.images.isEmpty);
    notifyListeners();
  }

  /// The final file bytes for [request.format].
  Future<Uint8List> buildBytes() async {
    switch (request.format) {
      case AiFormat.pdf:
        return AiPdf.build(blocks, style, density: _density);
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
