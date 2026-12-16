import 'package:markdown/markdown.dart' as md;

import '../../features/document_editor/table/table_model.dart';

/// Turns the editor's Delta operations (or plain text) into one standalone
/// HTML page: no scripts, no external files, images inline.
class HtmlExport {
  const HtmlExport._();

  static String escape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static final _safeColor = RegExp(r'^(#[0-9a-fA-F]{3,8}|[a-zA-Z]{3,20})$');
  static final _rtlChar = RegExp(r'[֐-ࣿיִ-﷿ﹰ-﻿]');
  static final _safeUrl = RegExp(
    r'^(https?:|mailto:|tel:|#)',
    caseSensitive: false,
  );
  static final _safeImage = RegExp(
    r'^(data:image/(png|jpeg|jpg|gif|webp);base64,[A-Za-z0-9+/=]+|https?://\S+)$',
  );

  static bool _isRtl(String text) {
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (_rtlChar.hasMatch(ch)) return true;
      if (RegExp(r'[A-Za-z]').hasMatch(ch)) return false;
    }
    return false;
  }

  /// A page for [text], one paragraph per line.
  static String fromText(String title, String text) {
    final lines = text.split('\n');
    final body = StringBuffer();
    for (final line in lines) {
      body.writeln(
        line.trim().isEmpty
            ? '<p><br></p>'
            : '<p dir="auto">${escape(line)}</p>',
      );
    }
    return _page(title, body.toString(), _isRtl(text));
  }

  /// A page for Markdown [source]. Dangerous raw tags (script, iframe, style…)
  /// are neutralised by the tag filter.
  static String fromMarkdown(String title, String source) => _page(
    title,
    md.markdownToHtml(
      source,
      extensionSet: md.ExtensionSet.gitHubWeb,
      enableTagfilter: true,
    ),
    _isRtl(source),
  );

  /// A page for the Delta [operations] of a document.
  static String fromOperations(
    String title,
    List<Map<String, dynamic>> operations,
  ) {
    final lines = _lines(operations);
    final body = StringBuffer();
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final attrs = line.attrs;
      if (line.block != null) {
        body.writeln(line.block);
        i++;
      } else if (attrs['list'] != null) {
        final kind = attrs['list'];
        final ordered = kind == 'ordered';
        body.writeln(ordered ? '<ol>' : '<ul>');
        while (i < lines.length &&
            lines[i].block == null &&
            lines[i].attrs['list'] != null &&
            (lines[i].attrs['list'] == 'ordered') == ordered) {
          final l = lines[i];
          final indent = (l.attrs['indent'] as int?) ?? 0;
          final checked = l.attrs['list'] == 'checked'
              ? '&#9745; '
              : l.attrs['list'] == 'unchecked'
              ? '&#9744; '
              : '';
          body.writeln(
            '<li dir="auto"${indent > 0 ? ' style="margin-inline-start:${indent * 1.5}em"' : ''}>$checked${l.html}</li>',
          );
          i++;
        }
        body.writeln(ordered ? '</ol>' : '</ul>');
      } else if (attrs['code-block'] != null) {
        final code = StringBuffer();
        while (i < lines.length &&
            lines[i].block == null &&
            lines[i].attrs['code-block'] != null) {
          code.writeln(lines[i].plain);
          i++;
        }
        body.writeln(
          '<pre dir="ltr"><code>${escape(code.toString().trimRight())}</code></pre>',
        );
      } else if (attrs['blockquote'] != null) {
        body.writeln('<blockquote dir="auto">${line.html}</blockquote>');
        i++;
      } else {
        final header = attrs['header'];
        final tag = header is int && header >= 1 && header <= 6
            ? 'h$header'
            : 'p';
        final align = attrs['align'];
        final dir = attrs['direction'] == 'rtl' ? 'rtl' : 'auto';
        final style = align is String && _safeColor.hasMatch(align)
            ? ' style="text-align:$align"'
            : '';
        final content = line.html.isEmpty ? '<br>' : line.html;
        body.writeln('<$tag dir="$dir"$style>$content</$tag>');
        i++;
      }
    }
    final plain = lines.map((l) => l.plain).join('\n');
    return _page(title, body.toString(), _isRtl(plain));
  }

  static String _page(String title, String body, bool rtl) =>
      '''<!DOCTYPE html>
<html lang="${rtl ? 'ar' : 'en'}" dir="${rtl ? 'rtl' : 'ltr'}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escape(title)}</title>
<style>
body{max-width:46rem;margin:2rem auto;padding:0 1rem;font-family:"Noto Naskh Arabic","Segoe UI",system-ui,sans-serif;line-height:1.8;color:#1b1b1f}
h1,h2,h3,h4,h5,h6{line-height:1.35}
table{border-collapse:collapse;width:100%;margin:1rem 0}
td,th{border:1px solid #c5c7d0;padding:.4rem .6rem;vertical-align:top}
blockquote{margin:1rem 0;padding:.2rem 1rem;border-inline-start:4px solid #9aa0b4;color:#444}
pre{background:#f3f4f8;padding:.8rem;border-radius:8px;overflow:auto}
img{max-width:100%;height:auto}
</style>
</head>
<body>
$body</body>
</html>
''';

  // -- Delta -> lines ------------------------------------------------------

  static List<_Line> _lines(List<Map<String, dynamic>> operations) {
    final out = <_Line>[];
    var current = _Line();
    for (final op in operations) {
      final insert = op['insert'];
      final attrs = Map<String, dynamic>.from((op['attributes'] as Map?) ?? {});
      if (insert is String) {
        final parts = insert.split('\n');
        for (var i = 0; i < parts.length; i++) {
          if (parts[i].isNotEmpty) current.add(parts[i], attrs);
          if (i < parts.length - 1) {
            current.attrs = attrs;
            out.add(current);
            current = _Line();
          }
        }
      } else if (insert is Map) {
        if (insert.containsKey(kTableEmbed)) {
          if (!current.isEmpty) {
            out.add(current);
            current = _Line();
          }
          out.add(_Line()..block = _table('${insert[kTableEmbed]}'));
        } else if (insert.containsKey(kPageBreakEmbed)) {
          if (!current.isEmpty) {
            out.add(current);
            current = _Line();
          }
          out.add(_Line()..block = '<hr>');
        } else if (insert['image'] is String) {
          final src = insert['image'] as String;
          if (_safeImage.hasMatch(src)) {
            current.addRaw('<img src="${escape(src)}" alt="">');
          }
        }
      }
    }
    if (!current.isEmpty) out.add(current);
    return out;
  }

  static String _table(String json) {
    final table = TableData.tryParse(json);
    if (table == null) return '';
    final b = StringBuffer('<table dir="${table.rtl ? 'rtl' : 'ltr'}">\n');
    for (var r = 0; r < table.rows.length; r++) {
      b.writeln('<tr>');
      final tag = table.header && r == 0 ? 'th' : 'td';
      for (final cell in table.rows[r]) {
        final style = StringBuffer();
        if (cell.background != null && _safeColor.hasMatch(cell.background!)) {
          style.write('background:${cell.background};');
        }
        if (cell.foreground != null && _safeColor.hasMatch(cell.foreground!)) {
          style.write('color:${cell.foreground};');
        }
        if (cell.bold) style.write('font-weight:700;');
        if (cell.align != null && _safeColor.hasMatch(cell.align!)) {
          style.write('text-align:${cell.align};');
        }
        b.writeln(
          '<$tag dir="auto"${style.isEmpty ? '' : ' style="$style"'}>${escape(cell.shown).replaceAll('\n', '<br>')}</$tag>',
        );
      }
      b.writeln('</tr>');
    }
    b.writeln('</table>');
    return b.toString();
  }
}

