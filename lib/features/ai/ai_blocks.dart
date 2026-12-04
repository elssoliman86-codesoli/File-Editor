import 'dart:convert';
import 'dart:typed_data';

import '../document_editor/table/table_model.dart';
import 'ai_theme.dart';

/// How a document looks: its theme (layout), two accent colours and whether
/// colours are wanted at all. When the user did not ask for colours the
/// document stays sober (greys) but keeps the theme's layout.
class AiStyle {
  const AiStyle({
    this.colors = false,
    this.accent = '#1E3A8A',
    this.rtl = true,
    this.accent2 = '#0EA5E9',
    this.themeId = 'classic',
  });

  final bool colors;
  final String accent;
  final String accent2;
  final bool rtl;
  final String themeId;

  AiTheme get theme => AiTheme.byId(themeId);

  /// The colour used for headings and rules.
  String get main => colors ? accent : '#1F2937';

  /// The second colour (bullets, secondary headings).
  String get second => colors ? accent2 : '#64748B';

  /// A very light tint of [main] for backgrounds.
  String get soft => colors ? AiColors.tint(accent, 0.92) : AiColors.greySoft;

  AiStyle copyWith({
    bool? colors,
    String? accent,
    String? accent2,
    bool? rtl,
    String? themeId,
  }) => AiStyle(
    colors: colors ?? this.colors,
    accent: accent ?? this.accent,
    accent2: accent2 ?? this.accent2,
    rtl: rtl ?? this.rtl,
    themeId: themeId ?? this.themeId,
  );
}

String? _hex(Object? value) {
  final text = value?.toString().trim() ?? '';
  return RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(text)
      ? text.toUpperCase()
      : null;
}

String _text(Object? value) => value?.toString().trim() ?? '';

List<String> _strings(Object? value) => value is List
    ? [for (final item in value) _text(item)]
          .where((s) => s.isNotEmpty)
          .toList()
    : const [];

/// One piece of a generated document. The model writes them one per line
/// (JSON), the app renders them to Word, PDF, Markdown or text.
sealed class AiBlock {
  const AiBlock();

  Map<String, dynamic> toJson();

