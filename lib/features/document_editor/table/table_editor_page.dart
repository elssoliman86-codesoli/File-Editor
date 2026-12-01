import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import 'table_model.dart';
import 'table_view.dart';

enum _Scope { cell, row, column, all }

/// Result of [TableEditorPage]: the new table JSON, or [removed].
class TableEditResult {
  const TableEditResult.saved(this.json) : removed = false;
  const TableEditResult.removed() : json = null, removed = true;
  final String? json;
  final bool removed;
}

/// Full-screen table editor: type in cells, add/remove rows and columns,
/// colour cells, align text and use formulas for invoices.
class TableEditorPage extends StatefulWidget {
  const TableEditorPage({required this.initial, super.key});

  final TableData initial;

  @override
  State<TableEditorPage> createState() => _TableEditorPageState();
}

class _TableEditorPageState extends State<TableEditorPage> {
  late final TableData _table = widget.initial.copy();
  final Map<String, TextEditingController> _controllers = {};
  int _row = 0;
  int _column = 0;
  _Scope _scope = _Scope.cell;

  static const _fills = <String?>[
    null,
    '#FFF59D',
    '#C8E6C9',
    '#BBDEFB',
    '#FFCDD2',
    '#E0E0E0',
    '#FFE0B2',
    '#E1BEE7',
    '#1E3A8A',
    '#37474F',
  ];
  static const _inks = <String?>[
    null,
    '#FFFFFF',
    '#C62828',
    '#1565C0',
    '#2E7D32',
    '#6A1B9A',
  ];

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(int r, int c) =>
      _controllers.putIfAbsent(
        '$r:$c',
        () => TextEditingController(text: _table.rows[r][c].text),
      );

