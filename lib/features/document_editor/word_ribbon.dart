import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';

import '../../l10n/app_localizations.dart';
import 'table/table_embed.dart';
import 'table/table_model.dart';
import 'table/table_templates.dart';

/// Word-style tabbed ribbon (Home / Insert / Layout) driving a
/// [QuillController]. It replaces the stock Quill toolbar, whose long single
/// row hid most tools off-screen.
class WordRibbon extends StatefulWidget {
  const WordRibbon({
    required this.controller,
    required this.rtl,
    required this.onInsertImage,
    this.baseSize = 18,
    super.key,
  });

  /// Size of text that has no explicit size (shown in the size control).
  final double baseSize;
  final QuillController controller;
  final bool rtl;
  final VoidCallback onInsertImage;

  @override
  State<WordRibbon> createState() => _WordRibbonState();
}

class _WordRibbonState extends State<WordRibbon> {
  int _tab = 0;

  static const _palette = <String>[
    '#000000',
    '#424242',
    '#C62828',
    '#E65100',
    '#F9A825',
    '#2E7D32',
    '#00838F',
    '#1565C0',
    '#1E3A8A',
    '#6A1B9A',
    '#AD1457',
    '#FFFFFF',
  ];
  static const _marker = <String>[
    '#FFF59D',
    '#C8E6C9',
    '#BBDEFB',
    '#FFCDD2',
    '#E1BEE7',
    '#FFE0B2',
    '#B2EBF2',
    '#E0E0E0',
  ];
  static const _sizes = <int>[10, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48];

  QuillController get _c => widget.controller;

  Map<String, Attribute<dynamic>> get _style =>
      _c.getSelectionStyle().attributes;

  bool _on(Attribute<dynamic> attribute) => _style.containsKey(attribute.key);

  void _toggle(Attribute<dynamic> attribute) => _c.formatSelection(
    _on(attribute) ? Attribute.clone(attribute, null) : attribute,
  );

  void _setAlign(String? value) =>
      _c.formatSelection(Attribute.fromKeyValue('align', value));

  void _toggleList(Attribute<dynamic> list) {
    final current = _style['list']?.value;
    _c.formatSelection(
      current == list.value ? Attribute.clone(Attribute.ul, null) : list,
    );
  }

  void _insertEmbed(Embeddable embed) {
    final selection = _c.selection;
    final index = selection.isValid ? selection.extentOffset : 0;
    _c
      ..replaceText(index, 0, embed, null)
      ..updateSelection(
        TextSelection.collapsed(offset: index + 1),
        ChangeSource.local,
      );
  }

  void _insertTable(TableData table) =>
      _insertEmbed(TableBlockEmbed(table.toJson()));

  /// Inserts a whole block (invoice, price list...) at the end of the page.
  void _insertOps(List<Map<String, dynamic>> ops) {
    final end = _c.document.length - 1;
    final needsBreak = end > 0 && _c.document.getPlainText(end - 1, 1) != '\n';
    final delta = Delta()..retain(end);
    if (needsBreak) delta.insert('\n');
    for (final op in ops) {
      final insert = op['insert'];
      final attributes = op['attributes'] == null
          ? null
          : Map<String, dynamic>.from(op['attributes'] as Map);
      delta.insert(insert, attributes);
    }
    _c.compose(delta, TextSelection.collapsed(offset: end), ChangeSource.local);
  }

