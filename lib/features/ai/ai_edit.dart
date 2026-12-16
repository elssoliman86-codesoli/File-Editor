import 'dart:convert';

import '../document_editor/table/table_model.dart';

/// "AI edit": the model changes the document that is open, in place, instead
/// of writing a new file. The document is shown to the model as a numbered
/// outline; the model answers with small operations on those numbers, and
/// this file applies them. Sorting and counting are done here, not by the
/// model, so a list of 600 names comes out right.

/// What one outline entry is.
enum EditKind { line, table, opaque }

/// One paragraph, one table, or something that is only carried along (an
/// image, a page break).
class EditItem {
  EditItem.line(
    this.text, {
    this.style = 'normal',
    this.start = 0,
    this.end = 0,
    this.meta,
  }) : kind = EditKind.line,
       table = null,
       label = '';

  EditItem.table(
    TableData this.table, {
    this.start = 0,
    this.end = 0,
    this.meta,
  }) : kind = EditKind.table,
       text = '',
       style = 'normal',
       label = '';

  EditItem.opaque(this.label, {this.start = 0, this.end = 0, this.meta})
    : kind = EditKind.opaque,
      text = '',
      style = 'normal',
      table = null;

  final EditKind kind;
  String text;
  String style;

  /// `rtl` or `ltr` when an operation set the direction of the paragraph
  /// (translation into another script); null leaves it as it is.
  String? direction;
  TableData? table;
  final String label;

  /// Position in the editor, used to find what the user selected.
  final int start;
  final int end;

  /// Whatever the editor adapter needs to rebuild this item unchanged.
  final Object? meta;

  /// Set when an operation touched it.
  bool changed = false;

  /// Set on items created by an operation.
  bool added = false;

  /// Number shown to the model (1-based), fixed for the whole run.
  int id = 0;
}

/// Why an operation was not applied.
class EditSkip {
  const EditSkip(this.op, this.reason);
  final String op;
  final String reason;
  @override
  String toString() => '$op: $reason';
}

class AiEditResult {
  AiEditResult({
    required this.items,
    required this.summary,
    required this.applied,
    required this.skipped,
    required this.plan,
  });

  /// The plan that produced this result (it can be applied again later).
  final AiEditPlan plan;
  final List<EditItem> items;
  final String summary;
  final int applied;
  final List<EditSkip> skipped;

  bool get changedAnything => applied > 0;
}

/// The model's answer, parsed.
class AiEditPlan {
  const AiEditPlan(this.summary, this.ops);
  final String summary;
  final List<Map<String, dynamic>> ops;

  /// Takes the first JSON object out of [raw] (fences and chatter allowed).
  static AiEditPlan parse(String raw) {
    var text = raw.trim();
    text = text.replaceAll(RegExp(r'```[a-zA-Z]*'), '');
    final first = text.indexOf('{');
    final last = text.lastIndexOf('}');
    if (first < 0 || last <= first) {
      throw const FormatException('no JSON object in the answer');
    }
    final decoded = jsonDecode(text.substring(first, last + 1));
    if (decoded is! Map) throw const FormatException('answer is not an object');
    final raws = decoded['ops'];
    final ops = <Map<String, dynamic>>[
      if (raws is List)
        for (final op in raws)
          if (op is Map) Map<String, dynamic>.from(op),
    ];
    return AiEditPlan((decoded['summary'] ?? '').toString().trim(), ops);
  }
}

/// Arabic-aware sort key: no marks, one alef, one yeh, one heh, Latin
/// lower-case and Arabic digits as Western ones.
String sortKey(String text) {
  const digits = '٠١٢٣٤٥٦٧٨٩';
  final out = StringBuffer();
  for (final rune in text.trim().toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    if (RegExp(r'[ً-ٰٟـ]').hasMatch(ch)) continue;
    final d = digits.indexOf(ch);
    if (d >= 0) {
      out.write(d);
      continue;
    }
    out.write(switch (ch) {
      'أ' || 'إ' || 'آ' || 'ٱ' => 'ا',
      'ى' => 'ي',
      'ة' => 'ه',
      'ؤ' => 'و',
      'ئ' => 'ي',
      _ => ch,
    });
  }
  return out.toString().replaceAll(RegExp(r'\s+'), ' ');
}

