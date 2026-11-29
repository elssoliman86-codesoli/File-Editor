import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/document_editor/table/table_model.dart';
import 'package:midad/features/document_editor/table/table_templates.dart';
import 'package:midad/features/pdf_editor/pdf_marks.dart';
import 'package:flutter/material.dart';

void main() {
  group('table formulas', () {
    test('invoice rows multiply, sum and add tax', () {
      final table = WordBlocks.invoiceTable(false, items: 3);
      table.rows[1][2] = const TableCellData(text: '2');
      table.rows[1][3] = const TableCellData(text: '10');
      table.rows[2][2] = const TableCellData(text: '1');
      table.rows[2][3] = const TableCellData(text: '5');
      final calculated = table.recalculated();
      expect(calculated.rows[1][4].shown, '20');
      expect(calculated.rows[2][4].shown, '5');
      // The unfilled third row counts as zero, not as an error.
      expect(calculated.rows[3][4].shown, '0');
      expect(calculated.rows[4][4].shown, '25'); // subtotal
      expect(calculated.rows[5][4].shown, '3.50'); // 14% tax
      expect(calculated.rows[6][4].shown, '28.50'); // total
    });

    test('table JSON round trips with colours and alignment', () {
      final table = TableData.blank(2, 2, rtl: true);
      table.rows[1][0] = const TableCellData(
        text: 'x',
        background: '#FFF59D',
        bold: true,
        align: 'center',
      );
      final parsed = TableData.tryParse(table.toJson())!;
      expect(parsed.rows[1][0].background, '#FFF59D');
      expect(parsed.rows[1][0].align, 'center');
      expect(parsed.rows[1][0].bold, isTrue);
      expect(parsed.header, isTrue);
    });

    test('a circular formula is an error, not a crash', () {
      final table = TableData(
        rows: [
          [const TableCellData(text: '=B1'), const TableCellData(text: '=A1')],
        ],
      );
      expect(table.recalculated().rows[0][0].shown, FormulaEvaluator.error);
    });
  });

  group('pdf marks', () {
    test('centred text uses a fixed box width', () {
      final mark = TextMark(
        position: const Offset(0.06, 0.2),
        text: 'Hello',
        color: Colors.black,
        size: 0.03,
        width: 0.88,
        align: 'center',
      );
      expect(mark.bounds.width, closeTo(0.88, 1e-6));
    });

    test('inserting pages shifts the marks that follow', () {
      final store = PdfMarkStore();
      final mark = ShapeMark(
        kind: ShapeKind.whiteout,
        from: Offset.zero,
        to: const Offset(.1, .1),
        color: Colors.white,
        width: .01,
      );
      store.commit(1, [mark]);
      store.commit(3, [mark]);
      store.insertPages(2, 2);
      expect(store.marksFor(1), isNotEmpty);
      expect(store.marksFor(3), isEmpty);
      expect(store.marksFor(5), isNotEmpty);
      expect(store.canUndo, isFalse);
    });
  });
}
