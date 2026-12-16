import '../document_editor/table/table_model.dart';
import 'ai_edit.dart';

/// Turns the editors' content into [EditItem]s and back.

// -- Rich editor (Quill delta) -------------------------------------------

const _blockKeys = {
  'header',
  'list',
  'align',
  'indent',
  'direction',
  'blockquote',
  'code-block',
};

class _QuillLine {
  _QuillLine(this.ops, this.block);
  final List<Map<String, dynamic>> ops;
  final Map<String, dynamic> block;
}

String _styleOf(Map<String, dynamic> block) {
  final header = block['header'];
  if (header == 1) return 'heading1';
  if (header == 2) return 'heading2';
  if (header == 3) return 'heading3';
  final list = block['list'];
  if (list == 'bullet') return 'bullet';
  if (list == 'ordered') return 'number';
  return 'normal';
}

Map<String, dynamic> _blockFor(String style, Map<String, dynamic> keep) {
  final out = Map<String, dynamic>.from(keep)
    ..remove('header')
    ..remove('list');
  switch (style) {
    case 'heading1':
      out['header'] = 1;
    case 'heading2':
      out['header'] = 2;
    case 'heading3':
      out['header'] = 3;
    case 'bullet':
      out['list'] = 'bullet';
    case 'number':
      out['list'] = 'ordered';
  }
  return out;
}

class QuillLineMeta {
  const QuillLineMeta(this.ops, this.block);

  /// The line's own inline operations, exactly as they were.
  final List<Map<String, dynamic>> ops;

  /// Line attributes (heading, list, alignment…), without the newline.
  final Map<String, dynamic> block;
}

/// Reads a Quill delta (as JSON operations) into outline items.
List<EditItem> quillToItems(List<Map<String, dynamic>> operations) {
  final lines = <_QuillLine>[];
  var current = <Map<String, dynamic>>[];
  void flush(Map<String, dynamic> block) {
    lines.add(_QuillLine(current, block));
    current = <Map<String, dynamic>>[];
  }

  for (final op in operations) {
    final insert = op['insert'];
    final attrs = op['attributes'] is Map
        ? Map<String, dynamic>.from(op['attributes'] as Map)
        : <String, dynamic>{};
    final block = {
      for (final e in attrs.entries)
        if (_blockKeys.contains(e.key)) e.key: e.value,
    };
    final inline = {
      for (final e in attrs.entries)
        if (!_blockKeys.contains(e.key)) e.key: e.value,
    };
    if (insert is String) {
      var from = 0;
      while (true) {
        final nl = insert.indexOf('\n', from);
        final piece = insert.substring(from, nl < 0 ? insert.length : nl);
        if (piece.isNotEmpty) {
          current.add({
            'insert': piece,
            if (inline.isNotEmpty) 'attributes': inline,
          });
        }
        if (nl < 0) break;
        flush(block);
        from = nl + 1;
      }
    } else {
      current.add({
        'insert': insert,
        if (attrs.isNotEmpty) 'attributes': attrs,
      });
    }
  }
  if (current.isNotEmpty) flush(const {});

  final items = <EditItem>[];
  var offset = 0;
  for (final line in lines) {
    final start = offset;
    var length = 1; // the newline
    final text = StringBuffer();
    var embeds = 0;
    String? tableJson;
    var embedLabel = '';
    for (final op in line.ops) {
      final insert = op['insert'];
      if (insert is String) {
        text.write(insert);
        length += insert.length;
      } else {
        length += 1;
        embeds++;
        if (insert is Map && insert.containsKey(kTableEmbed)) {
          tableJson = '${insert[kTableEmbed]}';
        } else if (insert is Map && insert.containsKey(kPageBreakEmbed)) {
          embedLabel = 'page break';
        } else {
          embedLabel = 'image';
        }
      }
    }
    offset += length;
    final meta = QuillLineMeta(line.ops, line.block);
    if (embeds == 1 && tableJson != null && text.isEmpty) {
      final table = TableData.tryParse(tableJson);
      if (table != null) {
        items.add(EditItem.table(table, start: start, end: offset, meta: meta));
        continue;
      }
    }
    if (embeds > 0) {
      items.add(
        EditItem.opaque(
          embedLabel.isEmpty ? 'embedded content' : embedLabel,
          start: start,
          end: offset,
          meta: meta,
        ),
      );
      continue;
    }
    items.add(
      EditItem.line(
        text.toString(),
        style: _styleOf(line.block),
        start: start,
        end: offset,
        meta: meta,
      ),
    );
  }
  return items;
}