  /// Tolerant reader: unknown or broken blocks return null and are skipped.
  static AiBlock? fromJson(Map<dynamic, dynamic> json) {
    final type = _text(json['t'] ?? json['type']).toLowerCase();
    switch (type) {
      case 'meta':
        return MetaBlock(
          title: _text(json['title']),
          lang: _text(json['lang']),
          rtl: json['dir'] == null ? null : _text(json['dir']) == 'rtl',
          accent: _hex(json['accent']),
          accent2: _hex(json['accent2']),
          theme: _text(json['theme']).toLowerCase(),
          docType: _text(json['doc_type']),
          label: _text(json['label']),
        );
      case 'cover':
        final lines = <CoverLine>[];
        final raw = json['lines'];
        if (raw is List) {
          for (final item in raw) {
            if (item is Map) {
              final text = _text(item['text']);
              if (text.isEmpty) continue;
              lines.add(
                CoverLine(
                  text,
                  size: (num.tryParse('${item['size']}') ?? 16).toDouble(),
                  bold: item['bold'] == true,
                ),
              );
            } else if (item is String && item.trim().isNotEmpty) {
              lines.add(CoverLine(item.trim()));
            }
          }
        }
        return lines.isEmpty ? null : CoverBlock(lines);
      case 'h':
      case 'heading':
      case 'title':
        final text = _text(json['text']);
        if (text.isEmpty) return null;
        final level = (int.tryParse('${json['level']}') ?? 1).clamp(1, 3);
        return HeadingBlock(level, text, color: _hex(json['color']));
      case 'p':
      case 'paragraph':
      case 'text':
        final text = _text(json['text']);
        if (text.isEmpty) return null;
        return ParagraphBlock(
          text,
          align: _text(json['align']),
          color: _hex(json['color']),
        );
      case 'list':
      case 'bullets':
        final items = _strings(json['items']);
        return items.isEmpty
            ? null
            : ListBlock(items, ordered: json['ordered'] == true);
      case 'table':
        final header = _strings(json['header'] ?? json['headers']);
        final rows = <List<String>>[];
        final rawRows = json['rows'] ?? json['data'];
        if (rawRows is List) {
          for (final row in rawRows) {
            // Models sometimes write a row as an object or as one string.
            if (row is List) {
              rows.add([for (final c in row) _text(c)]);
            } else if (row is Map) {
              rows.add([for (final c in row.values) _text(c)]);
            } else if (row is String && row.trim().isNotEmpty) {
              rows.add([
                for (final c in row.split('|'))
                  if (c.trim().isNotEmpty) c.trim(),
              ]);
            }
          }
        }
        // Rosters: the app writes the empty numbered rows (a model should
        // not spend its answer on hundreds of blank lines).
        final blank = (int.tryParse('${json['blank_rows']}') ?? 0).clamp(
          0,
          AiBlockParser.maxBlankRows,
        );
        if (blank > 0) {
          var width = header.length;
          for (final row in rows) {
            if (row.length > width) width = row.length;
          }
          if (width == 0) width = 1;
          final numbered = json['numbered'] == true;
          for (var i = 1; i <= blank; i++) {
            rows.add([
              for (var c = 0; c < width; c++) numbered && c == 0 ? '$i' : '',
            ]);
          }
        }
        if (header.isEmpty && rows.isEmpty) return null;
        return TableBlock(
          header,
          rows,
          align: _strings(json['align']),
          headerColor: _hex(json['header_color']),
          zebra: json['zebra'] != false,
          totalRows: int.tryParse('${json['total_rows']}') ?? 0,
        );
      case 'box':
      case 'callout':
        final text = _text(json['text']);
        if (text.isEmpty) return null;
        return BoxBlock(
          text,
          title: _text(json['title']),
          color: _hex(json['color']),
          kind: _text(json['kind']).toLowerCase(),
        );
      case 'image':
        final query = _text(json['query']);
        final url = _text(json['url']);
        if (query.isEmpty && url.isEmpty) return null;
        return ImageBlock(
          query: query,
          url: url,
          caption: _text(json['caption']),
          size: _text(json['size']).toLowerCase(),
        );
      case 'diagram':
      case 'digraph':
        final nodes = _strings(json['nodes']);
        final edges = <(String, String)>[];
        final rawEdges = json['edges'];
        if (rawEdges is List) {
          for (final edge in rawEdges) {
            if (edge is List && edge.length >= 2) {
              edges.add((_text(edge[0]), _text(edge[1])));
            }
          }
        }
        if (nodes.length < 2) return null;
        return DiagramBlock(
          title: _text(json['title']),
          nodes: nodes,
          edges: edges,
          caption: _text(json['caption']),
          kind: _text(json['kind']).toLowerCase(),
        );
      case 'logo':
        final names = _strings(json['names'] ?? json['name']);
        return names.isEmpty ? null : LogoBlock(names.take(2).toList());
      case 'stats':
        final items = <StatItem>[];
        final rawItems = json['items'];
        if (rawItems is List) {
          for (final item in rawItems) {
            if (item is! Map) continue;
            final value = _text(item['value']);
            if (value.isEmpty) continue;
            items.add(StatItem(value, _text(item['label'])));
          }
        }
        return items.isEmpty ? null : StatsBlock(items.take(4).toList());
      case 'pagebreak':
      case 'page_break':
        return const PageBreakBlock();
      case 'slide':
        final title = _text(json['title']);
        if (title.isEmpty) return null;
        return SlideBlock(
          title,
          _strings(json['bullets']),
          notes: _text(json['notes']),
          imageQuery: _text(json['image_query']),
        );
      case 'sources':
        final items = _strings(json['items']);
        return items.isEmpty ? null : SourcesBlock(items);
    }
    return null;
  }
}

class MetaBlock extends AiBlock {
  const MetaBlock({
    this.title = '',
    this.lang = '',
    this.rtl,
    this.accent,
    this.accent2,
    this.theme = '',
    this.docType = '',
    this.label = '',
  });
  final String title;
  final String lang;
  final bool? rtl;
  final String? accent;
  final String? accent2;

