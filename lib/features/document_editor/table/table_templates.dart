import 'table_model.dart';

/// Ready-made tables and documents built from them (invoice, price list...).
///
/// Every function returns Quill delta operations so the same content is used
/// by the template page, the Insert tab and the DOCX writer.
class WordBlocks {
  const WordBlocks._();

  static const _navy = '#1E3A8A';
  static const _soft = '#E8EEFB';
  static const _gold = '#FFF3C4';

  static String _t(bool rtl, String ar, String en) => rtl ? ar : en;

  static Map<String, dynamic> embed(TableData table) => {
    'insert': {kTableEmbed: table.toJson()},
  };

  static Map<String, dynamic> _line(
    String text, {
    bool bold = false,
    int? size,
    String? color,
  }) => {
    'insert': text,
    if (bold || size != null || color != null)
      'attributes': {
        if (bold) 'bold': true,
        if (size != null) 'size': '$size',
        if (color != null) 'color': color,
      },
  };

  static List<Map<String, dynamic>> _para(
    String text, {
    bool bold = false,
    int? size,
    String? color,
    bool rtl = true,
    String? align,
    int? header,
  }) => [
    if (text.isNotEmpty) _line(text, bold: bold, size: size, color: color),
    {
      'insert': '\n',
      'attributes': {
        if (rtl) 'direction': 'rtl',
        if (align != null) 'align': align,
        if (header != null) 'header': header,
      },
    },
  ];

  /// A single coloured box (a 1×1 shaded table) containing [text].
  static TableData box({
    required bool rtl,
    String text = '',
    String background = '#FFF59D',
    String? foreground,
    bool bold = false,
    String align = 'center',
  }) => TableData(
    rtl: rtl,
    header: false,
    rows: [
      [
        TableCellData(
          text: text,
          background: background,
          foreground: foreground,
          bold: bold,
          align: align,
        ),
      ],
    ],
  );

  /// Items table: #, description, quantity, unit price, total (formulas).
  static TableData invoiceTable(bool rtl, {int items = 5, bool tax = true}) {
    final rows = items + 1;
    final table = TableData.blank(rows, 5, rtl: rtl, headerColor: _navy);
    final head = [
      '#',
      _t(rtl, 'الوصف', 'Description'),
      _t(rtl, 'الكمية', 'Qty'),
      _t(rtl, 'سعر الوحدة', 'Unit price'),
      _t(rtl, 'الإجمالي', 'Total'),
    ];
    for (var c = 0; c < 5; c++) {
      table.rows[0][c] = table.rows[0][c].copyWith(text: head[c]);
    }
    for (var r = 1; r < rows; r++) {
      table.rows[r][0] = TableCellData(text: '$r', align: 'center');
      table.rows[r][2] = const TableCellData(align: 'center');
      table.rows[r][3] = const TableCellData(align: 'center');
      table.rows[r][4] = TableCellData(
        text: '=C${r + 1}*D${r + 1}',
        background: _soft,
        align: 'center',
      );
    }
    final lastItem = rows;
    TableCellData label(String text, {String? bg}) =>
        TableCellData(text: text, bold: true, background: bg ?? _soft);
    TableCellData amount(String formula, {String? bg}) => TableCellData(
      text: formula,
      bold: true,
      background: bg ?? _soft,
      align: 'center',
    );
    List<TableCellData> total(String name, String formula, {String? bg}) => [
      const TableCellData(background: _soft),
      label(name, bg: bg),
      const TableCellData(background: _soft),
      const TableCellData(background: _soft),
      amount(formula, bg: bg),
    ];
    var next = rows + 1;
    table.rows.add(
      total(_t(rtl, 'الإجمالي الفرعي', 'Subtotal'), '=SUM(E2:E$lastItem)'),
    );
    if (tax) {
      table.rows.add(total(_t(rtl, 'الضريبة 14%', 'Tax 14%'), '=E$next*0.14'));
      next++;
      table.rows.add(
        total(
          _t(rtl, 'الإجمالي المستحق', 'Amount due'),
          '=E${next - 1}+E$next',
          bg: _gold,
        ),
      );
    }
    return table;
  }

  /// Price list: item, unit, price.
  static TableData priceTable(bool rtl, {int rows = 8}) {
    final table = TableData.blank(rows + 1, 3, rtl: rtl, headerColor: _navy);
    final head = [
      _t(rtl, 'الصنف', 'Item'),
      _t(rtl, 'الوحدة', 'Unit'),
      _t(rtl, 'السعر', 'Price'),
    ];
    for (var c = 0; c < 3; c++) {
      table.rows[0][c] = table.rows[0][c].copyWith(text: head[c]);
    }
    for (var r = 1; r <= rows; r++) {
      table.rows[r][1] = const TableCellData(align: 'center');
      table.rows[r][2] = const TableCellData(align: 'center');
      if (r.isEven) {
        for (var c = 0; c < 3; c++) {
          table.rows[r][c] = table.rows[r][c].copyWith(
            background: () => '#F3F6FC',
          );
        }
      }
    }
    return table;
  }

