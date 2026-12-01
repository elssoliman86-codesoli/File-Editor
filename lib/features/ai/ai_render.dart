import 'dart:convert';
import 'dart:typed_data';

import '../document_editor/table/table_model.dart';
import 'ai_blocks.dart';

/// Turns generated blocks into the editor's content: Quill delta operations
/// for Word, Markdown, or plain text. (PDF lives in `ai_render_pdf.dart`.)
class AiRender {
  const AiRender._();

  static const _headingSize = {1: '22', 2: '18', 3: '16'};

  static String dataUri(Uint8List bytes, {bool png = false}) =>
      'data:image/${png ? 'png' : 'jpeg'};base64,${base64Encode(bytes)}';

  /// Quill operations for a Word document.
  static List<Map<String, dynamic>> word(List<AiBlock> blocks, AiStyle style) {
    final ops = <Map<String, dynamic>>[];
    final dir = style.rtl ? 'rtl' : null;
    final accent = style.colors ? style.accent : null;

    Map<String, dynamic> blockAttrs([Map<String, dynamic> extra = const {}]) =>
        {if (dir != null) 'direction': dir, ...extra};

    void newline([Map<String, dynamic> extra = const {}]) {
      final attrs = blockAttrs(extra);
      ops.add({'insert': '\n', if (attrs.isNotEmpty) 'attributes': attrs});
    }

    void runs(String text, {Map<String, dynamic> base = const {}}) {
      for (final run in parseInline(text)) {
        if (run.text.isEmpty) continue;
        final attrs = {
          ...base,
          if (run.bold) 'bold': true,
          if (run.italic) 'italic': true,
        };
        ops.add({
          'insert': run.text,
          if (attrs.isNotEmpty) 'attributes': attrs,
        });
      }
    }

    void tableOp(TableData table) {
      ops
        ..add({
          'insert': {kTableEmbed: table.toJson()},
        })
        ..add({'insert': '\n'});
    }

    void imageOp(Uint8List bytes, String caption, {bool png = false}) {
      ops
        ..add({
          'insert': {'image': dataUri(bytes, png: png)},
        })
        ..add({
          'insert': '\n',
          'attributes': {'align': 'center'},
        });
      if (caption.isNotEmpty) {
        runs(caption, base: const {'italic': true, 'size': '11'});
        newline({'align': 'center'});
      }
    }

    void pageBreak() {
      ops
        ..add({
          'insert': {kPageBreakEmbed: '1'},
        })
        ..add({'insert': '\n'});
    }

    for (final block in blocks) {
      switch (block) {
        case MetaBlock():
          break;
        case CoverBlock():
          for (var i = 0; i < 3; i++) {
            newline({'align': 'center'});
          }
          for (final line in block.lines) {
            ops.add({
              'insert': line.text,
              'attributes': {
                'size': '${line.size.round().clamp(10, 40)}',
                if (line.bold) 'bold': true,
                if (accent != null && line.bold) 'color': accent,
              },
            });
            newline({'align': 'center'});
            newline({'align': 'center'});
          }
        case HeadingBlock():
          runs(
            block.text,
            base: {
              'bold': true,
              'size': _headingSize[block.level]!,
              if ((block.color ?? accent) != null && style.colors)
                'color': block.color ?? accent,
            },
          );
          newline({'header': block.level});
        case ParagraphBlock():
          runs(
            block.text,
            base: {
              if (block.color != null && style.colors) 'color': block.color,
            },
          );
          newline(
            {
              'align': switch (block.align) {
                'center' => 'center',
                'justify' => 'justify',
                _ => null,
              },
            }..removeWhere((k, v) => v == null),
          );
        case ListBlock():
          for (final item in block.items) {
            runs(item);
            newline({'list': block.ordered ? 'ordered' : 'bullet'});
          }
        case TableBlock():
          tableOp(block.toTableData(style));
        case BoxBlock():
          final tint = style.colors ? '#EAF1FF' : '#F1F5F9';
          final rows = <List<TableCellData>>[
            if (block.title.isNotEmpty)
              [
                TableCellData(
                  text: block.title,
                  background: style.colors
                      ? block.color ?? style.accent
                      : '#334155',
                  foreground: '#FFFFFF',
                  bold: true,
                ),
              ],
            [TableCellData(text: stripInline(block.text), background: tint)],
          ];
          tableOp(
            TableData(
              rows: rows,
              rtl: style.rtl,
              header: block.title.isNotEmpty,
            ),
          );
        case ImageBlock():
          final bytes = block.bytes;
          if (bytes != null) imageOp(bytes, block.caption);
        case DiagramBlock():
          final bytes = block.bytes;
          if (bytes != null) {
            if (block.title.isNotEmpty) {
              runs(block.title, base: const {'bold': true});
              newline({'align': 'center'});
            }
            imageOp(bytes, block.caption, png: true);
          }
        case PageBreakBlock():
          pageBreak();
        case SlideBlock():
          runs(
            block.title,
            base: {
              'bold': true,
              'size': '26',
              if (accent != null) 'color': accent,
            },
          );
          newline({'header': 1, 'align': 'center'});
          for (final bullet in block.bullets) {
            runs(bullet);
            newline({'list': 'bullet'});
          }
          pageBreak();
        case SourcesBlock():
          runs(
            style.rtl ? 'المصادر' : 'Sources',
            base: {'bold': true, 'size': '18'},
          );
          newline({'header': 2});
          for (final item in block.items) {
            runs(item, base: const {'size': '12'});
            newline({'list': 'ordered'});
          }
      }
    }
    if (ops.isEmpty || ops.last['insert'] is! String) newline();
    return ops;
  }