/// Builds delta operations from [items]. Untouched items keep their
/// original operations, so nothing else in the document changes.
List<Map<String, dynamic>> itemsToQuill(List<EditItem> items) {
  final out = <Map<String, dynamic>>[];
  void newline(Map<String, dynamic> block) {
    out.add({'insert': '\n', if (block.isNotEmpty) 'attributes': block});
  }

  QuillLineMeta? neighbour(int index) {
    for (var i = index - 1; i >= 0; i--) {
      final m = items[i].meta;
      if (m is QuillLineMeta && items[i].kind == EditKind.line) return m;
    }
    for (var i = index + 1; i < items.length; i++) {
      final m = items[i].meta;
      if (m is QuillLineMeta && items[i].kind == EditKind.line) return m;
    }
    return null;
  }

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final meta = item.meta is QuillLineMeta ? item.meta as QuillLineMeta : null;
    switch (item.kind) {
      case EditKind.opaque:
        if (meta != null) {
          out.addAll(meta.ops);
          newline(meta.block);
        }
      case EditKind.table:
        final table = item.table!;
        if (!item.changed && meta != null) {
          out.addAll(meta.ops);
          newline(meta.block);
        } else {
          out.add({
            'insert': {kTableEmbed: table.toJson()},
          });
          newline(meta?.block ?? const {});
        }
      case EditKind.line:
        if (!item.changed && meta != null) {
          out.addAll(meta.ops);
          newline(meta.block);
          break;
        }
        // Keep direction/alignment of the line (or its neighbour) and the
        // look of its first run, but take heading/list from the new style.
        final base = meta ?? neighbour(i);
        final keep = <String, dynamic>{
          for (final e in (base?.block ?? const <String, dynamic>{}).entries)
            if (e.key != 'header' && e.key != 'list') e.key: e.value,
        };
        Map<String, dynamic>? inline;
        if (meta != null && !item.added) {
          for (final op in meta.ops) {
            if (op['insert'] is String && op['attributes'] is Map) {
              inline = Map<String, dynamic>.from(op['attributes'] as Map);
              break;
            }
          }
        }
        if (item.text.isNotEmpty) {
          out.add({
            'insert': item.text,
            if (inline != null && inline.isNotEmpty) 'attributes': inline,
          });
        }
        final style = item.style;
        final block = item.added || item.style != _styleOf(meta?.block ?? {})
            ? _blockFor(style, keep)
            : Map<String, dynamic>.from(meta?.block ?? const {});
        if (item.direction != null) {
          block
            ..remove('direction')
            ..remove('align');
          if (item.direction == 'rtl') {
            block
              ..['direction'] = 'rtl'
              ..['align'] = 'right';
          }
        }
        newline(block);
    }
  }
  if (out.isEmpty) newline(const {});
  return out;
}

// -- Plain text and Markdown ------------------------------------------------

/// One item per line of [text].
List<EditItem> textToItems(String text) {
  final lines = text.split('\n');
  final items = <EditItem>[];
  var offset = 0;
  for (final line in lines) {
    items.add(
      EditItem.line(line, start: offset, end: offset + line.length + 1),
    );
    offset += line.length + 1;
  }
  return items;
}

String itemsToText(List<EditItem> items) =>
    items.map((i) => i.kind == EditKind.line ? i.text : '').join('\n');
