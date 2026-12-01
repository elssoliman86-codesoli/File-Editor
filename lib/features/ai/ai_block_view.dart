import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../document_editor/table/table_model.dart';
import 'ai_blocks.dart';

const _ink = Color(0xFF111827);
const _muted = Color(0xFF64748B);

Color _color(String hex, [Color fallback = _ink]) =>
    colorFromHex(hex) ?? fallback;

/// A generated block drawn on the live "paper" while the model writes.
class AiBlockView extends StatelessWidget {
  const AiBlockView({super.key, required this.block, required this.style});

  final AiBlock block;
  final AiStyle style;

  Color get _accent => style.colors ? _color(style.accent) : _ink;

  TextAlign _align(String align) => switch (align) {
    'center' => TextAlign.center,
    'justify' => TextAlign.justify,
    _ => TextAlign.start,
  };

  InlineSpan _span(String text, TextStyle base) => TextSpan(
    style: base,
    children: [
      for (final run in parseInline(text))
        TextSpan(
          text: run.text,
          style: TextStyle(
            fontWeight: run.bold ? FontWeight.w800 : null,
            fontStyle: run.italic ? FontStyle.italic : null,
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    switch (block) {
      case MetaBlock() || PageBreakBlock():
        if (block is PageBreakBlock) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(color: Color(0xFFCBD5E1), thickness: 1.2),
          );
        }
        return const SizedBox.shrink();
      case CoverBlock(:final lines):
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 26),
          child: Column(
            children: [
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    line.text,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: (line.size * 0.85).clamp(11, 30).toDouble(),
                      fontWeight: line.bold ? FontWeight.w800 : FontWeight.w500,
                      color: line.bold ? _accent : _ink,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
        );
      case HeadingBlock(:final level, :final text, :final color):
        return Padding(
          padding: EdgeInsets.only(top: level == 1 ? 14 : 8, bottom: 6),
          child: Text.rich(
            _span(
              text,
              TextStyle(
                fontSize: switch (level) {
                  1 => 21.0,
                  2 => 17.0,
                  _ => 15.0,
                },
                fontWeight: FontWeight.w800,
                height: 1.35,
                color: style.colors && color != null ? _color(color) : _accent,
              ),
            ),
          ),
        );
      case ParagraphBlock(:final text, :final align):
        return Padding(
          padding: const EdgeInsets.only(bottom: 9),
          child: Text.rich(
            _span(
              text,
              const TextStyle(fontSize: 14.5, height: 1.7, color: _ink),
            ),
            textAlign: _align(align),
          ),
        );
      case ListBlock(:final items, :final ordered):
        return Padding(
          padding: const EdgeInsets.only(bottom: 9),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 22,
                        child: Text(
                          ordered ? '${i + 1}.' : '•',
                          style: TextStyle(color: _accent, fontSize: 14.5),
                        ),
                      ),
                      Expanded(
                        child: Text.rich(
                          _span(
                            items[i],
                            const TextStyle(
                              fontSize: 14.5,
                              height: 1.6,
                              color: _ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      case TableBlock():
        return _table(block as TableBlock);
      case BoxBlock(:final title, :final text, :final color):
        final tone = style.colors ? _color(color ?? style.accent) : _muted;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tone.withAlpha(24),
            borderRadius: BorderRadius.circular(12),
            border: BorderDirectional(start: BorderSide(color: tone, width: 4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title.isNotEmpty)
                Text(
                  title,
                  style: TextStyle(fontWeight: FontWeight.w800, color: tone),
                ),
              Text.rich(
                _span(
                  text,
                  const TextStyle(fontSize: 14, height: 1.6, color: _ink),
                ),
              ),
            ],
          ),
        );
      case ImageBlock(:final bytes, :final caption):
        return _picture(bytes, caption, Icons.image_outlined);
      case DiagramBlock(:final bytes, :final caption, :final title):
        return Column(
          children: [
            if (title.isNotEmpty)
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            _picture(bytes, caption, Icons.account_tree_outlined),
          ],
        );
      case SlideBlock(:final title, :final bullets):
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _accent.withAlpha(16),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _accent.withAlpha(80)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: _accent,
                ),
              ),
              const SizedBox(height: 6),
              for (final b in bullets)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    '•  $b',
                    style: const TextStyle(color: _ink, height: 1.5),
                  ),
                ),
            ],
          ),
        );
      case SourcesBlock(:final items):
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                style.rtl ? 'المصادر' : 'Sources',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: _accent,
                ),
              ),
              for (var i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    '${i + 1}. ${items[i]}',
                    style: const TextStyle(fontSize: 12, color: _muted),
                  ),
                ),
            ],
          ),
        );
    }
  }

  Widget _picture(Uint8List? bytes, String caption, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: bytes == null
                ? Container(
                    height: 120,
                    width: double.infinity,
                    color: const Color(0xFFF1F5F9),
                    child: Icon(icon, size: 36, color: const Color(0xFF94A3B8)),
                  )
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 230),
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
          ),
          if (caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                caption,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontStyle: FontStyle.italic,
                  color: _muted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _table(TableBlock block) {
    final data = block.toTableData(style);
    final columns = data.columnCount;
    if (columns == 0) return const SizedBox.shrink();
    TextAlign align(String? a) => switch (a) {
      'center' => TextAlign.center,
      'left' => TextAlign.left,
      'right' => TextAlign.right,
      _ => TextAlign.start,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Table(
        border: TableBorder.all(color: const Color(0xFFCBD5E1), width: 0.8),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final row in data.rows)
            TableRow(
              children: [
                for (final cell in row)
                  Container(
                    color: colorFromHex(cell.background),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 7,
                    ),
                    child: Text(
                      cell.shown,
                      textAlign: align(cell.align),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: cell.bold
                            ? FontWeight.w800
                            : FontWeight.w400,
                        color: colorFromHex(cell.foreground) ?? _ink,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