  /// Design chosen by the model (an [AiTheme] id), or empty.
  final String theme;
  final String docType;

  /// Short name of the result (assistant runs): "ملخص", "حل الإجابات".
  final String label;

  @override
  Map<String, dynamic> toJson() => {
    't': 'meta',
    'title': title,
    if (lang.isNotEmpty) 'lang': lang,
    if (rtl != null) 'dir': rtl! ? 'rtl' : 'ltr',
    if (accent != null) 'accent': accent,
    if (accent2 != null) 'accent2': accent2,
    if (theme.isNotEmpty) 'theme': theme,
    if (docType.isNotEmpty) 'doc_type': docType,
    if (label.isNotEmpty) 'label': label,
  };
}

class CoverLine {
  const CoverLine(this.text, {this.size = 16, this.bold = false});
  final String text;
  final double size;
  final bool bold;
}

class CoverBlock extends AiBlock {
  const CoverBlock(this.lines);
  final List<CoverLine> lines;

  @override
  Map<String, dynamic> toJson() => {
    't': 'cover',
    'lines': [
      for (final l in lines) {'text': l.text, 'size': l.size, 'bold': l.bold},
    ],
  };
}

class HeadingBlock extends AiBlock {
  const HeadingBlock(this.level, this.text, {this.color});
  final int level;
  final String text;
  final String? color;

  @override
  Map<String, dynamic> toJson() => {
    't': 'h',
    'level': level,
    'text': text,
    if (color != null) 'color': color,
  };
}

class ParagraphBlock extends AiBlock {
  const ParagraphBlock(this.text, {this.align = '', this.color});
  final String text;
  final String align;
  final String? color;

  @override
  Map<String, dynamic> toJson() => {
    't': 'p',
    'text': text,
    if (align.isNotEmpty) 'align': align,
    if (color != null) 'color': color,
  };
}

class ListBlock extends AiBlock {
  const ListBlock(this.items, {this.ordered = false});
  final List<String> items;
  final bool ordered;

  @override
  Map<String, dynamic> toJson() => {
    't': 'list',
    'ordered': ordered,
    'items': items,
  };
}

class TableBlock extends AiBlock {
  const TableBlock(
    this.header,
    this.rows, {
    this.align = const [],
    this.headerColor,
    this.zebra = true,
    this.totalRows = 0,
  });
  final List<String> header;
  final List<List<String>> rows;
  final List<String> align;
  final String? headerColor;
  final bool zebra;

  /// How many of the last rows are totals (bold, tinted).
  final int totalRows;

  int get columns {
    var count = header.length;
    for (final row in rows) {
      if (row.length > count) count = row.length;
    }
    return count;
  }

  @override
  Map<String, dynamic> toJson() => {
    't': 'table',
    'header': header,
    'rows': rows,
    if (align.isNotEmpty) 'align': align,
    if (headerColor != null) 'header_color': headerColor,
    'zebra': zebra,
    if (totalRows > 0) 'total_rows': totalRows,
  };

  /// A computed, styled table. Formula cells (`=C2*D2`, `=SUM(E2:E6)`) are
  /// evaluated here by the app, never by the model, so totals are exact.
  TableData toTableData(AiStyle style) {
    final cols = columns;
    final accent = style.colors ? (headerColor ?? style.accent) : '#334155';
    final zebraTone = style.colors ? AiColors.tint(accent, 0.94) : '#F3F6FC';
    final totalTone = style.colors ? AiColors.tint(accent, 0.84) : '#E8EEFB';
    String? alignOf(int c) {
      final a = c < align.length ? align[c] : '';
      return switch (a) {
        'center' => 'center',
        'left' => 'left',
        'right' => 'right',
        _ => null,
      };
    }

    final data = <List<TableCellData>>[];
    if (header.isNotEmpty) {
      data.add([
        for (var c = 0; c < cols; c++)
          TableCellData(
            text: c < header.length ? header[c] : '',
            background: style.colors ? accent : null,
            foreground: style.colors ? '#FFFFFF' : null,
            bold: true,
            align: 'center',
          ),
      ]);
    }
    for (var r = 0; r < rows.length; r++) {
      final isTotal = totalRows > 0 && r >= rows.length - totalRows;
      data.add([
        for (var c = 0; c < cols; c++)
          TableCellData(
            text: c < rows[r].length ? rows[r][c] : '',
            background: !style.colors
                ? null
                : isTotal
                ? totalTone
                : (zebra && r.isOdd ? zebraTone : null),
            bold: isTotal,
            align: alignOf(c),
          ),
      ]);
    }
    return TableData(
      rows: data,
      rtl: style.rtl,
      header: header.isNotEmpty,
    ).recalculated();
  }
}

