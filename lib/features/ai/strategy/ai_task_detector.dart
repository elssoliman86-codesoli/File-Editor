/// What the user wants the assistant to do.
enum AiTask {
  translation,
  problemSolving,
  summarization,
  research,
  rewriting,
  explanation,
  general,
}

/// Whether the answer is a reply to read, or a change to the document.
enum AiIntent { ask, edit }

enum AiLanguage { ar, en }

/// The result of reading one message.
class AiDetection {
  const AiDetection({
    required this.task,
    required this.intent,
    required this.language,
    this.score = 0,
    this.documentRequest = false,
    this.byUser = false,
  });

  final AiTask task;
  final AiIntent intent;
  final AiLanguage language;

  /// How strongly the rules agreed (0 = fell back to general conversation).
  final double score;

  /// The message asks for a whole new file (that is the AI Generator's job).
  final bool documentRequest;

  /// The task was picked by the user, not guessed.
  final bool byUser;
}

/// Lightweight intent rules for Arabic and English. Several signals are
/// scored together (the verb, where it stands in the message, maths, the
/// language named, whether text is selected) instead of one keyword deciding.
class AiTaskDetector {
  const AiTaskDetector();

  /// Minimum score for a task to win over plain conversation.
  static const threshold = 1.5;

  /// Arabic with marks, tatweel and the alef/yeh/heh variants flattened.
  static String normalize(String text) {
    final out = StringBuffer();
    for (final rune in text.toLowerCase().runes) {
      final ch = String.fromCharCode(rune);
      if (RegExp(r'[ً-ٰٟـ]').hasMatch(ch)) continue;
      out.write(switch (ch) {
        'أ' || 'إ' || 'آ' || 'ٱ' => 'ا',
        'ى' => 'ي',
        'ة' => 'ه',
        'ؤ' => 'و',
        'ئ' => 'ي',
        _ => ch,
      });
    }
    return out.toString();
  }

  static AiLanguage languageOf(String text) {
    var arabic = 0;
    var latin = 0;
    for (final rune in text.runes) {
      if ((rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F)) {
        arabic++;
      } else if ((rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A)) {
        latin++;
      }
    }
    return arabic >= latin && arabic > 0 ? AiLanguage.ar : AiLanguage.en;
  }

  // A rule: pattern on normalised text, weight when found anywhere, extra
  // when it opens the message.
  static final _rules = <AiTask, List<(RegExp, double)>>{
    AiTask.translation: [
      (RegExp(r'(^|\s)(ترجم|ترجمه|ترجمي|ترجموا)(\s|$|[،,.:])'), 3),
      (RegExp(r'translat'), 3),
      (
        RegExp(
          r'(الي|الى|ل|ب|الي ال)(ال)?(انجليز|عربي|عربيه|فرنس|المان|اسبان|تركي|ايطال)',
        ),
        1.5,
      ),
      (
        RegExp(
          r'\b(to|into|in)\s+(english|arabic|french|german|spanish|turkish|italian)\b',
        ),
        1.5,
      ),
    ],
    AiTask.problemSolving: [
      (RegExp(r'(^|\s)(حل|احسب|اوجد|جد|استنتج)(\s|$)'), 2.5),
      (RegExp(r'(مساله|مسائل|معادله|معادلات|تمرين|سؤال رياضي)'), 1.5),
      (RegExp(r'\b(solve|calculate|compute|evaluate|simplify|derive)\b'), 2.5),
      (RegExp(r'\b(equation|problem|exercise|integral|derivative)\b'), 1.5),
    ],
    AiTask.summarization: [
      (RegExp(r'(لخص|تلخيص|ملخص|لخصي|اختصر|اختصار)'), 3),
      (RegExp(r'summar|\btl;?dr\b|\bin short\b|\bbrief overview\b'), 3),
      (RegExp(r'(اهم النقاط|النقاط الرئيسيه|key points|main points)'), 2),
    ],
    AiTask.research: [
      (RegExp(r'(^|\s)(ابحث|ابحثي|بحث عن|اعمل بحث|دور علي|دورلي)'), 3),
      (
        RegExp(r'\b(research|search for|look up|find sources|investigate)\b'),
        3,
      ),
      (RegExp(r'(مصادر|مراجع|\bsources\b|\breferences\b)'), 1.2),
      (RegExp(r'(قارن|مقارنه|\bcompare\b|\bcomparison\b)'), 1.2),
    ],
    AiTask.rewriting: [
      (RegExp(r'(اعد صياغ|اعاده صياغ|حسن صياغ|اعد كتابه|اعاده كتابه)'), 3.5),
      (RegExp(r'(حسن|حسني)\s+(ال)?(كلام|نص|اسلوب|صياغ|عبار|جمل|فقر)'), 3),
      (RegExp(r'(صحح|تصحيح|دقق|تدقيق|راجع لغو|صحح الاملاء|اخطاء)'), 2.5),
      (RegExp(r'(بسط|بسّط|رسمي|اكثر احترافيه|اسلوب ودي|اسلوب رسمي)'), 1.5),
      (
        RegExp(
          r'\b(rewrite|rephrase|paraphrase|proofread|polish|reword|improve (the )?(wording|writing|text))\b',
        ),
        3.5,
      ),
      (RegExp(r'\bfix (the )?(grammar|spelling|typos)\b'), 3),
      (
        RegExp(
          r'\bmake (it|this|the text) (more )?(formal|professional|friendly|clear|concise)\b',
        ),
        2.5,
      ),
    ],
    AiTask.explanation: [
      (RegExp(r'(^|\s)(اشرح|اشرحي|شرح|وضح|وضحي|فسر|فسري|علمني|فهمني)'), 3),
      (
        RegExp(
          r'\b(explain|clarify|teach me|walk me through|help me understand)\b',
        ),
        3,
      ),
      (RegExp(r'(ما معني|ماذا يعني|يعني ايه|ما هو|ما هي|ما المقصود)'), 0.9),
      (
        RegExp(r'\b(what is|what are|what does|how does|why does|why is)\b'),
        0.8,
      ),
    ],
  };