class _Line {
  final _html = StringBuffer();
  final _plain = StringBuffer();
  Map<String, dynamic> attrs = const {};

  /// A whole block already written (a table, a page break).
  String? block;

  bool get isEmpty => _html.isEmpty && block == null;
  String get html => _html.toString();
  String get plain => _plain.toString();

  void addRaw(String html) => _html.write(html);

  void add(String text, Map<String, dynamic> a) {
    _plain.write(text);
    var out = HtmlExport.escape(text);
    final style = StringBuffer();
    final color = a['color'];
    if (color is String && HtmlExport._safeColor.hasMatch(color)) {
      style.write('color:$color;');
    }
    final background = a['background'];
    if (background is String && HtmlExport._safeColor.hasMatch(background)) {
      style.write('background:$background;');
    }
    final size = a['size'];
    if (size is num ||
        (size is String && RegExp(r'^\d+(\.\d+)?$').hasMatch(size))) {
      style.write('font-size:${size}pt;');
    }
    if (style.isNotEmpty) out = '<span style="$style">$out</span>';
    if (a['code'] == true) out = '<code>$out</code>';
    if (a['bold'] == true) out = '<strong>$out</strong>';
    if (a['italic'] == true) out = '<em>$out</em>';
    if (a['underline'] == true) out = '<u>$out</u>';
    if (a['strike'] == true) out = '<s>$out</s>';
    final link = a['link'];
    if (link is String && HtmlExport._safeUrl.hasMatch(link)) {
      out = '<a href="${HtmlExport.escape(link)}">$out</a>';
    }
    _html.write(out);
  }
}