  Future<void> _pickColor({
    required String title,
    required List<String> colors,
    required void Function(String?) onPick,
  }) async {
    final l10n = context.l10n;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(sheet).textTheme.titleMedium),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  InkResponse(
                    onTap: () {
                      Navigator.pop(sheet);
                      onPick(null);
                    },
                    child: CircleAvatar(
                      radius: 20,
                      backgroundColor: Colors.white,
                      child: Tooltip(
                        message: l10n.t('noColor'),
                        child: const Icon(
                          Icons.block_rounded,
                          color: Colors.black54,
                        ),
                      ),
                    ),
                  ),
                  for (final hex in colors)
                    InkResponse(
                      onTap: () {
                        Navigator.pop(sheet);
                        onPick(hex);
                      },
                      child: CircleAvatar(
                        radius: 20,
                        backgroundColor: colorFromHex(hex),
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black26),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  double get _currentSize {
    final value = _style['size']?.value;
    return double.tryParse('$value') ?? widget.baseSize;
  }

  void _applySize(int size, {bool whole = false}) {
    final attribute = Attribute.fromKeyValue('size', '$size');
    if (whole) {
      final length = _c.document.length - 1;
      if (length > 0) _c.formatText(0, length, attribute);
    } else {
      _c.formatSelection(attribute);
    }
  }

  /// One step on the size ladder, from the size at the cursor.
  void _stepSize(int delta) {
    final current = _currentSize;
    final next = delta > 0
        ? _sizes.firstWhere((s) => s > current, orElse: () => _sizes.last)
        : _sizes.lastWhere((s) => s < current, orElse: () => _sizes.first);
    _applySize(next);
  }

  Future<void> _pickSize() async {
    final l10n = context.l10n;
    final collapsed = _c.selection.isCollapsed;
    final chosen = await showModalBottomSheet<(int, bool)>(
      context: context,
      showDragHandle: true,
      builder: (sheet) {
        var whole = false;
        return StatefulBuilder(
          builder: (sheet, setSheet) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.t('fontSize'),
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    collapsed && !whole
                        ? l10n.t('sizeNoSelection')
                        : l10n.t('sizeOfSelection'),
                    style: Theme.of(sheet).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final size in _sizes)
                        ActionChip(
                          key: ValueKey('size-$size'),
                          label: Text('$size'),
                          onPressed: () => Navigator.pop(sheet, (size, whole)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    key: const ValueKey('size-whole'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: whole,
                    onChanged: (v) => setSheet(() => whole = v ?? false),
                    title: Text(l10n.t('sizeWholeDocument')),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (chosen != null) _applySize(chosen.$1, whole: chosen.$2);
  }

  Future<void> _pickHeading() async {
    final l10n = context.l10n;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final level in const [0, 1, 2, 3])
              ListTile(
                title: Text(
                  level == 0
                      ? l10n.t('normalText')
                      : '${l10n.t('heading')} $level',
                  style: TextStyle(
                    fontWeight: level == 0 ? FontWeight.w400 : FontWeight.w800,
                    fontSize: switch (level) {
                      1 => 24.0,
                      2 => 20.0,
                      3 => 17.0,
                      _ => 15.0,
                    },
                  ),
                ),
                onTap: () => Navigator.pop(sheet, level),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    _c.formatSelection(switch (chosen) {
      1 => Attribute.h1,
      2 => Attribute.h2,
      3 => Attribute.h3,
      _ => Attribute.clone(Attribute.h1, null),
    });
  }

  Future<void> _tableDialog() async {
    final l10n = context.l10n;
    var rows = 4;
    var columns = 3;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(l10n.t('insertTable')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _stepper(l10n.t('rows'), rows, (v) => setLocal(() => rows = v)),
              _stepper(
                l10n.t('columns'),
                columns,
                (v) => setLocal(() => columns = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.t('insert')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) _insertTable(WordBlocks.grid(widget.rtl, rows, columns));
  }

  Widget _stepper(String label, int value, void Function(int) onChanged) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        onPressed: value > 1 ? () => onChanged(value - 1) : null,
        icon: const Icon(Icons.remove_circle_outline_rounded),
      ),
      SizedBox(width: 28, child: Center(child: Text('$value'))),
      IconButton(
        onPressed: value < 12 ? () => onChanged(value + 1) : null,
        icon: const Icon(Icons.add_circle_outline_rounded),
      ),
    ],
  );

  Widget _sizeControl(AppLocalizations l10n, ColorScheme scheme) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
    decoration: BoxDecoration(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(22),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('size-down'),
          tooltip: l10n.t('smallerText'),
          visualDensity: VisualDensity.compact,
          onPressed: () => _stepSize(-1),
          icon: const Icon(Icons.text_decrease_rounded, size: 20),
        ),
        InkWell(
          key: const ValueKey('size-pick'),
          borderRadius: BorderRadius.circular(8),
          onTap: _pickSize,
          child: Tooltip(
            message: l10n.t('fontSize'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Text(
                _currentSize.round().toString(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('size-up'),
          tooltip: l10n.t('largerText'),
          visualDensity: VisualDensity.compact,
          onPressed: () => _stepSize(1),
          icon: const Icon(Icons.text_increase_rounded, size: 20),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final style = _style;
        final align = style['align']?.value;
        final list = style['list']?.value;
        Widget tool(
          IconData icon,
          String key,
          VoidCallback? onTap, {
          bool active = false,
        }) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.5, vertical: 4),
          child: IconButton(
            tooltip: l10n.t(key),
            onPressed: onTap,
            style: IconButton.styleFrom(
              backgroundColor: active ? scheme.primaryContainer : null,
              foregroundColor: active ? scheme.onPrimaryContainer : null,
              minimumSize: const Size(42, 42),
            ),
            icon: Icon(icon, size: 22),
          ),
        );
        Widget gap() => SizedBox(
          width: 10,
          child: VerticalDivider(
            width: 10,
            indent: 10,
            endIndent: 10,
            color: scheme.outlineVariant,
          ),
        );

        final home = <Widget>[
          tool(Icons.undo_rounded, 'undo', _c.hasUndo ? _c.undo : null),
          tool(Icons.redo_rounded, 'redo', _c.hasRedo ? _c.redo : null),
          gap(),
          tool(
            Icons.format_bold_rounded,
            'bold',
            () => _toggle(Attribute.bold),
            active: _on(Attribute.bold),
          ),
          tool(
            Icons.format_italic_rounded,
            'italic',
            () => _toggle(Attribute.italic),
            active: _on(Attribute.italic),
          ),
          tool(
            Icons.format_underline_rounded,
            'underline',
            () => _toggle(Attribute.underline),
            active: _on(Attribute.underline),
          ),
          tool(
            Icons.strikethrough_s_rounded,
            'strike',
            () => _toggle(Attribute.strikeThrough),
            active: _on(Attribute.strikeThrough),
          ),
          gap(),
          _sizeControl(l10n, scheme),
          tool(
            Icons.title_rounded,
            'heading',
            _pickHeading,
            active: _on(Attribute.header),
          ),
          tool(
            Icons.format_color_text_rounded,
            'textColor',
            () => _pickColor(
              title: l10n.t('textColor'),
              colors: _palette,
              onPick: (hex) =>
                  _c.formatSelection(Attribute.fromKeyValue('color', hex)),
            ),
          ),
          tool(
            Icons.border_color_rounded,
            'highlight',
            () => _pickColor(
              title: l10n.t('highlight'),
              colors: _marker,
              onPick: (hex) =>
                  _c.formatSelection(Attribute.fromKeyValue('background', hex)),
            ),
          ),
          gap(),
          tool(
            Icons.format_align_left_rounded,
            'alignLeft',
            () => _setAlign('left'),
            active: align == 'left',
          ),
          tool(
            Icons.format_align_center_rounded,
            'alignCenter',
            () => _setAlign('center'),
            active: align == 'center',
          ),
          tool(
            Icons.format_align_right_rounded,
            'alignRight',
            () => _setAlign('right'),
            active: align == 'right',
          ),
          tool(
            Icons.format_align_justify_rounded,
            'alignJustify',
            () => _setAlign('justify'),
            active: align == 'justify',
          ),
          gap(),
          tool(
            Icons.format_list_bulleted_rounded,
            'bulletList',
            () => _toggleList(Attribute.ul),
            active: list == 'bullet',
          ),
          tool(
            Icons.format_list_numbered_rounded,
            'numberList',
            () => _toggleList(Attribute.ol),
            active: list == 'ordered',
          ),
          tool(
            Icons.format_indent_increase_rounded,
            'indent',
            () => _c.indentSelection(true),
          ),
          tool(
            Icons.format_indent_decrease_rounded,
            'outdent',
            () => _c.indentSelection(false),
          ),
          gap(),
          tool(
            Icons.format_textdirection_r_to_l_rounded,
            'directionRtl',
            () =>
                _c.formatSelection(Attribute.fromKeyValue('direction', 'rtl')),
            active: style['direction']?.value == 'rtl',
          ),
          tool(
            Icons.format_textdirection_l_to_r_rounded,
            'directionLtr',
            () => _c.formatSelection(Attribute.fromKeyValue('direction', null)),
          ),
          tool(Icons.format_clear_rounded, 'clearFormat', () {
            for (final attribute in _style.values.toList()) {
              _c.formatSelection(Attribute.clone(attribute, null));
            }
          }),
        ];

        final insert = <Widget>[
          tool(Icons.table_chart_outlined, 'insertTable', _tableDialog),
          tool(
            Icons.receipt_long_rounded,
            'insertInvoice',
            () => _insertTable(WordBlocks.invoiceTable(widget.rtl)),
          ),
          tool(
            Icons.sell_outlined,
            'insertPriceList',
            () => _insertTable(WordBlocks.priceTable(widget.rtl)),
          ),
          tool(
            Icons.checklist_rounded,
            'insertItemsList',
            () => _insertTable(WordBlocks.itemsTable(widget.rtl)),
          ),
          tool(
            Icons.crop_square_rounded,
            'insertBox',
            () => _pickColor(
              title: l10n.t('insertBox'),
              colors: const [
                '#FFF59D',
                '#C8E6C9',
                '#BBDEFB',
                '#FFCDD2',
                '#E1BEE7',
                '#FFE0B2',
                '#E0E0E0',
                '#1E3A8A',
              ],
              onPick: (hex) => _insertTable(
                WordBlocks.box(
                  rtl: widget.rtl,
                  background: hex ?? '#FFFFFF',
                  foreground: hex == '#1E3A8A' ? '#FFFFFF' : null,
                ),
              ),
            ),
          ),
          gap(),
          tool(Icons.image_outlined, 'insertImage', widget.onInsertImage),
          tool(
            Icons.insert_page_break_outlined,
            'pageBreak',
            () => _insertEmbed(const PageBreakBlockEmbed()),
          ),
          tool(Icons.event_rounded, 'insertDate', () {
            final now = DateTime.now();
            final text =
                '${now.year}/${now.month.toString().padLeft(2, '0')}/${now.day.toString().padLeft(2, '0')}';
            final selection = _c.selection;
            final index = selection.isValid ? selection.extentOffset : 0;
            _c.replaceText(
              index,
              0,
              text,
              TextSelection.collapsed(offset: index + text.length),
            );
          }),
        ];

        final layout = <Widget>[
          tool(
            Icons.looks_one_outlined,
            'documentInvoice',
            () => _insertOps(WordBlocks.invoiceDocument(widget.rtl)),
          ),
          tool(
            Icons.price_change_outlined,
            'documentPriceList',
            () => _insertOps(WordBlocks.priceListDocument(widget.rtl)),
          ),
          tool(
            Icons.list_alt_rounded,
            'documentItemsList',
            () => _insertOps(WordBlocks.itemsListDocument(widget.rtl)),
          ),
          tool(
            Icons.request_quote_outlined,
            'documentQuotation',
            () => _insertOps(WordBlocks.quotationDocument(widget.rtl)),
          ),
        ];

        final tabs = [
          (l10n.t('ribbonHome'), home),
          (l10n.t('ribbonInsert'), insert),
          (l10n.t('ribbonBlocks'), layout),
        ];

        return Material(
          color: scheme.surface,
          elevation: 10,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 5,
                          ),
                          child: ChoiceChip(
                            key: ValueKey('ribbon-tab-$i'),
                            label: Text(tabs[i].$1),
                            selected: _tab == i,
                            onSelected: (_) => setState(() => _tab = i),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 54,
                  child: ListView(
                    key: ValueKey('ribbon-body-$_tab'),
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: tabs[_tab].$2,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
