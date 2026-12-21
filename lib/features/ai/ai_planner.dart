import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'ai_attachment.dart';
import 'ai_blocks.dart';
import 'ai_client.dart';
import 'ai_prompts.dart';
import 'ai_source_text.dart';
import 'ai_web.dart';

enum AiFormat {
  pdf('pdf'),
  docx('docx'),
  sheet('sheet'),
  markdown('md'),
  txt('txt');

  const AiFormat(this.code);
  final String code;

  String get extension => switch (this) {
    AiFormat.pdf => 'pdf',
    AiFormat.docx || AiFormat.sheet => 'docx',
    AiFormat.markdown => 'md',
    AiFormat.txt => 'txt',
  };
}

/// "AI assistant" on an existing file: what to do and the file's text.
class AiAssistTask {
  const AiAssistTask({
    required this.sourceId,
    required this.sourceName,
    required this.instruction,
    required this.sourceText,
    this.truncated = false,
    this.scans = const [],
  });

  final String sourceId;
  final String sourceName;
  final String instruction;
  final String sourceText;
  final bool truncated;

  /// Page pictures of a scanned source: read by the vision model before the
  /// assistant starts ([sourceText] is empty until then).
  final List<Uint8List> scans;

  bool get needsOcr => sourceText.isEmpty && scans.isNotEmpty;

  AiAssistTask withText(String text) {
    final (clipped, cut) = clipSource(text);
    return AiAssistTask(
      sourceId: sourceId,
      sourceName: sourceName,
      instruction: instruction,
      sourceText: clipped,
      truncated: cut,
    );
  }
}

/// What the user typed in the "AI Generator" dialog.
class AiRequest {
  const AiRequest({
    required this.name,
    required this.format,
    required this.pages,
    required this.prompt,
    this.photos = false,
    this.links = false,
    this.diagrams = false,
    this.colors = false,
    this.themeId,
    this.attachments = const [],
  });

  final String name;
  final AiFormat format;
  final int pages;
  final String prompt;
  final bool photos;
  final bool links;
  final bool diagrams;
  final bool colors;

  /// A design chosen by the user (see `AiTheme.presets`); null lets the model
  /// pick one that suits the subject.
  final String? themeId;
  final List<AiAttachment> attachments;

  AiRequest copyWith({List<AiAttachment>? attachments}) => AiRequest(
    name: name,
    format: format,
    pages: pages,
    prompt: prompt,
    photos: photos,
    links: links,
    diagrams: diagrams,
    colors: colors,
    themeId: themeId,
    attachments: attachments ?? this.attachments,
  );
}

/// One planned section of a large document.
class AiSection {
  const AiSection(this.title, this.pages, this.points);
  final String title;
  final int pages;
  final List<String> points;

  /// Reads the outline answer; empty when it is unusable. The page counts are
  /// scaled so that they add up to [bodyPages].
  static List<AiSection> parse(String text, int bodyPages) {
    final source = extractJsonObject(text);
    if (source == null) return const [];
    try {
      final json = jsonDecode(source);
      final raw = json is Map ? json['sections'] : null;
      if (raw is! List) return const [];
      final out = <AiSection>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final title = '${item['title'] ?? ''}'.trim();
        if (title.isEmpty) continue;
        final pages = (num.tryParse('${item['pages']}') ?? 1).round().clamp(
          1,
          6,
        );
        final points = item['points'];
        out.add(
          AiSection(title, pages, [
            if (points is List)
              for (final p in points)
                if ('$p'.trim().isNotEmpty) '$p'.trim(),
          ]),
        );
        if (out.length == 60) break;
      }
      if (out.isEmpty) return const [];
      return _fit(out, bodyPages);
    } on FormatException {
      return const [];
    }
  }

  /// Adjusts page counts one page at a time until they sum to [total].
  static List<AiSection> _fit(List<AiSection> sections, int total) {
    final pages = [for (final s in sections) s.pages];
    var sum = pages.fold<int>(0, (a, b) => a + b);
    var guard = 0;
    while (sum != total && guard++ < 500) {
      for (var i = 0; i < pages.length && sum != total; i++) {
        if (sum < total && pages[i] < 6) {
          pages[i]++;
          sum++;
        } else if (sum > total && pages[i] > 1) {
          pages[i]--;
          sum--;
        }
      }
      if (sum > total && pages.every((p) => p == 1)) break;
    }
    return [
      for (var i = 0; i < sections.length; i++)
        AiSection(sections[i].title, pages[i], sections[i].points),
    ];
  }
}