  static final _math = RegExp(r'\d\s*[+\-*/×÷^=]\s*[\d(]');

  static final _editVerb = RegExp(
    r'(^|\s)(اضف|ضيف|اضيف|اكتب|ادرج|اكمل|كمل|احذف|امسح|شيل|عدل|غير|بدل|استبدل|رتب|املا|املي|ضع|حط|'
    r'add|insert|append|write|continue|delete|remove|replace|change|edit|update|sort|fill|put|make|turn)(\s|$)',
  );

  static final _document = RegExp(
    r'(اعمل|انشئ|ولد|صمم|جهز)\s+(لي\s+)?(ملف|مستند|تقرير|بحث|عرض|فاتوره|سيره)|'
    r'\b(create|generate|make|build)\s+(me\s+)?(a\s+)?(new\s+)?(pdf|document|report|presentation|invoice|resume|cv)\b',
  );

  static final _inPlace = RegExp(
    r'(استبدل|في الملف|فالملف|في المستند|مكانه|مكانها|replace|in place|in the (file|document))',
  );

  AiDetection detect(
    String message, {
    bool hasSelection = false,
    AiTask? forcedTask,
    AiIntent? forcedIntent,
  }) {
    final language = languageOf(message);
    final text = normalize(message).trim();
    final head = text.length > 240 ? text.substring(0, 240) : text;
    final documentRequest = _document.hasMatch(head);

    var task = AiTask.general;
    var best = 0.0;
    if (forcedTask != null) {
      task = forcedTask;
    } else {
      final scores = <AiTask, double>{};
      _rules.forEach((candidate, rules) {
        var score = 0.0;
        for (final (pattern, weight) in rules) {
          final match = pattern.firstMatch(head);
          if (match == null) continue;
          // A verb that opens the message is the request itself.
          score += match.start <= 3 ? weight * 1.5 : weight;
        }
        scores[candidate] = score;
      });
      if (_math.hasMatch(head)) {
        scores[AiTask.problemSolving] =
            (scores[AiTask.problemSolving] ?? 0) + 2;
      }
      // Priority when two tasks tie: the more specific one first.
      const order = [
        AiTask.translation,
        AiTask.rewriting,
        AiTask.summarization,
        AiTask.problemSolving,
        AiTask.research,
        AiTask.explanation,
      ];
      for (final candidate in order) {
        final score = scores[candidate] ?? 0;
        if (score > best + 0.001) {
          best = score;
          task = candidate;
        }
      }
      if (best < threshold) {
        task = AiTask.general;
        best = 0;
      }
    }

    final AiIntent intent;
    if (forcedIntent != null) {
      intent = forcedIntent;
    } else if (documentRequest) {
      intent = AiIntent.ask; // the panel points to the AI Generator
    } else if (task == AiTask.rewriting) {
      intent = AiIntent.edit;
    } else if (task == AiTask.translation) {
      intent = hasSelection || _inPlace.hasMatch(head)
          ? AiIntent.edit
          : AiIntent.ask;
    } else if (task == AiTask.general && _editVerb.hasMatch(head)) {
      intent = AiIntent.edit;
    } else {
      intent = AiIntent.ask;
    }

    return AiDetection(
      task: task,
      intent: intent,
      language: language,
      score: best,
      documentRequest: documentRequest,
      byUser: forcedTask != null,
    );
  }
}
