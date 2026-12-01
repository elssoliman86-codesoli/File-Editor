import 'dart:convert';

import 'ai_attachment.dart';
import 'ai_blocks.dart';
import 'ai_client.dart';
import 'ai_prompts.dart';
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
  });

  final String sourceId;
  final String sourceName;
  final String instruction;
  final String sourceText;
  final bool truncated;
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
  final List<AiAttachment> attachments;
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
class AiAnalysis {
  const AiAnalysis({
    this.docType = 'other',
    this.language = 'ar',
    this.title = '',
    this.questions = const [],
    this.searchQueries = const [],
  });

  final String docType;
  final String language;
  final String title;
  final List<AiQuestion> questions;
  final List<String> searchQueries;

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

  Future<AiAnalysis> analyze(AiRequest request) async {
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
    );
  }

  Stream<AiBlock> generate(
    AiRequest request,
    AiAnalysis analysis,
    Map<String, String> answers, {
    String sources = '',
    String helper = '',
  }) {
    // Question labels are shown to the model next to the answers so it knows
    // what each fact means.
    final labels = {for (final q in analysis.questions) q.id: q.label};
    final facts = {
      for (final e in answers.entries) labels[e.key] ?? e.key: e.value,
    };
    return _blocks([
      const AiMessage('system', AiPrompts.generationSystem),
      AiMessage(
        'user',
        AiPrompts.generationUser(
          prompt: request.prompt,
          docType: analysis.docType,
          language: analysis.language,
          pages: request.pages,
          photos: request.photos,
          links: request.links,
          diagrams: request.diagrams,
          colors: request.colors,
          format: request.format.code,
          facts: facts,
          sources: sources,
          helper: helper,
          attachments: _attachments(request),
        ),
      ),
    ], maxTokens: 12000);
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
      const AiMessage('system', AiPrompts.assistSystem),
      AiMessage(
        'user',
        AiPrompts.assistUser(
          instruction: task.instruction,
          name: task.sourceName,
          source: task.sourceText,
          truncated: task.truncated,
          colors: request.colors,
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

  /// Most extra rounds asked for when the model is cut at its token limit.
  static const maxContinuations = 8;

  /// Streams blocks. A long document does not fit one answer: when the model
  /// is cut off (`finish_reason: length`, or the text stops inside a block) it
  /// is asked to carry on from the last complete block, up to
  /// [maxContinuations] times, and the pieces are joined seamlessly.
  Stream<AiBlock> _blocks(List<AiMessage> messages, {int? maxTokens}) async* {
    var count = 0;
    var written = '';
    var rounds = 0;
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
        for (final block in parser.feed(chunk)) {
          // A model that restarts with a new meta line is ignored.
          if (rounds > 0 && block is MetaBlock) continue;
          count++;
          roundCount++;
          yield block;
        }
      }
      final reason = client.lastFinishReason;
      final cut =
          reason == 'length' || (reason == null && parser.pending);
      if (!cut || roundCount == 0 || rounds >= maxContinuations) break;
      written =
          '$written${raw.toString().substring(0, parser.lastBlockEnd)}\n';
      rounds++;
    }
    if (count == 0) {
      throw const AiException(
        'The model did not answer in the expected format. Try another model.',
      );
    }
  }
}