/// Whole-number aware comparison used by `sort` ("asc"/"desc", [numeric]).
int compareCells(String a, String b, {bool numeric = false}) {
  if (numeric) {
    final x = FormulaEvaluator.parseNumber(a);
    final y = FormulaEvaluator.parseNumber(b);
    if (x != null && y != null) return x.compareTo(y);
    if (x != null) return -1;
    if (y != null) return 1;
  }
  return sortKey(a).compareTo(sortKey(b));
}

/// The outline sent to the model, and the engine that applies its answer.
class AiEditEngine {
  AiEditEngine(List<EditItem> items) : items = List.of(items) {
    for (var i = 0; i < this.items.length; i++) {
      this.items[i].id = i + 1;
    }
  }

  static const maxCells = 20000;
  static const maxLineChars = 600;
  static const maxOutlineChars = 120000;
  static const maxShownRows = 40;

  final List<EditItem> items;

  /// Ids of the items inside the user's selection (for "this paragraph").
  List<int> selectedIds(int start, int end) {
    if (end <= start) return const [];
    return [
      for (final item in items)
        if (item.start < end && item.end > start) item.id,
    ];
  }

  // -- outline ----------------------------------------------------------

  String outline() {
    final out = StringBuffer();
    var used = 0;
    var omitted = 0;
    for (final item in items) {
      final block = _describe(item);
      if (used + block.length > maxOutlineChars) {
        omitted++;
        continue;
      }
      used += block.length;
      out.writeln(block);
    }
    if (omitted > 0) {
      out.writeln(
        '(… $omitted more items omitted because the document is long)',
      );
    }
    return out.toString().trimRight();
  }

  String _describe(EditItem item) {
    switch (item.kind) {
      case EditKind.opaque:
        return '[${item.id}] (${item.label})';
      case EditKind.line:
        var text = item.text;
        if (text.length > maxLineChars) {
          text = '${text.substring(0, maxLineChars)}…';
        }
        final style = item.style == 'normal' ? '' : '(${item.style}) ';
        return '[${item.id}] $style$text';
      case EditKind.table:
        final table = item.table!;
        final buffer = StringBuffer(
          '[${item.id}] TABLE ${table.rowCount} rows x ${table.columnCount} '
          'columns${table.header ? ', first row is the header' : ''}',
        );
        final shown = table.rowCount <= maxShownRows
            ? table.rowCount
            : maxShownRows - 5;
        for (var r = 0; r < shown; r++) {
          buffer.write('\n  r$r: ${_rowText(table.rows[r])}');
        }
        if (shown < table.rowCount) {
          var tail = table.rowCount - 5;
          if (tail < shown) tail = shown;
          final skipped = tail - shown;
          if (skipped > 0) {
            var empty = 0;
            for (var r = shown; r < tail; r++) {
              if (table.rows[r].every((c) => c.text.trim().isEmpty)) empty++;
            }
            buffer.write(
              '\n  … rows r$shown-r${tail - 1} ($skipped rows, $empty of them '
              'completely empty)',
            );
          }
          for (var r = tail; r < table.rowCount; r++) {
            buffer.write('\n  r$r: ${_rowText(table.rows[r])}');
          }
        }
        return buffer.toString();
    }
  }

  String _rowText(List<TableCellData> row) =>
      row.map((c) => c.text.replaceAll('\n', ' ')).join(' | ');

  // -- application ------------------------------------------------------