  void _resetControllers() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _controllers.clear();
  }

  List<(int, int)> _targets() {
    final result = <(int, int)>[];
    for (var r = 0; r < _table.rowCount; r++) {
      for (var c = 0; c < _table.columnCount; c++) {
        final hit = switch (_scope) {
          _Scope.cell => r == _row && c == _column,
          _Scope.row => r == _row,
          _Scope.column => c == _column,
          _Scope.all => true,
        };
        if (hit) result.add((r, c));
      }
    }
    return result;
  }

  void _restyle(TableCellData Function(TableCellData cell) change) {
    setState(() {
      for (final (r, c) in _targets()) {
        _table.rows[r][c] = change(_table.rows[r][c]);
      }
    });
  }

  void _structural(void Function() change) {
    _syncTexts();
    setState(() {
      change();
      _row = _row.clamp(0, _table.rowCount - 1);
      _column = _column.clamp(0, _table.columnCount - 1);
      _resetControllers();
    });
  }

  void _syncTexts() {
    _controllers.forEach((key, controller) {
      final parts = key.split(':');
      final r = int.parse(parts[0]);
      final c = int.parse(parts[1]);
      if (r < _table.rowCount && c < _table.columnCount) {
        _table.rows[r][c] = _table.rows[r][c].copyWith(text: controller.text);
      }
    });
  }

  void _addRow() => _structural(() {
    _table.rows.insert(_row + 1, [
      for (var c = 0; c < _table.columnCount; c++) const TableCellData(),
    ]);
    _row += 1;
  });

  void _deleteRow() {
    if (_table.rowCount <= 1) return;
    _structural(() => _table.rows.removeAt(_row));
  }

  void _addColumn() => _structural(() {
    for (var r = 0; r < _table.rowCount; r++) {
      final template = _table.rows[r][_column];
      _table.rows[r].insert(
        _column + 1,
        TableCellData(
          background: template.background,
          foreground: template.foreground,
          bold: template.bold && _table.header && r == 0,
          align: template.align,
        ),
      );
    }
    _column += 1;
  });

  void _deleteColumn() {
    if (_table.columnCount <= 1) return;
    _structural(() {
      for (final row in _table.rows) {
        row.removeAt(_column);
      }
    });
  }

  void _sumAbove() {
    final first = _table.header ? 1 : 0;
    if (_row <= first) return;
    final letter = columnLabel(_column);
    _syncTexts();
    setState(() {
      _table.rows[_row][_column] = _table.rows[_row][_column].copyWith(
        text: '=SUM($letter${first + 1}:$letter$_row)',
        bold: true,
      );
      _controllers.remove('$_row:$_column')?.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final columnWidth = ((width - 24) / _table.columnCount).clamp(112.0, 220.0);
    final selected = _table.rows[_row][_column];
    final preview = selected.isFormula
        ? FormulaEvaluator(_table).display(_row, _column)
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('tableEdit')),
        actions: [
          IconButton(
            tooltip: l10n.t('tableDelete'),
            onPressed: () =>
                Navigator.pop(context, const TableEditResult.removed()),
            icon: const Icon(Icons.delete_outline_rounded),
          ),
          IconButton(
            tooltip: l10n.t('done'),
            onPressed: () {
              _syncTexts();
              Navigator.pop(context, TableEditResult.saved(_table.toJson()));
            },
            icon: const Icon(Icons.check_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: scheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    preview == null
                        ? l10n.t('tableHint')
                        : '${selected.text}  →  $preview',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Directionality(
                  textDirection: _table.rtl
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  child: Table(
                    defaultColumnWidth: FixedColumnWidth(columnWidth),
                    border: TableBorder.all(
                      color: const Color(0xFF9AA4B5),
                      width: .8,
                    ),
                    children: [
                      for (var r = 0; r < _table.rowCount; r++)
                        TableRow(
                          children: [
                            for (var c = 0; c < _table.columnCount; c++)
                              _cell(r, c, scheme),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          _toolbar(l10n, scheme),
        ],
      ),
    );
  }

  Widget _cell(int r, int c, ColorScheme scheme) {
    final cell = _table.rows[r][c];
    final isSelected = r == _row && c == _column;
    return Container(
      key: ValueKey('cell-$r-$c'),
      decoration: BoxDecoration(
        color: colorFromHex(cell.background) ?? Colors.white,
        border: isSelected ? Border.all(color: scheme.primary, width: 2) : null,
      ),
      constraints: const BoxConstraints(minHeight: 44),
      child: Focus(
        onFocusChange: (has) {
          if (has && (_row != r || _column != c)) {
            setState(() {
              _row = r;
              _column = c;
            });
          }
        },
        child: TextField(
          controller: _controllerFor(r, c),
          maxLines: null,
          textAlign: TableView.alignOf(cell.align),
          cursorColor: scheme.primary,
          onTap: () {
            if (_row != r || _column != c) {
              setState(() {
                _row = r;
                _column = c;
              });
            }
          },
          onChanged: (value) {
            _table.rows[r][c] = _table.rows[r][c].copyWith(text: value);
          },
          style: TextStyle(
            fontFamily: 'NotoNaskhArabic',
            fontSize: 15,
            fontWeight: cell.bold ? FontWeight.w800 : null,
            color: colorFromHex(cell.foreground) ?? Colors.black87,
          ),
          decoration: const InputDecoration(
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          ),
        ),
      ),
    );
  }

  Widget _toolbar(AppLocalizations l10n, ColorScheme scheme) {
    Widget action(IconData icon, String key, VoidCallback? onTap) =>
        IconButton(tooltip: l10n.t(key), onPressed: onTap, icon: Icon(icon));
    Widget swatch(String? hex, void Function(String?) onPick) {
      final color = colorFromHex(hex);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: InkResponse(
          onTap: () => onPick(hex),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color ?? Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: scheme.outline),
            ),
            child: color == null
                ? const Icon(
                    Icons.block_rounded,
                    size: 16,
                    color: Colors.black45,
                  )
                : null,
          ),
        ),
      );
    }

    return Material(
      elevation: 12,
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final scope in _Scope.values)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 3,
                        vertical: 6,
                      ),
                      child: ChoiceChip(
                        label: Text(l10n.t('scope${scope.name}')),
                        selected: _scope == scope,
                        onSelected: (_) => setState(() => _scope = scope),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: 50,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                children: [
                  action(Icons.playlist_add_rounded, 'tableRowAdd', _addRow),
                  action(
                    Icons.playlist_remove_rounded,
                    'tableRowDelete',
                    _table.rowCount > 1 ? _deleteRow : null,
                  ),
                  action(Icons.add_road_rounded, 'tableColAdd', _addColumn),
                  action(
                    Icons.remove_road_rounded,
                    'tableColDelete',
                    _table.columnCount > 1 ? _deleteColumn : null,
                  ),
                  action(
                    Icons.functions_rounded,
                    'tableSum',
                    _row > (_table.header ? 1 : 0) ? _sumAbove : null,
                  ),
                  action(
                    Icons.format_bold_rounded,
                    'tableBold',
                    () => _restyle(
                      (cell) =>
                          cell.copyWith(bold: !_table.rows[_row][_column].bold),
                    ),
                  ),
                  action(
                    Icons.format_align_left_rounded,
                    'tableAlignLeft',
                    () =>
                        _restyle((cell) => cell.copyWith(align: () => 'left')),
                  ),
                  action(
                    Icons.format_align_center_rounded,
                    'tableAlignCenter',
                    () => _restyle(
                      (cell) => cell.copyWith(align: () => 'center'),
                    ),
                  ),
                  action(
                    Icons.format_align_right_rounded,
                    'tableAlignRight',
                    () =>
                        _restyle((cell) => cell.copyWith(align: () => 'right')),
                  ),
                  action(
                    _table.header
                        ? Icons.table_rows_rounded
                        : Icons.table_rows_outlined,
                    'tableHeader',
                    () => setState(() => _table.header = !_table.header),
                  ),
                  action(
                    Icons.swap_horiz_rounded,
                    'tableDirection',
                    () => setState(() => _table.rtl = !_table.rtl),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.format_color_fill_rounded, size: 20),
                  ),
                  for (final hex in _fills)
                    swatch(
                      hex,
                      (value) => _restyle(
                        (cell) => cell.copyWith(background: () => value),
                      ),
                    ),
                  const SizedBox(width: 12),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.format_color_text_rounded, size: 20),
                  ),
                  for (final hex in _inks)
                    swatch(
                      hex,
                      (value) => _restyle(
                        (cell) => cell.copyWith(foreground: () => value),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}