class BoxBlock extends AiBlock {
  const BoxBlock(this.text, {this.title = '', this.color, this.kind = ''});
  final String text;
  final String title;
  final String? color;

  /// `info`, `tip`, `warn`, `success`, `danger`, `quote`, `definition` or
  /// `example`: each kind has its own colour.
  final String kind;

  @override
  Map<String, dynamic> toJson() => {
    't': 'box',
    'text': text,
    if (title.isNotEmpty) 'title': title,
    if (color != null) 'color': color,
    if (kind.isNotEmpty) 'kind': kind,
  };
}

/// The default title of a callout [kind] ("نصيحة" / "Tip"), or empty.
String boxKindLabel(String kind, bool rtl) {
  const ar = {
    'tip': 'نصيحة',
    'warn': 'تنبيه',
    'success': 'نتيجة',
    'danger': 'تحذير',
    'quote': 'اقتباس',
    'definition': 'تعريف',
    'example': 'مثال',
    'info': 'معلومة',
  };
  const en = {
    'tip': 'Tip',
    'warn': 'Note',
    'success': 'Result',
    'danger': 'Warning',
    'quote': 'Quote',
    'definition': 'Definition',
    'example': 'Example',
    'info': 'Info',
  };
  return (rtl ? ar : en)[kind] ?? '';
}

class StatItem {
  const StatItem(this.value, this.label);
  final String value;
  final String label;
}

/// Big-number cards ("85%  /  Students"), one row of up to four.
class StatsBlock extends AiBlock {
  const StatsBlock(this.items);
  final List<StatItem> items;

  @override
  Map<String, dynamic> toJson() => {
    't': 'stats',
    'items': [
      for (final i in items) {'value': i.value, 'label': i.label},
    ],
  };
}

/// Official logos of well-known organisations named in the document (a
/// university, a company). The app looks them up and fills [images].
class LogoBlock extends AiBlock {
  LogoBlock(this.names, {List<Uint8List>? images}) : images = images ?? [];
  final List<String> names;
  final List<Uint8List> images;

  @override
  Map<String, dynamic> toJson() => {'t': 'logo', 'names': names};
}

/// An image the model asked for. The app downloads it ([url] first, then a
/// Wikimedia Commons search for [query]) and keeps the bytes in [bytes].
class ImageBlock extends AiBlock {
  ImageBlock({
    this.query = '',
    this.url = '',
    this.caption = '',
    this.size = '',
    this.bytes,
  });
  final String query;
  final String url;
  final String caption;

  /// `s`, `m`, `l` or `full` (empty = `m`): the width on the page.
  final String size;
  Uint8List? bytes;

  /// Share of the text width the picture takes.
  double get widthFraction => switch (size) {
    's' => 0.36,
    'l' => 0.82,
    'full' => 1.0,
    _ => 0.58,
  };

  @override
  Map<String, dynamic> toJson() => {
    't': 'image',
    if (query.isNotEmpty) 'query': query,
    if (url.isNotEmpty) 'url': url,
    if (caption.isNotEmpty) 'caption': caption,
    if (size.isNotEmpty) 'size': size,
  };
}

/// A flow / relationship diagram (a "digraph"): boxes and arrows. The app
/// draws it to a PNG itself, so it always renders and never needs a download.
class DiagramBlock extends AiBlock {
  DiagramBlock({
    required this.nodes,
    required this.edges,
    this.title = '',
    this.caption = '',
    this.kind = '',
    this.bytes,
  });
  final String title;
  final List<String> nodes;
  final List<(String, String)> edges;
  final String caption;

