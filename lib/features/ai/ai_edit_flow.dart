import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../documents/document_actions.dart' show ensureAiConfigured;
import 'ai_client.dart';
import 'ai_config.dart';
import 'ai_edit.dart';
import 'ai_editor.dart';

/// Asks what to change. Null when dismissed.
Future<String?> showAiEditDialog(BuildContext context, {int selected = 0}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _AiEditDialog(selected: selected),
  );
}

class _AiEditDialog extends StatefulWidget {
  const _AiEditDialog({required this.selected});
  final int selected;

  @override
  State<_AiEditDialog> createState() => _AiEditDialogState();
}

class _AiEditDialogState extends State<_AiEditDialog> {
  final _text = TextEditingController();
  bool _error = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _text.text.trim();
    if (value.isEmpty) {
      setState(() => _error = true);
      return;
    }
    Navigator.pop(context, value);
  }

  void _quick(String text) {
    final current = _text.text;
    _text.text = current.trim().isEmpty ? text : '$text\n$current';
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    setState(() => _error = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final quick = <(String, IconData)>[
      (l10n.t('aiEditQuickSort'), Icons.sort_by_alpha_rounded),
      (l10n.t('aiEditQuickFill'), Icons.table_rows_rounded),
      (l10n.t('aiEditQuickNumber'), Icons.format_list_numbered_rounded),
      (l10n.t('aiEditQuickFix'), Icons.spellcheck_rounded),
      (l10n.t('aiEditQuickShort'), Icons.compress_rounded),
      (l10n.t('aiEditQuickTranslate'), Icons.translate_rounded),
    ];
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.auto_fix_high_rounded,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.t('aiEdit'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          widget.selected > 0
                              ? l10n.t('aiEditSelection')
                              : l10n.t('aiEditWhole'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _text,
                autofocus: true,
                minLines: 4,
                maxLines: 10,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: l10n.t('aiEditPasteHint'),
                  errorText: _error ? l10n.t('aiEditEmpty') : null,
                ),
                onChanged: (_) {
                  if (_error) setState(() => _error = false);
                },
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (label, icon) in quick)
                    ActionChip(
                      avatar: Icon(icon, size: 18),
                      label: Text(label),
                      onPressed: () => _quick(label),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.t('cancel')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _submit,
                    icon: const Icon(Icons.auto_fix_high_rounded),
                    label: Text(l10n.t('aiEditRun')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The whole "AI edit" interaction for one editor: ask, read the document,
/// call the model, apply, and offer undo.
///
/// [read] returns the document as outline items; [selection] the selected
/// range; [write] puts the edited items back into the editor (as one
/// undoable change); [undo] reverts that change.
Future<void> runAiEdit(
  BuildContext context,
  WidgetRef ref, {
  required String documentName,
  required bool plain,
  required List<EditItem> Function() read,
  required (int, int) Function() selection,
  required void Function(List<EditItem> items) write,
  required VoidCallback undo,
}) async {
  if (!await ensureAiConfigured(context, ref) || !context.mounted) return;
  final (selStart, selEnd) = selection();
  final preview = AiEditEngine(read());
  final selected = preview.selectedIds(selStart, selEnd);
  final instruction = await showAiEditDialog(
    context,
    selected: selected.length,
  );
  if (instruction == null || !context.mounted) return;

  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  var cancelled = false;
  var dialogOpen = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(width: 16),
            Expanded(child: Text(l10n.t('aiEditWorking'))),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              dialogOpen = false;
              Navigator.of(dialogContext).pop();
            },
            child: Text(l10n.t('cancel')),
          ),
        ],
      ),
    ),
  );

  void closeDialog() {
    if (dialogOpen) {
      dialogOpen = false;
      navigator.pop();
    }
  }

  AiEditResult? result;
  String? failure;
  try {
    // Read again: the user may have typed while the dialog was open.
    final engine = AiEditEngine(read());
    final (start, end) = selection();
    result = await AiEditor(AiClient(ref.read(aiConfigProvider))).edit(
      engine,
      instruction: instruction,
      documentName: documentName,
      plain: plain,
      selection: engine.selectedIds(start, end),
    );
  } on Object catch (e) {
    failure = e is AiException ? e.message : '$e';
  }
  closeDialog();
  if (cancelled) return;

  if (failure != null || result == null) {
    messenger.showSnackBar(
      SnackBar(content: Text('${l10n.t('aiEditFailed')}\n${failure ?? ''}')),
    );
    return;
  }
  if (!result.changedAnything) {
    final why = result.summary.isNotEmpty
        ? result.summary
        : l10n.t('aiEditNothing');
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.skipped.isEmpty
              ? why
              : '$why\n${result.skipped.take(2).join('\n')}',
        ),
        duration: const Duration(seconds: 8),
      ),
    );
    return;
  }
  write(result.items);
  final skipped = result.skipped.length;
  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 12),
      content: Text(
        [
          result.summary.isEmpty ? l10n.t('aiEditDone') : result.summary,
          if (skipped > 0) '${l10n.t('aiEditSkipped')}: $skipped',
        ].join('\n'),
      ),
      action: SnackBarAction(label: l10n.t('undo'), onPressed: undo),
    ),
  );
}
