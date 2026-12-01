import 'dart:convert';

import 'package:flutter/material.dart';

/// Embed key shared with the DOCX engine.
const kTableEmbed = 'midad-table';
const kPageBreakEmbed = 'midad-pagebreak';

Color? colorFromHex(String? hex) {
  if (hex == null) return null;
  final text = hex.replaceFirst('#', '');
  final value = int.tryParse(text.length == 6 ? 'FF$text' : text, radix: 16);
  return value == null ? null : Color(value);
}

String hexFromColor(Color color) {
  final rgb = color.toARGB32() & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// One table cell. [text] is what the user typed (it may be a formula that
/// starts with `=`); [value] is the computed text of a formula.
class TableCellData {
  const TableCellData({
    this.text = '',
    this.value,
    this.background,
    this.foreground,
    this.bold = false,
    this.align,
  });

  final String text;
  final String? value;
  final String? background;
  final String? foreground;
  final bool bold;

  /// `left`, `center`, `right` (visual sides) or null for the default.
  final String? align;

  bool get isFormula => text.trimLeft().startsWith('=');
  String get shown => isFormula ? (value ?? '') : text;

  TableCellData copyWith({
    String? text,
    String? Function()? background,
    String? Function()? foreground,
    bool? bold,
    String? Function()? align,
  }) => TableCellData(
    text: text ?? this.text,
    value: value,
    background: background == null ? this.background : background(),
    foreground: foreground == null ? this.foreground : foreground(),
    bold: bold ?? this.bold,
    align: align == null ? this.align : align(),
  );

  Map<String, dynamic> toJson() => {
    't': text,
    if (isFormula && value != null) 'v': value,
    if (background != null) 'bg': background,
    if (foreground != null) 'c': foreground,
    if (bold) 'b': true,
    if (align != null) 'a': align,
  };

  factory TableCellData.fromJson(Map<dynamic, dynamic> json) => TableCellData(
    text: (json['t'] ?? '').toString(),
    value: json['v']?.toString(),
    background: json['bg']?.toString(),
    foreground: json['c']?.toString(),
    bold: json['b'] == true,
    align: json['a']?.toString(),
  );
}

/// A table as stored in the document (`midad-table` embed, JSON text).
class TableData {
  TableData({required this.rows, this.rtl = true, this.header = true});

  final List<List<TableCellData>> rows;
  bool rtl;
  bool header;

  int get rowCount => rows.length;
  int get columnCount => rows.isEmpty ? 0 : rows.first.length;

  factory TableData.blank(
    int rows,
    int columns, {
    bool rtl = true,
    bool header = true,
    String headerColor = '#1E3A8A',
  }) {
    return TableData(
      rtl: rtl,
      header: header,
      rows: [
        for (var r = 0; r < rows; r++)
          [
            for (var c = 0; c < columns; c++)
              header && r == 0
                  ? TableCellData(
                      background: headerColor,
                      foreground: '#FFFFFF',
                      bold: true,
                      align: 'center',
                    )
                  : const TableCellData(),
          ],
      ],
    );
  }

  static TableData? tryParse(String source) {
    try {
      final map = jsonDecode(source) as Map;
      final rows = <List<TableCellData>>[
        for (final row in (map['rows'] as List))
          [
            for (final cell in (row as List))
              TableCellData.fromJson(cell as Map),
          ],
      ];
      if (rows.isEmpty) return null;
      final columns = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
      for (final row in rows) {
        while (row.length < columns) {
          row.add(const TableCellData());
        }
      }
      return TableData(
        rows: rows,
        rtl: map['rtl'] != false,
        header: map['header'] == true,
      );
    } on Object {
      return null;
    }
  }

  TableData copy() => TableData(
    rows: [
      for (final row in rows) [for (final cell in row) cell],
    ],
    rtl: rtl,
    header: header,
  );

  /// Evaluates every formula and returns the JSON stored in the document.
  String toJson() {
    final calculated = recalculated();
    return jsonEncode({
      'v': 1,
      'rtl': calculated.rtl,
      'header': calculated.header,
      'rows': [
        for (final row in calculated.rows) [for (final c in row) c.toJson()],
      ],
    });
  }

  /// A copy whose formula cells carry their computed value.
  TableData recalculated() {
    final evaluator = FormulaEvaluator(this);
    return TableData(
      rtl: rtl,
      header: header,
      rows: [
        for (var r = 0; r < rows.length; r++)
          [
            for (var c = 0; c < rows[r].length; c++)
              rows[r][c].isFormula
                  ? TableCellData(
                      text: rows[r][c].text,
                      value: evaluator.display(r, c),
                      background: rows[r][c].background,
                      foreground: rows[r][c].foreground,
                      bold: rows[r][c].bold,
                      align: rows[r][c].align,
                    )
                  : rows[r][c],
          ],
      ],
    );
  }
}

/// Spreadsheet-style formulas for invoices: `=B2*C2`, `=SUM(E2:E6)`,
/// `=E7*0.14`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, parentheses and `+ - * /`.
class FormulaEvaluator {
  FormulaEvaluator(this.table);

  final TableData table;
  final Map<String, double?> _cache = {};
  final Set<String> _active = {};

  static const error = '#خطأ';

  /// Text shown for a formula cell, or an error marker.
  String display(int row, int column) {
    final value = valueAt(row, column);
    return value == null ? error : _format(value);
  }

  bool isBlank(int row, int column) {
    if (row < 0 ||
        row >= table.rowCount ||
        column < 0 ||
        column >= table.columnCount) {
      return true;
    }
    final cell = table.rows[row][column];
    return !cell.isFormula && cell.text.trim().isEmpty;
  }

  double? valueAt(int row, int column) {
    if (row < 0 ||
        row >= table.rowCount ||
        column < 0 ||
        column >= table.columnCount) {
      return null;
    }
    final key = '$row:$column';
    if (_cache.containsKey(key)) return _cache[key];
    if (!_active.add(key)) return null; // circular reference
    double? result;
    final cell = table.rows[row][column];
    if (cell.isFormula) {
      try {
        result = _Parser(cell.text.trimLeft().substring(1), this).parse();
      } on FormatException {
        result = null;
      }
    } else {
      // An empty cell counts as zero so unfilled invoice rows show 0.
      result = cell.text.trim().isEmpty ? 0.0 : parseNumber(cell.text);
    }
    _active.remove(key);
    return _cache[key] = result;
  }

  static double? parseNumber(String text) {
    var t = text.trim();
    if (t.isEmpty) return null;
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    final buffer = StringBuffer();
    for (final rune in t.runes) {
      final ch = String.fromCharCode(rune);
      final index = arabic.indexOf(ch);
      if (index >= 0) {
        buffer.write(index);
      } else if (ch == '٫') {
        buffer.write('.');
      } else if (ch == ',' || ch == '،' || ch == '٬' || ch == ' ') {
        continue;
      } else {
        buffer.write(ch);
      }
    }
    t = buffer.toString().replaceAll(RegExp(r'[^\d.\-+eE]'), '');
    return double.tryParse(t);
  }

  static String _format(double value) {
    if (value.isNaN || value.isInfinite) return error;
    final rounded = (value * 100).round() / 100;
    return rounded == rounded.roundToDouble()
        ? rounded.toStringAsFixed(0)
        : rounded.toStringAsFixed(2);
  }
}

class _Parser {
  _Parser(this._source, this._sheet);

  final String _source;
  final FormulaEvaluator _sheet;
  int _i = 0;

  double? parse() {
    final value = _expression();
    _skip();
    if (_i != _source.length) throw const FormatException('trailing input');
    return value;
  }

  void _skip() {
    while (_i < _source.length && _source[_i] == ' ') {
      _i++;
    }
  }

  bool _eat(String ch) {
    _skip();
    if (_i < _source.length && _source[_i] == ch) {
      _i++;
      return true;
    }
    return false;
  }

  double? _expression() {
    var left = _term();
    while (true) {
      if (_eat('+')) {
        final right = _term();
        left = (left == null || right == null) ? null : left + right;
      } else if (_eat('-')) {
        final right = _term();
        left = (left == null || right == null) ? null : left - right;
      } else {
        return left;
      }
    }
  }

  double? _term() {
    var left = _factor();
    while (true) {
      if (_eat('*') || _eat('×')) {
        final right = _factor();
        left = (left == null || right == null) ? null : left * right;
      } else if (_eat('/') || _eat('÷')) {
        final right = _factor();
        left = (left == null || right == null || right == 0)
            ? null
            : left / right;
      } else {
        return left;
      }
    }
  }

  double? _factor() {
    if (_eat('-')) {
      final v = _factor();
      return v == null ? null : -v;
    }
    if (_eat('+')) return _factor();
    if (_eat('(')) {
      final v = _expression();
      if (!_eat(')')) throw const FormatException('missing )');
      return v;
    }
    _skip();
    final start = _i;
    while (_i < _source.length && RegExp(r'[0-9.]').hasMatch(_source[_i])) {
      _i++;
    }
    if (_i > start) {
      final v = double.tryParse(_source.substring(start, _i));
      if (v == null) throw const FormatException('bad number');
      if (_eat('%')) return v / 100;
      return v;
    }
    final name = _identifier();
    if (name == null) throw const FormatException('unexpected token');
    if (_eat('(')) return _function(name.toUpperCase());
    // Cell reference, e.g. B2 (letters then digits were read together).
    final ref = _parseRef(name);
    if (ref == null) throw const FormatException('bad reference');
    return _sheet.valueAt(ref.$1, ref.$2);
  }

  String? _identifier() {
    _skip();
    final start = _i;
    while (_i < _source.length &&
        RegExp(r'[A-Za-z0-9_]').hasMatch(_source[_i])) {
      _i++;
    }
    return _i > start ? _source.substring(start, _i) : null;
  }

  (int, int)? _parseRef(String text) {
    final match = RegExp(r'^([A-Za-z]+)(\d+)$').firstMatch(text);
    if (match == null) return null;
    var column = 0;
    for (final unit in match.group(1)!.toUpperCase().codeUnits) {
      column = column * 26 + (unit - 64);
    }
    final row = int.parse(match.group(2)!);
    return (row - 1, column - 1);
  }

  double? _function(String name) {
    final values = <double>[];
    var failed = false;
    if (!_eat(')')) {
      do {
        _skip();
        final save = _i;
        final id = _identifier();
        final first = id == null ? null : _parseRef(id);
        if (first != null && _eat(':')) {
          final second = _parseRef(_identifier() ?? '');
          if (second == null) throw const FormatException('bad range');
          for (var r = first.$1; r <= second.$1; r++) {
            for (var c = first.$2; c <= second.$2; c++) {
              if (_sheet.isBlank(r, c)) continue;
              final v = _sheet.valueAt(r, c);
              if (v != null) values.add(v);
            }
          }
        } else {
          _i = save;
          final v = _expression();
          if (v == null) {
            failed = true;
          } else {
            values.add(v);
          }
        }
      } while (_eat(',') || _eat(';') || _eat('،'));
      if (!_eat(')')) throw const FormatException('missing )');
    }
    if (failed) return null;
    return switch (name) {
      'SUM' => values.fold<double>(0, (a, b) => a + b),
      'AVERAGE' || 'AVG' =>
        values.isEmpty ? null : values.reduce((a, b) => a + b) / values.length,
      'MIN' => values.isEmpty ? null : values.reduce((a, b) => a < b ? a : b),
      'MAX' => values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b),
      'COUNT' => values.length.toDouble(),
      'ROUND' => values.isEmpty ? null : values.first.roundToDouble(),
      _ => throw const FormatException('unknown function'),
    };
  }
}

/// Column letter(s) for a zero-based index: 0 → A, 26 → AA.
String columnLabel(int index) {
  var n = index;
  var label = '';
  do {
    label = String.fromCharCode(65 + n % 26) + label;
    n = n ~/ 26 - 1;
  } while (n >= 0);
  return label;
}