  /// `flow`, `tree`, `cycle`, `timeline` or `mind` (empty = `flow`).
  final String kind;
  Uint8List? bytes;

  @override
  Map<String, dynamic> toJson() => {
    't': 'diagram',
    if (title.isNotEmpty) 'title': title,
    'nodes': nodes,
    'edges': [
      for (final e in edges) [e.$1, e.$2],
    ],
    if (caption.isNotEmpty) 'caption': caption,
    if (kind.isNotEmpty) 'kind': kind,
  };
}

class PageBreakBlock extends AiBlock {
  const PageBreakBlock();

  @override
  Map<String, dynamic> toJson() => {'t': 'pagebreak'};
}

class SlideBlock extends AiBlock {
  const SlideBlock(
    this.title,
    this.bullets, {
    this.notes = '',
    this.imageQuery = '',
  });
  final String title;
  final List<String> bullets;
  final String notes;
  final String imageQuery;

  @override
  Map<String, dynamic> toJson() => {
    't': 'slide',
    'title': title,
    'bullets': bullets,
    if (notes.isNotEmpty) 'notes': notes,
    if (imageQuery.isNotEmpty) 'image_query': imageQuery,
  };
}

class SourcesBlock extends AiBlock {
  const SourcesBlock(this.items);
  final List<String> items;

  @override
  Map<String, dynamic> toJson() => {'t': 'sources', 'items': items};
}

/// Reads blocks out of streamed text. It scans for balanced `{...}` objects, so
/// one-object-per-line output, pretty-printed JSON, ``` fences and chatter
/// around the objects are all handled; text outside objects is ignored.
class AiBlockParser {
  /// Most empty rows one table block may add.
  static const maxBlankRows = 3000;

  final StringBuffer _buffer = StringBuffer();
  int _depth = 0;
  bool _inString = false;
  bool _escape = false;
  int _fed = 0;
  int _blockEnd = 0;

  /// True while a `{...}` object is still open (the text was cut inside it).
  bool get pending => _depth > 0;

  /// Offset, in all the text fed so far, just after the last complete object.
  int get lastBlockEnd => _blockEnd;

  /// Objects that could not be read even after repair (raw text), in order.
  final List<String> rejected = [];

  List<AiBlock> feed(String chunk) => [
    for (final item in feedAll(chunk))
      if (item is AiBlock) item,
  ];

  /// Like [feed], but a rejected object appears in its place in the list as
  /// a `String` (its raw text) so the caller can ask for it again.
  List<Object> feedAll(String chunk) {
    final out = <Object>[];
    for (var i = 0; i < chunk.length; i++) {
      final c = chunk[i];
      if (_depth == 0) {
        if (c == '{') {
          _depth = 1;
          _inString = false;
          _escape = false;
          _buffer
            ..clear()
            ..write(c);
        }
        continue;
      }
      _buffer.write(c);
      if (_inString) {
        if (_escape) {
          _escape = false;
        } else if (c == r'\') {
          _escape = true;
        } else if (c == '"') {
          _inString = false;
        }
        continue;
      }
      if (c == '"') {
        _inString = true;
      } else if (c == '{') {
        _depth++;
      } else if (c == '}') {
        _depth--;
        if (_depth == 0) {
          _blockEnd = _fed + i + 1;
          final source = _buffer.toString();
          final (block, unreadable) = _decode(source);
          if (block != null) {
            out.add(block);
          } else if (unreadable && _isBlockLike(source)) {
            rejected.add(source);
            out.add(source);
          }
        }
      }
    }
    _fed += chunk.length;
    return out;
  }

  /// A broken object that was meant as a block (it names a block type).
  static bool _isBlockLike(String source) =>
      RegExp(r'"(t|type)"\s*:\s*"').hasMatch(source);

  /// The block, and whether the text was not even valid JSON (as opposed
  /// to valid JSON that is not a block we know).
  static (AiBlock?, bool) _decode(String source) {
    for (final text in [source, repairJson(source)]) {
      try {
        final decoded = jsonDecode(text);
        return (decoded is Map ? AiBlock.fromJson(decoded) : null, false);
      } on FormatException {
        continue;
      }
    }
    return (null, true);
  }

