import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';

import '../../../l10n/app_localizations.dart';
import 'table_editor_page.dart';
import 'table_model.dart';
import 'table_view.dart';

/// A table inside the document (stored as JSON, written as a real Word table).
class TableBlockEmbed extends CustomBlockEmbed {
  const TableBlockEmbed(String json) : super(kTableEmbed, json);
}

/// A real page break (written as `<w:br w:type="page"/>`).
class PageBreakBlockEmbed extends CustomBlockEmbed {
  const PageBreakBlockEmbed() : super(kPageBreakEmbed, '1');
}

/// Shows a table in the editor; tapping it opens the full-screen editor.
class TableEmbedBuilder extends EmbedBuilder {
  const TableEmbedBuilder();

  @override
  String get key => kTableEmbed;

  @override
  bool get expanded => true;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final source = embedContext.node.value.data.toString();
    final table = TableData.tryParse(source);
    if (table == null) return Text(context.l10n.t('tableBroken'));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () =>
            editTable(context, embedContext.controller, embedContext.node),
        child: Stack(
          children: [
            TableView(data: table),
            if (!embedContext.readOnly)
              PositionedDirectional(
                top: 2,
                end: 2,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .55),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.edit_rounded,
                    size: 14,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Opens the table editor for [node] and writes the result back.
Future<void> editTable(
  BuildContext context,
  QuillController controller,
  Embed node,
) async {
  final table = TableData.tryParse(node.value.data.toString());
  if (table == null) return;
  final offset = node.documentOffset;
  final result = await Navigator.of(context).push<TableEditResult>(
    MaterialPageRoute(builder: (_) => TableEditorPage(initial: table)),
  );
  if (result == null) return;
  if (result.removed) {
    controller.replaceText(offset, 1, '', null);
  } else {
    controller.replaceText(offset, 1, TableBlockEmbed(result.json!), null);
  }
}

/// Visible marker for a page break.
class PageBreakEmbedBuilder extends EmbedBuilder {
  const PageBreakEmbedBuilder();

  @override
  String get key => kPageBreakEmbed;

  @override
  bool get expanded => true;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final color = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Expanded(child: Divider(color: color, thickness: 1.2)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              context.l10n.t('pageBreak'),
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(child: Divider(color: color, thickness: 1.2)),
        ],
      ),
    );
  }
}