  /// Items list: #, item, quantity, notes.
  static TableData itemsTable(bool rtl, {int rows = 8}) {
    final table = TableData.blank(
      rows + 1,
      4,
      rtl: rtl,
      headerColor: '#0F766E',
    );
    final head = [
      '#',
      _t(rtl, 'الصنف', 'Item'),
      _t(rtl, 'الكمية', 'Qty'),
      _t(rtl, 'ملاحظات', 'Notes'),
    ];
    for (var c = 0; c < 4; c++) {
      table.rows[0][c] = table.rows[0][c].copyWith(text: head[c]);
    }
    for (var r = 1; r <= rows; r++) {
      table.rows[r][0] = TableCellData(text: '$r', align: 'center');
      table.rows[r][2] = const TableCellData(align: 'center');
    }
    return table;
  }

  /// Plain grid of [rows]×[columns] with a coloured header row.
  static TableData grid(bool rtl, int rows, int columns) =>
      TableData.blank(rows, columns, rtl: rtl);

  // --- Whole documents --------------------------------------------------

  static List<Map<String, dynamic>> invoiceDocument(bool rtl) => [
    ..._para(
      _t(rtl, 'فاتورة', 'Invoice'),
      bold: true,
      size: 28,
      color: _navy,
      rtl: rtl,
      align: 'center',
    ),
    ..._para(
      _t(rtl, 'رقم الفاتورة: INV-0001', 'Invoice no: INV-0001'),
      rtl: rtl,
    ),
    ..._para(
      _t(rtl, 'تاريخ الإصدار: [التاريخ]', 'Issue date: [date]'),
      rtl: rtl,
    ),
    ..._para(''),
    ..._para(
      _t(rtl, 'بيانات المورد', 'Supplier'),
      bold: true,
      size: 18,
      rtl: rtl,
    ),
    ..._para(
      _t(
        rtl,
        'الاسم: [اسم النشاط]  |  العنوان: [العنوان]  |  الرقم الضريبي: [الرقم]',
        'Name: [business]  |  Address: [address]  |  Tax ID: [id]',
      ),
      rtl: rtl,
    ),
    ..._para(
      _t(rtl, 'بيانات العميل', 'Bill to'),
      bold: true,
      size: 18,
      rtl: rtl,
    ),
    ..._para(
      _t(
        rtl,
        'الاسم: [اسم العميل]  |  العنوان: [العنوان]',
        'Name: [customer]  |  Address: [address]',
      ),
      rtl: rtl,
    ),
    ..._para(''),
    embed(invoiceTable(rtl)),
    ..._para(''),
    ..._para(
      _t(
        rtl,
        'طريقة الدفع: [تحويل بنكي / نقدي]',
        'Payment: [bank transfer / cash]',
      ),
      rtl: rtl,
    ),
    ..._para(
      _t(rtl, 'شكراً لتعاملكم معنا.', 'Thank you for your business.'),
      rtl: rtl,
      align: 'center',
    ),
  ];

  static List<Map<String, dynamic>> priceListDocument(bool rtl) => [
    ..._para(
      _t(rtl, 'قائمة الأسعار', 'Price list'),
      bold: true,
      size: 28,
      color: _navy,
      rtl: rtl,
      align: 'center',
    ),
    ..._para(
      _t(rtl, 'سارية من: [التاريخ]', 'Valid from: [date]'),
      rtl: rtl,
      align: 'center',
    ),
    ..._para(''),
    embed(priceTable(rtl)),
    ..._para(''),
    ..._para(
      _t(
        rtl,
        'الأسعار شاملة / غير شاملة الضريبة.',
        'Prices include / exclude tax.',
      ),
      rtl: rtl,
    ),
  ];

  static List<Map<String, dynamic>> itemsListDocument(bool rtl) => [
    ..._para(
      _t(rtl, 'قائمة الأصناف', 'Items list'),
      bold: true,
      size: 28,
      color: _navy,
      rtl: rtl,
      align: 'center',
    ),
    ..._para(''),
    embed(itemsTable(rtl)),
    ..._para(''),
  ];

  static List<Map<String, dynamic>> quotationDocument(bool rtl) => [
    ..._para(
      _t(rtl, 'عرض سعر', 'Quotation'),
      bold: true,
      size: 28,
      color: _navy,
      rtl: rtl,
      align: 'center',
    ),
    ..._para(
      _t(
        rtl,
        'رقم العرض: Q-0001  |  صالح حتى: [التاريخ]',
        'Quote no: Q-0001  |  Valid until: [date]',
      ),
      rtl: rtl,
    ),
    ..._para(
      _t(rtl, 'السادة / [اسم العميل] المحترمين', 'To: [customer]'),
      bold: true,
      rtl: rtl,
    ),
    ..._para(
      _t(
        rtl,
        'نتشرف بتقديم عرض السعر التالي:',
        'We are pleased to offer the following:',
      ),
      rtl: rtl,
    ),
    ..._para(''),
    embed(invoiceTable(rtl, items: 6)),
    ..._para(''),
    ..._para(
      _t(
        rtl,
        'الشروط: [مدة التوريد، طريقة الدفع، الضمان]',
        'Terms: [delivery, payment, warranty]',
      ),
      rtl: rtl,
    ),
  ];
}