class AiQuestion {
  const AiQuestion({
    required this.id,
    required this.label,
    this.hint = '',
    this.multiline = false,
  });
  final String id;
  final String label;
  final String hint;
  final bool multiline;
}

/// The planning step's answer: what kind of document, and what is missing.
List<String> _stringList(Object? raw, int max) => raw is List
    ? [
        for (final item in raw)
          if ('$item'.trim().isNotEmpty) '$item'.trim(),
      ].take(max).toList()
    : const [];

class AiAnalysis {
  const AiAnalysis({
    this.docType = 'other',
    this.language = 'ar',
    this.title = '',
    this.questions = const [],
    this.searchQueries = const [],
    this.requirements = const [],
    this.cover = true,
  });

  final String docType;
  final String language;
  final String title;
  final List<AiQuestion> questions;
  final List<String> searchQueries;

  /// The user's own conditions for the document, in their words.
  final List<String> requirements;

  /// False when the user asked for no cover page.
  final bool cover;

  bool get arabic => language != 'en';

  /// Never throws: an unreadable answer simply means "no questions".
  factory AiAnalysis.parse(String text) {
    final source = extractJsonObject(text);
    if (source == null) return const AiAnalysis();
    try {
      final json = jsonDecode(source);
      if (json is! Map) return const AiAnalysis();
      final questions = <AiQuestion>[];
      final ids = <String>{};
      final raw = json['missing'];
      if (raw is List) {
        for (final item in raw) {
          if (item is! Map) continue;
          final label = '${item['label'] ?? ''}'.trim();
          var id = '${item['id'] ?? ''}'.trim();
          if (label.isEmpty) continue;
          if (id.isEmpty) id = 'q${questions.length + 1}';
          if (!ids.add(id)) continue;
          questions.add(
            AiQuestion(
              id: id,
              label: label,
              hint: '${item['hint'] ?? ''}'.trim(),
              multiline: item['multiline'] == true,
            ),
          );
          if (questions.length == 8) break;
        }
      }
      final queries = json['search_queries'];
      return AiAnalysis(
        docType: '${json['doc_type'] ?? 'other'}'.trim().toLowerCase(),
        language: '${json['language'] ?? 'ar'}'.trim().toLowerCase(),
        title: '${json['title'] ?? ''}'.trim(),
        questions: questions,
        searchQueries: queries is List
            ? [
                for (final q in queries)
                  if ('$q'.trim().isNotEmpty) '$q'.trim(),
              ].take(3).toList()
            : const [],
        requirements: _stringList(json['requirements'], 20),
        cover: json['cover'] != false,
      );
    } on FormatException {
      return const AiAnalysis();
    }
  }
}