  /// Fixes what models usually get wrong in a JSON line: a trailing comma,
  /// a raw line break inside a string, and a quote inside a string that was
  /// not escaped (it counts as the end of the string only when a `,` `:` `]`
  /// or `}` follows it).
  static String repairJson(String source) {
    final out = <int>[];
    var inString = false;
    for (var i = 0; i < source.length; i++) {
      final c = source[i];
      if (inString) {
        if (c == r'\') {
          out.add(c.codeUnitAt(0));
          if (i + 1 < source.length) {
            out.add(source.codeUnitAt(++i));
          }
        } else if (c == '"') {
          var j = i + 1;
          while (j < source.length && ' \n\r\t'.contains(source[j])) {
            j++;
          }
          final next = j < source.length ? source[j] : '';
          if (next.isEmpty || ',:]}'.contains(next)) {
            inString = false;
            out.add(0x22);
          } else {
            out
              ..add(0x5C)
              ..add(0x22);
          }
        } else if (c == '\n' || c == '\r' || c == '\t') {
          out.add(0x20);
        } else {
          out.add(source.codeUnitAt(i));
        }
        continue;
      }
      if (c == '"') {
        inString = true;
      } else if (c == '}' || c == ']') {
        var k = out.length - 1;
        while (k >= 0 && (out[k] == 0x20 || out[k] == 0x0A || out[k] == 0x0D)) {
          k--;
        }
        if (k >= 0 && out[k] == 0x2C) out.removeRange(k, out.length);
      }
      out.add(source.codeUnitAt(i));
    }
    return String.fromCharCodes(out);
  }

  /// Parses a complete text at once.
  static List<AiBlock> parseAll(String text) => AiBlockParser().feed(text);
}

/// One run of text with optional emphasis, from `**bold**` / `*italic*`.
class InlineRun {
  const InlineRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.mark = false,
  });
  final String text;
  final bool bold;
  final bool italic;

  /// `==highlighted==` key terms.
  final bool mark;
}

List<InlineRun> parseInline(String text) {
  final runs = <InlineRun>[];
  final pattern = RegExp(r'\*\*(.+?)\*\*|==(.+?)==|\*(.+?)\*');
  var cursor = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      runs.add(InlineRun(text.substring(cursor, match.start)));
    }
    if (match.group(1) != null) {
      runs.add(InlineRun(match.group(1)!, bold: true));
    } else if (match.group(2) != null) {
      runs.add(InlineRun(match.group(2)!, mark: true));
    } else {
      runs.add(InlineRun(match.group(3)!, italic: true));
    }
    cursor = match.end;
  }
  if (cursor < text.length) runs.add(InlineRun(text.substring(cursor)));
  return runs.isEmpty ? [InlineRun(text)] : runs;
}

/// The text without emphasis markers (plain text and PDF previews).
String stripInline(String text) => parseInline(text).map((r) => r.text).join();

/// Document-level facts gathered from the blocks.
class AiDocumentInfo {
  const AiDocumentInfo({
    required this.title,
    required this.rtl,
    required this.accent,
    required this.docType,
    this.metaAccent,
    this.metaAccent2,
    this.themeId = '',
  });
  final String title;
  final bool rtl;
  final String accent;
  final String docType;

  /// Colours and design the model chose (null / empty when it did not).
  final String? metaAccent;
  final String? metaAccent2;
  final String themeId;

  static AiDocumentInfo of(List<AiBlock> blocks, {AiStyle? fallback}) {
    MetaBlock? meta;
    for (final block in blocks) {
      if (block is MetaBlock) {
        meta = block;
        break;
      }
    }
    final style = fallback ?? const AiStyle();
    return AiDocumentInfo(
      title: meta?.title.isNotEmpty == true ? meta!.title : '',
      rtl: meta?.rtl ?? style.rtl,
      accent: meta?.accent ?? style.accent,
      docType: meta?.docType ?? '',
      metaAccent: meta?.accent,
      metaAccent2: meta?.accent2,
      themeId: meta?.theme ?? '',
    );
  }
}
