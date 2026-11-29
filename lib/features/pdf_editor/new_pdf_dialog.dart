import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'pdf_page_ops.dart';

typedef NewPdfSpec = ({PdfPaper paper, bool landscape, int pages});

/// Asks for the paper size, orientation and page count of a new PDF.
Future<NewPdfSpec?> showNewPdfDialog(BuildContext context) {
  var paper = PdfPaper.a4;
  var landscape = false;
  var pages = 1;
  return showDialog<NewPdfSpec>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        final l10n = context.l10n;
        return AlertDialog(
          title: Text(l10n.t('newPdf')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.t('paperSize')),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final option in PdfPaper.values)
                      ChoiceChip(
                        key: ValueKey('paper-${option.name}'),
                        label: Text(option.label),
                        selected: paper == option,
                        onSelected: (_) => setState(() => paper = option),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      icon: const Icon(Icons.crop_portrait_rounded),
                      label: Text(l10n.t('portrait')),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: const Icon(Icons.crop_landscape_rounded),
                      label: Text(l10n.t('landscape')),
                    ),
                  ],
                  selected: {landscape},
                  onSelectionChanged: (value) =>
                      setState(() => landscape = value.first),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: Text(l10n.t('pagesCount'))),
                    IconButton(
                      onPressed: pages > 1
                          ? () => setState(() => pages--)
                          : null,
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                    SizedBox(width: 28, child: Center(child: Text('$pages'))),
                    IconButton(
                      onPressed: pages < 50
                          ? () => setState(() => pages++)
                          : null,
                      icon: const Icon(Icons.add_circle_outline_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              key: const ValueKey('new-pdf-create'),
              onPressed: () => Navigator.pop(dialogContext, (
                paper: paper,
                landscape: landscape,
                pages: pages,
              )),
              child: Text(l10n.t('create')),
            ),
          ],
        );
      },
    ),
  );
}