  AiEditResult apply(AiEditPlan plan) {
    var applied = 0;
    final skipped = <EditSkip>[];
    for (final op in plan.ops) {
      final name = (op['op'] ?? '').toString();
      try {
        final reason = _run(name, op);
        if (reason == null) {
          applied++;
        } else {
          skipped.add(EditSkip(name, reason));
        }
      } on Object catch (e) {
        skipped.add(EditSkip(name, '$e'));
      }
    }
    return AiEditResult(
      items: items,
      summary: plan.summary,
      applied: applied,
      skipped: skipped,
      plan: plan,
    );
  }

  int _int(Object? value, [int fallback = -1]) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}'.trim()) ?? fallback;
  }

  static int _clamp(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

  EditItem? _byId(Object? id) {
    final n = _int(id);
    for (final item in items) {
      if (item.id == n) return item;
    }
    return null;
  }

  EditItem? _tableById(Object? id) {
    final item = _byId(id);
    return item != null && item.kind == EditKind.table ? item : null;
  }

  static const styles = {
    'normal',
    'heading1',
    'heading2',
    'heading3',
    'bullet',
    'number',
  };

  String _style(Object? value, [String fallback = 'normal']) {
    final s = (value ?? '').toString().trim().toLowerCase();
    return styles.contains(s) ? s : fallback;
  }

  /// Returns null on success, otherwise why nothing was done.
  String? _run(String name, Map<String, dynamic> op) {
    switch (name) {
      case 'replace':
        final item = _byId(op['id']);
        if (item == null || item.kind != EditKind.line) {
          return 'item ${op['id']} is not a paragraph';
        }
        final lines = '${op['text'] ?? ''}'.split('\n');
        item.text = lines.first;
        item.changed = true;
        if (op['style'] != null) item.style = _style(op['style'], item.style);
        final direction = op['direction'];
        if (direction == 'rtl' || direction == 'ltr') {
          item.direction = direction as String;
        }
        _insertLines(item, lines.skip(1).toList(), item.style);
        return null;
      case 'insert_after':
        final lines = '${op['text'] ?? ''}'.split('\n');
        final id = _int(op['id'], 0);
        final at = id == 0 ? -1 : items.indexWhere((i) => i.id == id);
        if (id != 0 && at < 0) return 'item $id does not exist';
        final style = _style(op['style']);
        final added = [
          for (final line in lines)
            EditItem.line(line, style: style)
              ..changed = true
              ..added = true,
        ];
        items.insertAll(at + 1, added);
        return null;
      case 'insert_lines':
        // Several paragraphs, each with its own style (used by the
        // "insert answer" button; models use insert_after).
        final raw = op['lines'];
        if (raw is! List || raw.isEmpty) return 'no lines';
        final at = op['id'] == null
            ? items.length - 1
            : (_int(op['id'], 0) == 0
                  ? -1
                  : items.indexWhere((i) => i.id == _int(op['id'])));
        if (op['id'] != null && _int(op['id'], 0) != 0 && at < 0) {
          return 'item ${op['id']} does not exist';
        }
        items.insertAll(at + 1, [
          for (final line in raw)
            if (line is Map)
              EditItem.line(
                  '${line['text'] ?? ''}',
                  style: _style(line['style']),
                )
                ..changed = true
                ..added = true,
        ]);
        return null;
      case 'delete':
        final ids = op['ids'] is List
            ? [for (final v in op['ids'] as List) _int(v)]
            : [_int(op['id'])];
        final doomed = items.where((i) => ids.contains(i.id)).toList();
        if (doomed.isEmpty) return 'nothing to delete';
        items.removeWhere(doomed.contains);
        return null;
      case 'delete_range':
        final from = _int(op['from']);
        final to = _int(op['to']);
        final before = items.length;
        items.removeWhere((i) => i.id >= from && i.id <= to);
        return before == items.length ? 'nothing in that range' : null;
      case 'set_style':
        final item = _byId(op['id']);
        if (item == null || item.kind != EditKind.line)
          return 'not a paragraph';
        item.style = _style(op['style'], item.style);
        item.changed = true;
        return null;
      case 'replace_text':
        return _replaceText(op);
      case 'insert_table':
        return _insertTable(op);
      case 'set_cells':
        return _setCells(op);
      case 'fill_column':
        return _fillColumn(op);
      case 'fill_row':
        return _fillRow(op);
      case 'sort_rows':
        return _sortRows(op);
      case 'add_rows':
        return _addRows(op);
      case 'delete_rows':
        return _deleteRows(op);
      case 'add_column':
        return _addColumn(op);
      case 'delete_column':
        return _deleteColumn(op);
      default:
        return 'unknown operation';
    }
  }

  void _insertLines(EditItem after, List<String> lines, String style) {
    if (lines.isEmpty) return;
    final at = items.indexOf(after);
    items.insertAll(at + 1, [
      for (final line in lines)
        EditItem.line(line, style: style)
          ..changed = true
          ..added = true,
    ]);
  }

  String? _replaceText(Map<String, dynamic> op) {
    final find = '${op['find'] ?? ''}';
    final replacement = '${op['replace'] ?? ''}';
    if (find.isEmpty) return 'empty search text';
    var count = 0;
    for (final item in items) {
      if (item.kind == EditKind.line && item.text.contains(find)) {
        count += find.allMatches(item.text).length;
        item.text = item.text.replaceAll(find, replacement);
        item.changed = true;
      } else if (item.kind == EditKind.table) {
        final table = item.table!;
        for (var r = 0; r < table.rowCount; r++) {
          for (var c = 0; c < table.rows[r].length; c++) {
            final cell = table.rows[r][c];
            if (cell.text.contains(find)) {
              count += find.allMatches(cell.text).length;
              table.rows[r][c] = cell.copyWith(
                text: cell.text.replaceAll(find, replacement),
              );
              item.changed = true;
            }
          }
        }
      }
    }
    return count == 0 ? 'text not found' : null;
  }

  TableCellData _blank(TableData table, int row, int column) {
    // New cells copy the look of the cell above, without its text.
    final above = row > 0 && column < table.rows[row - 1].length
        ? table.rows[row - 1][column]
        : null;
    if (above == null || (table.header && row == 1)) {
      return const TableCellData();
    }
    return TableCellData(
      background: above.background,
      foreground: above.foreground,
      bold: above.bold,
      align: above.align,
    );
  }

  void _growTo(TableData table, int rows, {int? columns}) {
    if (rows * (columns ?? table.columnCount) > maxCells) {
      throw const FormatException('table too big');
    }
    final cols = columns ?? table.columnCount;
    for (final row in table.rows) {
      while (row.length < cols) {
        row.add(const TableCellData());
      }
    }
    while (table.rowCount < rows) {
      final r = table.rowCount;
      table.rows.add([for (var c = 0; c < cols; c++) _blank(table, r, c)]);
    }
  }

  String? _setCells(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final cells = op['cells'];
    if (cells is! List) return 'no cells';
    final table = item.table!;
    var done = 0;
    for (final entry in cells) {
      if (entry is! Map) continue;
      final r = _int(entry['r']);
      final c = _int(entry['c']);
      if (r < 0 || c < 0 || r > 5000 || c > 60) continue;
      _growTo(table, r + 1, columns: c >= table.columnCount ? c + 1 : null);
      table.rows[r][c] = table.rows[r][c].copyWith(
        text: '${entry['text'] ?? ''}',
      );
      done++;
    }
    if (done == 0) return 'no valid cells';
    item.changed = true;
    return null;
  }

  int _firstBodyRow(TableData table) => table.header ? 1 : 0;

  List<String> _values(Object? raw) {
    if (raw is List) return [for (final v in raw) '$v'.trim()];
    if (raw is String) {
      return raw
          .split(RegExp(r'[\n\r]+'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [];
  }

  void _sortList(List<String> values, Object? sort, bool numeric) {
    final order = '$sort'.toLowerCase();
    if (order == 'asc' || order == 'desc') {
      values.sort((a, b) => compareCells(a, b, numeric: numeric));
      if (order == 'desc') {
        final reversed = values.reversed.toList();
        values
          ..clear()
          ..addAll(reversed);
      }
    }
  }

  String? _fillColumn(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final table = item.table!;
    final col = _int(op['col']);
    if (col < 0 || col > 60) return 'bad column';
    final values = _values(op['values']);
    if (values.isEmpty) return 'no values';
    _sortList(values, op['sort'], op['numeric'] == true);
    final start = op['start_row'] == null
        ? _firstBodyRow(table)
        : _int(op['start_row'], _firstBodyRow(table));
    _growTo(
      table,
      start + values.length,
      columns: col >= table.columnCount ? col + 1 : null,
    );
    for (var i = 0; i < values.length; i++) {
      final r = start + i;
      table.rows[r][col] = table.rows[r][col].copyWith(text: values[i]);
    }
    item.changed = true;
    return null;
  }

  String? _fillRow(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final table = item.table!;
    final row = _int(op['row']);
    final values = _values(op['values']);
    if (row < 0 || row > 5000 || values.isEmpty) return 'bad row';
    final start = _clamp(_int(op['start_col'], 0), 0, 60);
    _growTo(
      table,
      row + 1,
      columns: start + values.length > table.columnCount
          ? start + values.length
          : null,
    );
    for (var i = 0; i < values.length; i++) {
      table.rows[row][start + i] = table.rows[row][start + i].copyWith(
        text: values[i],
      );
    }
    item.changed = true;
    return null;
  }

  String? _sortRows(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final table = item.table!;
    final col = _int(op['col'], 0);
    if (col < 0 || col >= table.columnCount) return 'bad column';
    final start = _firstBodyRow(table);
    final body = table.rows.sublist(start);
    // Rows without text in the sort column stay at the end.
    final filled = body.where((r) => r[col].text.trim().isNotEmpty).toList();
    final empty = body.where((r) => r[col].text.trim().isEmpty).toList();
    final numeric = op['numeric'] == true;
    filled.sort(
      (a, b) => compareCells(a[col].text, b[col].text, numeric: numeric),
    );
    final ordered = '${op['order']}'.toLowerCase() == 'desc'
        ? filled.reversed.toList()
        : filled;
    table.rows
      ..removeRange(start, table.rowCount)
      ..addAll(ordered)
      ..addAll(empty);
    item.changed = true;
    return null;
  }

  String? _addRows(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final table = item.table!;
    final rows = op['rows'];
    final count = rows is List ? rows.length : _int(op['count'], 1);
    if (count < 1 || (table.rowCount + count) * table.columnCount > maxCells) {
      return 'bad row count';
    }
    var at = op['after_row'] == null
        ? table.rowCount
        : _clamp(
            _int(op['after_row'], table.rowCount - 1) + 1,
            0,
            table.rowCount,
          );
    for (var i = 0; i < count; i++) {
      final fresh = <TableCellData>[];
      for (var c = 0; c < table.columnCount; c++) {
        var cell = _blank(table, at == 0 ? 1 : at, c);
        if (rows is List && rows[i] is List && c < (rows[i] as List).length) {
          cell = cell.copyWith(text: '${(rows[i] as List)[c]}');
        }
        fresh.add(cell);
      }
      table.rows.insert(at, fresh);
      at++;
    }
    item.changed = true;
    return null;
  }

  String? _deleteRows(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final table = item.table!;
    final wanted = <int>{};
    if (op['rows'] is List) {
      for (final v in op['rows'] as List) {
        wanted.add(_int(v));
      }
    }
    if (op['from'] != null && op['to'] != null) {
      for (var r = _int(op['from']); r <= _int(op['to']); r++) {
        wanted.add(r);
      }
    }
    if (op['empty'] == true) {
      for (var r = _firstBodyRow(table); r < table.rowCount; r++) {
        if (table.rows[r].every((c) => c.text.trim().isEmpty)) wanted.add(r);
      }
    }
    final valid = wanted.where((r) => r >= 0 && r < table.rowCount).toList()
      ..sort((a, b) => b.compareTo(a));
    if (valid.isEmpty) return 'no such rows';
    for (final r in valid) {
      table.rows.removeAt(r);
    }
    if (table.rows.isEmpty) {
      // Keep at least one row so the table stays valid.
      table.rows.add([
        for (var c = 0; c < item.table!.columnCount; c++) const TableCellData(),
      ]);
    }
    item.changed = true;
    return null;
  }

  String? _addColumn(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final table = item.table!;
    if (table.columnCount >= 40) return 'too many columns';
    final at = op['index'] == null
        ? table.columnCount
        : _clamp(_int(op['index'], table.columnCount), 0, table.columnCount);
    final numbered = op['numbered'] == true;
    final values = _values(op['values']);
    _sortList(values, op['sort'], op['numeric'] == true);
    final start = _firstBodyRow(table);
    for (var r = 0; r < table.rowCount; r++) {
      TableCellData cell;
      if (table.header && r == 0) {
        final head = table.rows[0].isEmpty ? null : table.rows[0].first;
        cell = TableCellData(
          text: '${op['header'] ?? ''}',
          background: head?.background,
          foreground: head?.foreground,
          bold: head?.bold ?? true,
          align: head?.align,
        );
      } else {
        cell = _blank(table, r, _clamp(at, 0, table.columnCount - 1));
        final n = r - start;
        if (numbered) {
          cell = cell.copyWith(text: '${n + 1}');
        } else if (n >= 0 && n < values.length) {
          cell = cell.copyWith(text: values[n]);
        }
      }
      table.rows[r].insert(at, cell);
    }
    // More values than rows: grow the table.
    if (!numbered && values.length > table.rowCount - start) {
      _growTo(table, start + values.length);
      for (var n = table.rowCount - start - 1; n >= 0; n--) {
        if (n < values.length) {
          final r = start + n;
          table.rows[r][at] = table.rows[r][at].copyWith(text: values[n]);
        }
      }
    }
    item.changed = true;
    return null;
  }

  String? _deleteColumn(Map<String, dynamic> op) {
    final item = _tableById(op['table']);
    if (item == null) return 'item ${op['table']} is not a table';
    final table = item.table!;
    final col = _int(op['col']);
    if (col < 0 || col >= table.columnCount) return 'bad column';
    if (table.columnCount <= 1) return 'a table needs one column';
    for (final row in table.rows) {
      row.removeAt(col);
    }
    item.changed = true;
    return null;
  }

  String? _insertTable(Map<String, dynamic> op) {
    final raw = op['rows'];
    if (raw is! List || raw.isEmpty) return 'no rows';
    final rows = <List<String>>[
      for (final r in raw)
        if (r is List) [for (final c in r) '$c'],
    ];
    if (rows.isEmpty) return 'no rows';
    final columns = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    if (rows.length * columns > maxCells) return 'table too big';
    final header = op['header'] != false;
    final table = TableData.blank(rows.length, columns, header: header);
    for (var r = 0; r < rows.length; r++) {
      for (var c = 0; c < rows[r].length; c++) {
        table.rows[r][c] = table.rows[r][c].copyWith(text: rows[r][c]);
      }
    }
    final id = _int(op['after'], 0);
    final at = id == 0 ? -1 : items.indexWhere((i) => i.id == id);
    if (id != 0 && at < 0) return 'item $id does not exist';
    items.insert(
      at + 1,
      EditItem.table(table)
        ..changed = true
        ..added = true,
    );
    return null;
  }
}