/// First balanced `{...}` object in [text] (models sometimes wrap JSON in
/// prose or code fences), or null.
String? extractJsonObject(String text) {
  final start = text.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var inString = false;
  var escape = false;
  for (var i = start; i < text.length; i++) {
    final c = text[i];
    if (inString) {
      if (escape) {
        escape = false;
      } else if (c == r'\') {
        escape = true;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (c == '"') {
      inString = true;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) return text.substring(start, i + 1);
    }
  }
  return null;
}

/// Runs the background model: plan → (questions) → research → streamed
/// writing → revision. There is no chat: every call has a strict system prompt
/// and a machine-readable answer.
class AiPlanner {
  AiPlanner(this.client, {AiWeb? web}) : web = web ?? AiWeb();

  final AiClient client;
  final AiWeb web;

  /// Document types that are tables, not prose: schedules, attendance and
  /// grade sheets, price lists, registers. They are never researched.
  static const tableType = 'table';

  /// Types that need no research and no chat helper.
  static const _noResearch = {'table', 'invoice', 'quotation', 'letter', 'cv'};

  static bool needsResearch(AiAnalysis analysis, AiRequest request) =>
      request.format != AiFormat.sheet &&
      !_noResearch.contains(analysis.docType);

  /// The "Sheet" format is a table document whatever the planner guessed
  /// (an invoice stays an invoice).
  static AiAnalysis applyFormat(AiAnalysis analysis, AiRequest request) {
    if (request.format != AiFormat.sheet ||
        analysis.docType == tableType ||
        analysis.docType == 'invoice' ||
        analysis.docType == 'quotation') {
      return analysis;
    }
    return AiAnalysis(
      docType: tableType,
      language: analysis.language,
      title: analysis.title,
      questions: analysis.questions,
      searchQueries: const [],
    );
  }

  Future<AiAnalysis> analyze(AiRequest request) async {
    try {
      return applyFormat(await _analyze(request), request);
    } on AiException catch (e) {
      // Planning is a nicety: when it fails for a passing reason the document
      // is still written, without questions. A wrong key or address would
      // fail the writing too, so those are reported now.
      if (e.status == 401 || e.status == 403 || e.status == 404) rethrow;
      return applyFormat(const AiAnalysis(), request);
    }
  }

  Future<AiAnalysis> _analyze(AiRequest request) async {
    final text = await client.chat(
      [
        const AiMessage('system', AiPrompts.analysisSystem),
        AiMessage(
          'user',
          AiPrompts.analysisUser(
            prompt: request.prompt,
            format: request.format.code,
            pages: request.pages,
            photos: request.photos,
            links: request.links,
            diagrams: request.diagrams,
            colors: request.colors,
            attachments: AiPrompts.attachmentsSection([
              for (final f in request.attachments)
                AiAttachment(
                  name: f.name,
                  text: f.text.length > AiAttachment.previewChars
                      ? f.text.substring(0, AiAttachment.previewChars)
                      : f.text,
                ),
            ], cut: false),
          ),
        ),
      ],
      temperature: 0.1,
      maxTokens: 1200,
    );
    return AiAnalysis.parse(text);
  }

  Future<String> research(AiAnalysis analysis) => analysis.searchQueries.isEmpty
      ? Future.value('')
      : web.research(analysis.searchQueries, arabic: analysis.arabic);

  /// The question put to the web chat helper for a new document.
  String helperQuestion(
    AiRequest request,
    AiAnalysis analysis,
    Map<String, String> answers,
  ) {
    final labels = {for (final q in analysis.questions) q.id: q.label};
    return AiPrompts.helperForDocument(
      prompt: request.prompt,
      docType: analysis.docType,
      language: analysis.language,
      pages: request.pages,
      facts: {for (final e in answers.entries) labels[e.key] ?? e.key: e.value},
      photos: request.photos,
      material: [
        for (final f in request.attachments)
          '【${f.name}】\n${f.text.length > 3000 ? f.text.substring(0, 3000) : f.text}',
      ].join('\n\n'),
    );
  }

  /// Pages from which a document is planned and written section by section.
  static const bigDocumentPages = 12;

  static const _bigTypes = {
    'assignment',
    'research',
    'report',
    'notes',
    'other',
  };

  /// Document types that start with a cover page (it counts as page 1).
  static bool hasCover(String docType) =>
      docType == 'assignment' || docType == 'research';

  @visibleForTesting
  String baseUser(
    AiRequest request,
    AiAnalysis analysis,
    Map<String, String> answers,
    String sources,
    String helper,
  ) {
    // Question labels are shown to the model next to the answers so it knows
    // what each fact means.
    final labels = {for (final q in analysis.questions) q.id: q.label};
    final facts = {
      for (final e in answers.entries) labels[e.key] ?? e.key: e.value,
    };
    return AiPrompts.generationUser(
      prompt: request.prompt,
      docType: analysis.docType,
      language: analysis.language,
      pages: request.pages,
      photos: request.photos,
      links: request.links,
      diagrams: request.diagrams,
      colors: request.colors,
      format: request.format.code,
      themeId: request.themeId,
      facts: facts,
      sources: sources,
      helper: helper,
      attachments: _attachments(request),
      requirements: [
        ...analysis.requirements,
        if (!analysis.cover) 'No cover page',
      ],
    );
  }

  Stream<AiBlock> generate(
    AiRequest request,
    AiAnalysis analysis,
    Map<String, String> answers, {
    String sources = '',
    String helper = '',
    String note = '',
  }) {
    final base =
        baseUser(request, analysis, answers, sources, helper) +
        (note.isEmpty ? '' : '\n\nNOTE: $note');
    if (request.pages >= bigDocumentPages &&
        _bigTypes.contains(analysis.docType) &&
        request.format != AiFormat.sheet) {
      return _bigDocument(request, analysis, base);
    }
    return _blocks([
      AiMessage('system', AiPrompts.generationSystem),
      AiMessage('user', base),
    ], maxTokens: 12000);
  }

  /// Plans an outline, then writes it section by section so a long document
  /// keeps its length, its structure and its quality.
  Stream<AiBlock> _bigDocument(
    AiRequest request,
    AiAnalysis analysis,
    String base,
  ) async* {
    final bodyPages =
        request.pages - (hasCover(analysis.docType) && analysis.cover ? 1 : 0);
    List<AiSection> sections;
    try {
      final text = await client.chat(
        [
          const AiMessage('system', AiPrompts.outlineSystem),
          AiMessage(
            'user',
            AiPrompts.outlineUser(baseUser: base, bodyPages: bodyPages),
          ),
        ],
        temperature: 0.3,
        maxTokens: 4000,
      );
      sections = AiSection.parse(text, bodyPages);
    } on AiException {
      sections = const [];
    }
    if (sections.isEmpty) {
      yield* _blocks([
        AiMessage('system', AiPrompts.generationSystem),
        AiMessage('user', base),
      ], maxTokens: 12000);
      return;
    }
    final titles = [for (final s in sections) '${s.title} (${s.pages})'];
    final written = <String>[];
    var lastParagraph = '';
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
      final messages = [
        AiMessage('system', AiPrompts.generationSystem),
        AiMessage(
          'user',
          AiPrompts.sectionUser(
            baseUser: base,
            outline: titles,
            index: i,
            title: section.title,
            pages: section.pages,
            points: section.points,
            written: List.of(written),
            lastParagraph: lastParagraph,
            first: i == 0,
            last: i == sections.length - 1,
            links: request.links,
          ),
        ),
      ];
      var produced = 0;
      try {
        await for (final block in _blocks(messages, maxTokens: 9000)) {
          if (i > 0 &&
              (block is MetaBlock ||
                  block is CoverBlock ||
                  block is LogoBlock)) {
            continue;
          }
          if (block is ParagraphBlock) {
            lastParagraph = block.text.length > 220
                ? block.text.substring(block.text.length - 220)
                : block.text;
          }
          produced++;
          yield block;
        }
      } on AiException {
        // One section that fails must not lose the ones already written.
        if (produced == 0 && i == 0) rethrow;
        if (produced == 0) continue;
        rethrow;
      }
      written.add(section.title);
    }
  }

  /// Streams extra blocks that deepen a finished document so it reaches the
  /// requested number of pages.
  Stream<AiBlock> expand(
    AiRequest request,
    AiAnalysis analysis,
    List<AiBlock> current, {
    required int currentPages,
    required int missingPages,
  }) {
    final headings = [
      for (final b in current)
        if (b is HeadingBlock) '${'  ' * (b.level - 1)}${b.text}',
    ].join('\n');
    final base = baseUser(request, analysis, const {}, '', '');
    return _blocks([
      AiMessage('system', AiPrompts.generationSystem),
      AiMessage(
        'user',
        AiPrompts.expandUser(
          baseUser: base,
          outline: headings,
          currentPages: currentPages,
          targetPages: request.pages,
          missingPages: missingPages,
        ),
      ),
    ], maxTokens: 9000);
  }

  static String _attachments(AiRequest request) {
    final (files, cut) = AiAttachment.fit(request.attachments);
    return AiPrompts.attachmentsSection(files, cut: cut);
  }

  Stream<AiBlock> assist(
    AiRequest request,
    AiAssistTask task, {
    String helper = '',
  }) {
    return _blocks([
      AiMessage('system', AiPrompts.assistSystem),
      AiMessage(
        'user',
        AiPrompts.assistUser(
          instruction: task.instruction,
          name: task.sourceName,
          source: task.sourceText,
          truncated: task.truncated,
          colors: request.colors,
          themeId: request.themeId,
          helper: helper,
        ),
      ),
    ], maxTokens: 12000);
  }

  Stream<AiBlock> revise(
    AiRequest request,
    List<AiBlock> current,
    String instruction,
  ) {
    return _blocks([
      const AiMessage('system', AiPrompts.reviseSystem),
      AiMessage(
        'user',
        AiPrompts.reviseUser(
          instruction: instruction,
          documentLines: current.map((b) => jsonEncode(b.toJson())).join('\n'),
          photos: request.photos,
          links: request.links,
          diagrams: request.diagrams,
          colors: request.colors,
        ),
      ),
    ], maxTokens: 12000);
  }

  /// Most broken blocks asked for again in one document.
  static const maxResends = 6;

  /// Asks the model to rewrite one unreadable block as valid JSON.
  Future<List<AiBlock>> _resend(String raw) async {
    final reason = client.lastFinishReason;
    try {
      final clipped = raw.length > 30000 ? raw.substring(0, 30000) : raw;
      final answer = await client.chat([
        const AiMessage(
          'system',
          'You repair JSON. Reply with the repaired JSON object only, on one '
              'line, no fences and no commentary. Keep every value exactly; '
              'escape quotes inside strings; no trailing commas.',
        ),
        AiMessage('user', 'Repair this invalid JSON object:\n$clipped'),
      ], temperature: 0);
      return AiBlockParser.parseAll(answer);
    } on Object {
      return <AiBlock>[];
    } finally {
      client.lastFinishReason = reason;
    }
  }

  /// Most extra rounds asked for when the model is cut at its token limit.
  static const maxContinuations = 12;

  /// Streams blocks. A long document does not fit one answer: when the model
  /// is cut off (`finish_reason: length`, or the text stops inside a block) it
  /// is asked to carry on from the last complete block, up to
  /// [maxContinuations] times, and the pieces are joined seamlessly.
  Stream<AiBlock> _blocks(List<AiMessage> messages, {int? maxTokens}) async* {
    var count = 0;
    var written = '';
    var rounds = 0;
    var resends = 0;
    while (true) {
      final parser = AiBlockParser();
      final raw = StringBuffer();
      var roundCount = 0;
      await for (final chunk in client.streamChat(
        rounds == 0
            ? messages
            : [
                ...messages,
                AiMessage('assistant', written),
                const AiMessage('user', AiPrompts.continueUser),
              ],
        temperature: 0.4,
        maxTokens: maxTokens,
      )) {
        raw.write(chunk);
        for (final item in parser.feedAll(chunk)) {
          // A line the app could not read: ask for just that block again,
          // so it lands in its place instead of silently vanishing.
          final blocks = item is String
              ? (resends++ < maxResends ? await _resend(item) : <AiBlock>[])
              : [item as AiBlock];
          for (final block in blocks) {
            // A model that restarts with a new meta line is ignored.
            if (rounds > 0 && block is MetaBlock) continue;
            count++;
            roundCount++;
            yield block;
          }
        }
      }
      final reason = client.lastFinishReason;
      final cut = reason == 'length' || (reason == null && parser.pending);
      if (!cut || roundCount == 0 || rounds >= maxContinuations) break;
      written = '$written${raw.toString().substring(0, parser.lastBlockEnd)}\n';
      rounds++;
    }
    if (count == 0) {
      throw const AiException(
        'The model did not answer in the expected format. Try another model.',
      );
    }
  }
}
