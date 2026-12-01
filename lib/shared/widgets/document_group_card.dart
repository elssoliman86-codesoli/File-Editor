import 'package:document_core/document_core.dart';
import 'package:flutter/material.dart';

import '../../data/models/document_group.dart';
import '../../data/models/document_record.dart';
import '../../l10n/app_localizations.dart';

/// Colour of an AI label chip. The original is blue; every other label gets a
/// stable colour from its text so "ملخص" is always the same green.
Color labelColor(String? label) {
  if (label == null || label.isEmpty) return const Color(0xFF3B82F6);
  const palette = <Color>[
    Color(0xFF16A34A), // green
    Color(0xFFEA580C), // orange
    Color(0xFF9333EA), // purple
    Color(0xFFDB2777), // pink
    Color(0xFF0891B2), // cyan
    Color(0xFFCA8A04), // amber
  ];
  var hash = 0;
  for (final unit in label.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return palette[hash % palette.length];
}

/// "ملخص : name" — the label coloured, the name in the normal text colour.
class LabelledName extends StatelessWidget {
  const LabelledName({
    super.key,
    required this.label,
    required this.name,
    this.style,
  });

  final String label;
  final String name;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label : ',
            style: TextStyle(
              color: labelColor(label),
              fontWeight: FontWeight.w800,
            ),
          ),
          TextSpan(text: name),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: base,
    );
  }
}

IconData _icon(DocumentKind kind) => switch (kind) {
  DocumentKind.pdf => Icons.picture_as_pdf_outlined,
  DocumentKind.docx => Icons.description_outlined,
  DocumentKind.txt => Icons.notes_rounded,
  DocumentKind.markdown => Icons.code_rounded,
  _ => Icons.image_outlined,
};

/// A document that has AI-derived files: one card that expands into
/// "أساسي : name", "ملخص : name", "حل الإجابات : name"…
class DocumentGroupCard extends StatelessWidget {
  const DocumentGroupCard({
    super.key,
    required this.group,
    required this.onOpen,
    this.onAssist,
    this.onDelete,
  });

  final DocumentGroup group;
  final ValueChanged<DocumentRecord> onOpen;
  final ValueChanged<DocumentRecord>? onAssist;
  final ValueChanged<DocumentRecord>? onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final root = group.root;
    final name = baseName(root.name);
    final rows = [
      (root, l10n.t('originalLabel')),
      for (final child in group.children)
        (child, child.label ?? l10n.t('aiAssistLabel')),
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey('group-${root.id}'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: Container(
            width: 46,
            height: 52,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              Icons.auto_awesome_motion_rounded,
              color: scheme.onPrimaryContainer,
            ),
          ),
          title: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          subtitle: Text(
            '${rows.length} ${l10n.t('filesCount')}',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          children: [
            for (final (record, label) in rows)
              ListTile(
                key: ValueKey('group-row-${record.id}'),
                dense: true,
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 26,
                  end: 6,
                ),
                leading: Icon(_icon(record.kind), size: 22),
                title: LabelledName(
                  label: label,
                  name: name,
                  style: const TextStyle(fontSize: 14),
                ),
                onTap: () => onOpen(record),
                trailing: PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'assist') onAssist?.call(record);
                    if (value == 'delete') onDelete?.call(record);
                  },
                  itemBuilder: (_) => [
                    if (onAssist != null)
                      PopupMenuItem(
                        value: 'assist',
                        child: Row(
                          children: [
                            const Icon(Icons.auto_awesome_rounded, size: 18),
                            const SizedBox(width: 10),
                            Text(l10n.t('aiAssistant')),
                          ],
                        ),
                      ),
                    if (onDelete != null)
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(l10n.t('removeRecent')),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
