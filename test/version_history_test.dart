import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midad/core/services/html_export.dart';
import 'package:midad/data/repositories/version_history.dart';
import 'package:midad/features/documents/version_history_sheet.dart';
import 'package:midad/data/models/document_record.dart';
import 'package:document_core/document_core.dart';

List<int> b(String s) => utf8.encode(s);

void main() {
  group('VersionHistory', () {
    late Directory dir;
    late VersionHistory history;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('midad-history-');
      history = VersionHistory(dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('keeps versions newest first and reads them back', () async {
      await history.record('d1', b('one'), now: 1000, force: true);
      await history.record('d1', b('two'), now: 2000, force: true);
      final all = await history.list('d1');
      expect(all.map((e) => e.at), [2000, 1000]);
      expect(utf8.decode(await history.read(all.first)), 'two');
      expect(utf8.decode(await history.read(all.last)), 'one');
    });

    test('identical content is not kept twice', () async {
      await history.record('d1', b('same'), now: 1000, force: true);
      expect(
        await history.record('d1', b('same'), now: 9000, force: true),
        isNull,
      );
      expect((await history.list('d1')).length, 1);
    });

    test('periodic saves are spaced, forced ones are not', () async {
      await history.record('d1', b('a'), now: 0);
      expect(await history.record('d1', b('b'), now: 60 * 1000), isNull);
      expect(await history.record('d1', b('c'), now: 6 * 60 * 1000), isNotNull);
      expect(
        await history.record('d1', b('d'), now: 6 * 60 * 1000 + 1, force: true),
        isNotNull,
      );
      expect((await history.list('d1')).length, 3);
    });

    test('only the newest versions are kept', () async {
      for (var i = 0; i < 8; i++) {
        await history.record(
          'd1',
          b('v$i'),
          now: 1000 + i,
          force: true,
          keep: 5,
        );
      }
      final all = await history.list('d1');
      expect(all.length, 5);
      expect(utf8.decode(await history.read(all.first)), 'v7');
      expect(utf8.decode(await history.read(all.last)), 'v3');
    });

    test('labels survive and documents are separate', () async {
      await history.record('d1', b('x'), label: 'AI', now: 1, force: true);
      await history.record('d2', b('y'), now: 1, force: true);
      expect((await history.list('d1')).single.label, 'ai');
      expect((await history.list('d2')).single.label, '');
      await history.deleteAll('d1');
      expect(await history.list('d1'), isEmpty);
      expect((await history.list('d2')).length, 1);
    });
  });

  test('version previews read Word operations and plain text', () {
    DocumentRecord record(DocumentKind kind) => DocumentRecord(
      id: 'x',
      name: 'x',
      kind: kind,
      originalPath: '',
      payloadPath: '',
      lastOpened: 0,
      updatedAt: 0,
      favorite: false,
      dirty: false,
      encoding: 'utf-8',
      eol: 'lf',
    );
    expect(
      versionPreview(
        record(DocumentKind.docx),
        b('[{"insert":"مرحبا "},{"insert":"عالم\\n"}]'),
      ),
      'مرحبا عالم',
    );
    expect(versionPreview(record(DocumentKind.txt), b('a\n\n b')), 'a b');
  });

  group('HtmlExport', () {
    test('inline and block formatting', () {
      final html = HtmlExport.fromOperations('T', [
        {'insert': 'عنوان'},
        {
          'insert': '\n',
          'attributes': {'header': 1},
        },
        {
          'insert': 'غامق',
          'attributes': {'bold': true},
        },
        {'insert': ' و '},
        {
          'insert': 'رابط',
          'attributes': {'link': 'https://a.example/x?y=1&z=2'},
        },
        {'insert': '\n'},
        {'insert': 'one'},
        {
          'insert': '\n',
          'attributes': {'list': 'bullet'},
        },
        {'insert': 'two'},
        {
          'insert': '\n',
          'attributes': {'list': 'bullet'},
        },
      ]);
      expect(html, contains('<html lang="ar" dir="rtl">'));
      expect(html, contains('<h1 dir="auto">عنوان</h1>'));
      expect(html, contains('<strong>غامق</strong>'));
      expect(html, contains('<a href="https://a.example/x?y=1&amp;z=2">'));
      expect(html, contains('<ul>'));
      expect(RegExp('<li').allMatches(html).length, 2);
    });

    test('text is escaped and bad links, colors and images are dropped', () {
      final html = HtmlExport.fromOperations('<b>T</b>', [
        {
          'insert': '<script>alert(1)</script>',
          'attributes': {
            'link': 'javascript:alert(1)',
            'color': 'red;background:url(x)',
          },
        },
        {
          'insert': {'image': 'javascript:alert(1)'},
        },
        {'insert': '\n'},
      ]);
      expect(html, isNot(contains('<script>')));
      expect(html, contains('&lt;script&gt;'));
      expect(html, isNot(contains('javascript:')));
      expect(html, isNot(contains('url(x)')));
      expect(html, contains('<title>&lt;b&gt;T&lt;/b&gt;</title>'));
    });

    test('a table embed becomes a table', () {
      final table = jsonEncode({
        'rtl': false,
        'header': true,
        'rows': [
          [
            {'text': 'Item', 'bold': true},
            {'text': 'Price'},
          ],
          [
            {'text': 'Pen'},
            {'text': '3'},
          ],
        ],
      });
      final html = HtmlExport.fromOperations('T', [
        {
          'insert': {'midad-table': table},
        },
        {'insert': '\n'},
      ]);
      expect(html, contains('<table dir="ltr">'));
      expect(html, contains('>Item</th>'));
      expect(html, contains('>Pen</td>'));
    });

    test('plain text and markdown', () {
      expect(
        HtmlExport.fromText('t', 'Hello\n\nA & B'),
        allOf(contains('<p dir="auto">Hello</p>'), contains('A &amp; B')),
      );
      final md = HtmlExport.fromMarkdown('t', '# Title\n\n- a\n- b');
      expect(md, contains('<h1'));
      expect(md, contains('<li>a</li>'));
      expect(md, contains('lang="en"'));
    });
  });
}
