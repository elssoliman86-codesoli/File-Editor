import 'package:flutter/material.dart';

import '../../data/models/document_group.dart';
import '../../data/models/document_record.dart';
import '../../l10n/app_localizations.dart';

/// "AI assistant": asks what the model should do with [record]. Returns the
/// instruction, or null when dismissed.
Future<String?> showAiAssistDialog(
  BuildContext context,
  DocumentRecord record,
) {
  return showDialog<String>(
    context: context,
    builder: (_) => _AiAssistDialog(record: record),
  );
}

class _AiAssistDialog extends StatefulWidget {
  const _AiAssistDialog({required this.record});
  final DocumentRecord record;

  @override
  State<_AiAssistDialog> createState() => _AiAssistDialogState();
}

class _AiAssistDialogState extends State<_AiAssistDialog> {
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final quick = <(String, IconData)>[
      (l10n.t('aiQuickSummary'), Icons.summarize_outlined),
      (l10n.t('aiQuickSolve'), Icons.fact_check_outlined),
      (l10n.t('aiQuickSteps'), Icons.format_list_numbered_rounded),
      (l10n.t('aiQuickFix'), Icons.spellcheck_rounded),
      (l10n.t('aiQuickTranslate'), Icons.translate_rounded),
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
                      Icons.auto_awesome_rounded,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.t('aiAssistant'),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          baseName(widget.record.name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(l10n.t('aiAssistAsk')),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (label, icon) in quick)
                    ActionChip(
                      avatar: Icon(icon, size: 18),
                      label: Text(label),
                      onPressed: () => setState(() {
                        _text.text = label;
                        _error = false;
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('ai-assist-field'),
                controller: _text,
                minLines: 3,
                maxLines: 7,
                onChanged: (_) {
                  if (_error) setState(() => _error = false);
                },
                decoration: InputDecoration(
                  hintText: l10n.t('aiAssistHint'),
                  alignLabelWithHint: true,
                  border: const OutlineInputBorder(),
                  errorText: _error ? l10n.t('aiPromptRequired') : null,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.t('aiAssistNote'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.t('cancel')),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('ai-assist-run'),
                    onPressed: _submit,
                    icon: const Icon(Icons.auto_awesome_rounded),
                    label: Text(l10n.t('aiCreate')),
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
