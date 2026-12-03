import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_blocks.dart';
import 'package:midad/features/ai/ai_diagram.dart';
import 'package:midad/features/ai/ai_planner.dart';
import 'package:midad/features/ai/ai_prompts.dart';
import 'package:midad/features/ai/ai_render_pdf.dart';
import 'package:midad/features/ai/ai_session.dart';
import 'package:midad/features/ai/ai_theme.dart';
import 'package:midad/features/ai/ai_web.dart';

List<AiBlock> longDocument(int sections) {
  final lines = StringBuffer(
    '{"t":"meta","title":"بحث","lang":"ar","dir":"rtl","theme":"modern"}\n'
    '{"t":"cover","lines":[{"text":"جامعة عين شمس","size":22,"bold":true}]}\n'
    '{"t":"logo","names":["Ain Shams University"]}\n'
    '{"t":"pagebreak"}\n',
  );
  for (var i = 1; i <= sections; i++) {
    lines.writeln('{"t":"h","level":1,"text":"الفصل $i"}');
    lines.writeln('{"t":"stats","items":[{"value":"85%","label":"نسبة"}]}');
    lines.writeln(
      '{"t":"box","kind":"tip","title":"نصيحة","text":"${'كلمة ' * 30}"}',
    );
    lines.writeln('{"t":"p","text":"${'نص تجريبي طويل ' * 120}"}');
    lines.writeln('{"t":"pagebreak"}');
  }
  return AiBlockParser.parseAll(lines.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('themes', () {
    test('a named theme wins, otherwise the seed picks one', () {
      expect(AiTheme.resolve('forest', 'x').id, 'forest');
      final seeds = ['تقرير', 'research', 'invoice', 'بحث الجامعة', 'plan'];
      final ids = {for (final s in seeds) AiTheme.resolve(null, s).id};
      expect(ids.length, greaterThan(1));
      expect(AiTheme.resolve(null, 'same').id, AiTheme.resolve('?', 'same').id);
    });

    test('presets differ in look and in colour', () {
      expect(AiTheme.presets.map((t) => t.id).toSet().length, 9);
      expect(AiTheme.presets.map((t) => t.accent).toSet().length, 9);
      expect(
        AiTheme.presets.map((t) => t.heading).toSet().length,
        greaterThan(3),
      );
      expect(AiTheme.catalogue, contains('modern'));
    });

    test('colour helpers', () {
      expect(AiColors.tint('#000000', 1), '#FFFFFF');
      expect(AiColors.shade('#FFFFFF', 1), '#000000');
      expect(AiColors.onColor('#FFFFFF'), '#111827');
      expect(AiColors.onColor('#1E3A8A'), '#FFFFFF');
      expect(AiColors.distance('#000000', '#000000'), 0);
      final plain = AiColors.tone(
        'tip',
        colors: false,
        accent: '#111111',
        accent2: '#222222',
      );
      expect(plain.main, AiColors.greyMain);
      final tip = AiColors.tone(
        'tip',
        colors: true,
        accent: '#111111',
        accent2: '#222222',
      );
      final warn = AiColors.tone(
        'warn',
        colors: true,
        accent: '#111111',
        accent2: '#222222',
      );
      expect(tip.main, isNot(warn.main));
    });
  });

  group('blocks', () {
    test('stats, logo, box kinds and theme are parsed', () {
      final blocks = longDocument(1);
      expect(blocks.whereType<StatsBlock>().single.items.single.value, '85%');
      expect(blocks.whereType<LogoBlock>().single.names, [
        'Ain Shams University',
      ]);
      expect(blocks.whereType<BoxBlock>().single.kind, 'tip');
      final info = AiDocumentInfo.of(blocks, fallback: const AiStyle());
      expect(info.themeId, 'modern');
    });

    test('a roster table gets its numbered empty rows from the app', () {
      final table = AiBlockParser.parseAll(
        '{"t":"table","header":["الرقم","الاسم","الدرجة"],"rows":[],'
        '"blank_rows":599,"numbered":true}',
      ).whereType<TableBlock>().single;
      expect(table.rows.length, 599);
      expect(table.rows.first, ['1', '', '']);
      expect(table.rows.last, ['599', '', '']);
      final capped = AiBlockParser.parseAll(
        '{"t":"table","header":["أ"],"rows":[],"blank_rows":99999}',
      ).whereType<TableBlock>().single;
      expect(capped.rows.length, AiBlockParser.maxBlankRows);
    });

    test('page estimate grows with content', () {
      final small = AiSession.estimatePages(longDocument(1), rtl: true);
      final big = AiSession.estimatePages(longDocument(6), rtl: true);
      expect(big, greaterThan(small));
    });
  });

  group('tables and chosen designs', () {
    const sheet = AiRequest(
      name: 'x',
      format: AiFormat.sheet,
      pages: 2,
      prompt: 'جدول محاضرات لكلية الهندسة',
    );
    const pdf = AiRequest(
      name: 'x',
      format: AiFormat.pdf,
      pages: 2,
      prompt: 'بحث',
    );

    test('the sheet format is a table, an invoice stays an invoice', () {
      final guessed = AiPlanner.applyFormat(
        const AiAnalysis(docType: 'research', searchQueries: ['q']),
        sheet,
      );
      expect(guessed.docType, AiPlanner.tableType);
      expect(guessed.searchQueries, isEmpty);
      expect(
        AiPlanner.applyFormat(
          const AiAnalysis(docType: 'invoice'),
          sheet,
        ).docType,
        'invoice',
      );
      expect(
        AiPlanner.applyFormat(
          const AiAnalysis(docType: 'research'),
          pdf,
        ).docType,
        'research',
      );
    });

    test('tables, invoices and letters are never researched', () {
      bool research(String type, AiRequest r) =>
          AiPlanner.needsResearch(AiAnalysis(docType: type), r);
      expect(research('table', pdf), isFalse);
      expect(research('invoice', pdf), isFalse);
      expect(research('letter', pdf), isFalse);
      expect(research('research', pdf), isTrue);
      expect(research('research', sheet), isFalse);
    });

    test('the analysis accepts the table type', () {
      final a = AiAnalysis.parse('{"doc_type":"table","language":"ar"}');
      expect(a.docType, 'table');
      expect(AiPrompts.analysisSystem, contains('table'));
    });

    String user({String? themeId, bool colors = true}) =>
        AiPrompts.generationUser(
          prompt: 'ملزمة',
          docType: 'notes',
          language: 'ar',
          pages: 4,
          photos: false,
          links: false,
          diagrams: false,
          colors: colors,
          format: 'pdf',
          themeId: themeId,
          facts: const {},
          sources: '',
        );

    test('a design chosen by the user is passed to the model', () {
      expect(user(themeId: 'study'), contains('THEME: study'));
      expect(user(), isNot(contains('THEME:')));
      expect(user(themeId: 'study', colors: false), isNot(contains('THEME:')));
    });

    test('the writing rules describe tables', () {
      expect(AiPrompts.generationSystem, contains('table (timetables'));
    });
  });

  group('outline', () {
    test('sections are read and scaled to the body pages', () {
      final sections = AiSection.parse(
        jsonEncode({
          'sections': [
            {
              'title': 'أ',
              'pages': 2,
              'points': ['x', 'y'],
            },
            {'title': 'ب', 'pages': 2, 'points': <String>[]},
            {'title': 'ج', 'pages': 2},
          ],
        }),
        12,
      );
      expect(sections.length, 3);
      expect(sections.fold<int>(0, (n, s) => n + s.pages), 12);
      expect(AiSection.parse('garbage', 5), isEmpty);
    });
  });

  group('web helpers', () {
    test('picture links are found once, in order', () {
      const text = '''
1. https://upload.wikimedia.org/a/b/Campus.jpg  حرم الجامعة
2. (https://example.com/x.PNG?w=800) صورة
3. https://upload.wikimedia.org/a/b/Campus.jpg
4. https://example.com/page.html
''';
      expect(AiWeb.imageLinks(text), [
        'https://upload.wikimedia.org/a/b/Campus.jpg',
        'https://example.com/x.PNG?w=800',
      ]);
    });

    test('links that mention the query come first', () {
      final ranked = AiWeb.rankLinks([
        'https://a.com/random.jpg',
        'https://a.com/solar-panel.jpg',
      ], 'solar panel');
      expect(ranked.first, contains('solar'));
    });

    test('the logo file name comes from Wikidata claims', () {
      final name = AiWeb.logoFileName({
        'claims': {
          'P154': [
            {
              'mainsnak': {
                'datavalue': {'value': 'Ain Shams University logo.png'},
              },
            },
          ],
        },
      });
      expect(name, 'Ain_Shams_University_logo.png');
      expect(AiWeb.logoFileName({'claims': <String, dynamic>{}}), isNull);
    });
  });

  group('pdf', () {
    testWidgets('page count follows the content and density', (tester) async {
      final result = (await tester.runAsync(
        () => AiPdf.buildWithPages(
          longDocument(5),
          const AiStyle(colors: true, themeId: 'modern'),
        ),
      ))!;
      expect(result.pages, greaterThanOrEqualTo(6));
      final tight = (await tester.runAsync(
        () => AiPdf.buildWithPages(
          longDocument(5),
          const AiStyle(colors: true, themeId: 'modern'),
          density: 0.84,
        ),
      ))!;
      expect(tight.pages, lessThanOrEqualTo(result.pages));
    });

    testWidgets('long documents are not cut at twenty pages', (tester) async {
      final result = (await tester.runAsync(
        () => AiPdf.buildWithPages(longDocument(30), const AiStyle()),
      ))!;
      expect(result.pages, greaterThan(30));
    });

    testWidgets('every theme builds', (tester) async {
      for (final theme in AiTheme.presets) {
        final bytes = (await tester.runAsync(
          () => AiPdf.build(
            longDocument(2),
            AiStyle(
              colors: true,
              accent: theme.accent,
              accent2: theme.accent2,
              themeId: theme.id,
            ),
          ),
        ))!;
        expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-', reason: theme.id);
        expect(AiPdf.lastError, isNull, reason: theme.id);
      }
    });
  });

  group('study sheet and black and white', () {
    List<AiBlock> studySheet() => AiBlockParser.parseAll('''
{"t":"meta","title":"ملزمة المنطق","lang":"ar","dir":"rtl","theme":"study"}
{"t":"cover","lines":[{"text":"ملزمة المنطق","size":26,"bold":true},{"text":"جامعة عين شمس","size":16}]}
{"t":"h","level":1,"text":"الفصل الأول: مفاهيم أساسية"}
{"t":"box","kind":"info","title":"الفصل الأول","text":"يتناول هذا الفصل **المنطق** وأقسامه."}
{"t":"h","level":2,"text":"ما هو المنطق؟"}
{"t":"p","text":"المنطق: علم يعصم الذهن من الخطأ في التفكير."}
{"t":"list","items":["التصور: إدراك المفرد","التصديق: إدراك النسبة"]}
{"t":"h","level":3,"text":"أمثلة"}
{"t":"table","header":["المفهوم","المعنى"],"rows":[["التصور","إدراك المفرد"],["التصديق","إدراك النسبة"]]}
{"t":"box","kind":"warn","title":"تنبيه","text":"لا تخلط بين التصور والتصديق."}
{"t":"stats","items":[{"value":"85%","label":"نسبة"}]}
''');

    Future<void> save(String name, List<int> bytes) async {
      final dir = Platform.environment['MIDAD_SAMPLES'];
      if (dir == null) return;
      Directory(dir).createSync(recursive: true);
      File('$dir/$name.pdf').writeAsBytesSync(bytes);
    }

    testWidgets('the study sheet builds in colour', (tester) async {
      final bytes = (await tester.runAsync(
        () => AiPdf.build(
          studySheet(),
          const AiStyle(
            colors: true,
            accent: '#B91C1C',
            accent2: '#1D4ED8',
            themeId: 'study',
          ),
        ),
      ))!;
      expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
      expect(AiPdf.lastError, isNull);
      await save('study-color', bytes);
    });

    testWidgets('black and white is plain for every theme', (tester) async {
      for (final theme in AiTheme.presets) {
        final bytes = (await tester.runAsync(
          () => AiPdf.build(
            studySheet(),
            AiStyle(colors: false, themeId: theme.id),
          ),
        ))!;
        expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-', reason: theme.id);
        expect(AiPdf.lastError, isNull, reason: theme.id);
        if (theme.id == 'study' || theme.id == 'modern') {
          await save('plain-${theme.id}', bytes);
        }
      }
    });

    test('table cells carry no fill without colours', () {
      final table = AiBlockParser.parseAll(
        '{"t":"table","header":["أ","ب"],"rows":[["1","2"],["3","4"]]}',
      ).whereType<TableBlock>().single;
      final plain = table.toTableData(const AiStyle(colors: false));
      expect(
        plain.rows.expand((r) => r).every((c) => c.background == null),
        isTrue,
      );
      final colour = table.toTableData(const AiStyle(colors: true));
      expect(colour.rows.first.first.background, isNotNull);
    });
  });

  group('diagrams', () {
    testWidgets('each kind renders a PNG', (tester) async {
      for (final kind in ['flow', 'tree', 'cycle', 'timeline', 'mind']) {
        final block = DiagramBlock(
          kind: kind,
          nodes: const ['البداية', 'المعالجة', 'النتيجة', 'المراجعة'],
          edges: const [
            ('البداية', 'المعالجة'),
            ('المعالجة', 'النتيجة'),
            ('المعالجة', 'المراجعة'),
          ],
        );
        final bytes = (await tester.runAsync(
          () => AiDiagram.render(
            block,
            rtl: true,
            accent: '#0F766E',
            accent2: '#F59E0B',
            colors: true,
          ),
        ))!;
        expect(bytes.sublist(1, 4), utf8.encode('PNG'), reason: kind);
      }
    });
  });
}