  static String _cell(String text) =>
      text.replaceAll('|', r'\|').replaceAll('\n', ' ');

  static String markdown(List<AiBlock> blocks, AiStyle style) {
    final out = StringBuffer();
    for (final block in blocks) {
      switch (block) {
        case MetaBlock():
          break;
        case CoverBlock():
          for (final line in block.lines) {
            out.writeln(line.bold ? '## ${line.text}' : '**${line.text}**');
            out.writeln();
          }
          out.writeln('---\n');
        case HeadingBlock():
          out.writeln('${'#' * block.level} ${block.text}\n');
        case ParagraphBlock():
          out.writeln('${block.text}\n');
        case ListBlock():
          for (var i = 0; i < block.items.length; i++) {
            out.writeln(
              block.ordered
                  ? '${i + 1}. ${block.items[i]}'
                  : '- ${block.items[i]}',
            );
          }
          out.writeln();
        case TableBlock():
          final data = block.toTableData(style);
          final rows = [
            for (final row in data.rows) [for (final c in row) _cell(c.shown)],
          ];
          if (rows.isEmpty) break;
          final head = data.header
              ? rows.first
              : List.filled(data.columnCount, ' ');
          final body = data.header ? rows.skip(1) : rows;
          out.writeln('| ${head.join(' | ')} |');
          out.writeln('| ${List.filled(head.length, '---').join(' | ')} |');
          for (final row in body) {
            out.writeln('| ${row.join(' | ')} |');
          }
          out.writeln();
        case BoxBlock():
          if (block.title.isNotEmpty) out.writeln('> **${block.title}**');
          for (final line in block.text.split('\n')) {
            out.writeln('> $line');
          }
          out.writeln();
        case ImageBlock():
          if (block.url.isNotEmpty) {
            out.writeln('![${block.caption}](${block.url})\n');
          } else if (block.caption.isNotEmpty) {
            out.writeln('*${block.caption}*\n');
          }
        case DiagramBlock():
          if (block.title.isNotEmpty) out.writeln('**${block.title}**\n');
          out.writeln('```mermaid\ngraph TD');
          final ids = {
            for (var i = 0; i < block.nodes.length; i++) block.nodes[i]: 'n$i',
          };
          for (final entry in ids.entries) {
            out.writeln(
              '  ${entry.value}["${entry.key.replaceAll('"', "'")}"]',
            );
          }
          for (final (a, b) in block.edges) {
            if (ids[a] != null && ids[b] != null) {
              out.writeln('  ${ids[a]} --> ${ids[b]}');
            }
          }
          out.writeln('```\n');
        case PageBreakBlock():
          out.writeln('---\n');
        case SlideBlock():
          out.writeln('## ${block.title}\n');
          for (final bullet in block.bullets) {
            out.writeln('- $bullet');
          }
          out.writeln('\n---\n');
        case SourcesBlock():
          out.writeln('## ${style.rtl ? 'المصادر' : 'Sources'}\n');
          for (final item in block.items) {
            out.writeln('- $item');
          }
          out.writeln();
      }
    }
    return out.toString().trimRight();
  }

  static String plainText(List<AiBlock> blocks, AiStyle style) {
    final out = StringBuffer();
    for (final block in blocks) {
      switch (block) {
        case MetaBlock() || PageBreakBlock() || DiagramBlock() || ImageBlock():
          if (block is PageBreakBlock) out.writeln();
        case CoverBlock():
          for (final line in block.lines) {
            out.writeln(line.text);
          }
          out.writeln();
        case HeadingBlock():
          out.writeln('\n${stripInline(block.text)}');
          out.writeln('=' * 10);
        case ParagraphBlock():
          out.writeln('${stripInline(block.text)}\n');
        case ListBlock():
          for (var i = 0; i < block.items.length; i++) {
            out.writeln(
              '${block.ordered ? '${i + 1}.' : '•'} ${stripInline(block.items[i])}',
            );
          }
          out.writeln();
        case TableBlock():
          for (final row in block.toTableData(style).rows) {
            out.writeln(row.map((c) => c.shown).join(' | '));
          }
          out.writeln();
        case BoxBlock():
          if (block.title.isNotEmpty) out.writeln(block.title);
          out.writeln('${stripInline(block.text)}\n');
        case SlideBlock():
          out.writeln(block.title);
          for (final bullet in block.bullets) {
            out.writeln('• $bullet');
          }
          out.writeln();
        case SourcesBlock():
          out.writeln(style.rtl ? 'المصادر' : 'Sources');
          for (final item in block.items) {
            out.writeln('- $item');
          }
      }
    }
    return out.toString().trimRight();
  }
}
