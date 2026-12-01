import 'package:flutter/material.dart';

import 'table_model.dart';

/// Read-only rendering of a [TableData] (cell colours, bold, alignment).
class TableView extends StatelessWidget {
  const TableView({required this.data, this.fontSize = 15, super.key});

  final TableData data;
  final double fontSize;

  static TextAlign alignOf(String? align) => switch (align) {
    'center' => TextAlign.center,
    'left' => TextAlign.left,
    'right' => TextAlign.right,
    _ => TextAlign.start,
  };

  @override
  Widget build(BuildContext context) {
    final calculated = data.recalculated();
    return Directionality(
      textDirection: data.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Table(
        border: TableBorder.all(color: const Color(0xFF9AA4B5), width: .8),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final row in calculated.rows)
            TableRow(
              children: [
                for (final cell in row)
                  Container(
                    color: colorFromHex(cell.background) ?? Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                    constraints: const BoxConstraints(minHeight: 34),
                    child: Text(
                      cell.shown,
                      textAlign: alignOf(cell.align),
                      style: TextStyle(
                        fontFamily: 'NotoNaskhArabic',
                        fontSize: fontSize,
                        height: 1.4,
                        fontWeight: cell.bold ? FontWeight.w800 : null,
                        color: colorFromHex(cell.foreground) ?? Colors.black87,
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
