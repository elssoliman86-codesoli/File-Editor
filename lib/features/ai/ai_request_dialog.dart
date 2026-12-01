import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'ai_planner.dart';

/// The centred "AI Generator" form: name, format, pages, content and the
/// optional extras. Returns null when dismissed.
Future<AiRequest?> showAiRequestDialog(BuildContext context) {
  return showDialog<AiRequest>(
    context: context,
    builder: (_) => const _AiRequestDialog(),
  );
}

class _AiRequestDialog extends StatefulWidget {
  const _AiRequestDialog();

  @override
  State<_AiRequestDialog> createState() => _AiRequestDialogState();
}

class _AiRequestDialogState extends State<_AiRequestDialog> {
  final _name = TextEditingController();
  final _prompt = TextEditingController();
  AiFormat _format = AiFormat.docx;
  int _pages = 3;
  bool _photos = false;
  bool _links = false;
  bool _diagrams = false;
  bool _colors = false;
  bool _showError = false;

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  static const _formats = <(AiFormat, String, IconData)>[
    (AiFormat.pdf, 'PDF', Icons.picture_as_pdf_rounded),
    (AiFormat.docx, 'Word', Icons.description_rounded),
    (AiFormat.sheet, 'Sheet', Icons.table_chart_rounded),
    (AiFormat.markdown, 'MD', Icons.code_rounded),
    (AiFormat.txt, 'TXT', Icons.notes_rounded),
  ];

  void _submit() {
    if (_prompt.text.trim().isEmpty) {
      setState(() => _showError = true);
      return;
    }
    final name = _name.text.trim().isEmpty
        ? context.l10n.t('aiDefaultName')
        : _name.text.trim();
    Navigator.pop(
      context,
      AiRequest(
        name: name,
        format: _format,
        pages: _pages,
        prompt: _prompt.text.trim(),
        photos: _photos,
        links: _links,
        diagrams: _diagrams,
        colors: _colors,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    Widget extra(String key, IconData icon, bool value, ValueChanged<bool> on) {
      return FilterChip(
        key: ValueKey('ai-opt-$key'),
        avatar: Icon(icon, size: 18),
        label: Text(l10n.t(key)),
        selected: value,
        onSelected: on,
      );
    }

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
                    child: Text(
                      l10n.t('aiGenerator'),
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('ai-name'),
                controller: _name,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: l10n.t('aiFileName'),
                  prefixIcon: const Icon(
                    Icons.drive_file_rename_outline_rounded,
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Text(l10n.t('aiFormat')),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (format, label, icon) in _formats)
                    ChoiceChip(
                      key: ValueKey('ai-format-${format.name}'),
                      avatar: Icon(icon, size: 18),
                      label: Text(label),
                      selected: _format == format,
                      onSelected: (_) => setState(() => _format = format),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.layers_outlined),
                  const SizedBox(width: 8),
                  Expanded(child: Text(l10n.t('aiPages'))),
                  IconButton.filledTonal(
                    onPressed: _pages > 1
                        ? () => setState(() => _pages--)
                        : null,
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  SizedBox(
                    width: 40,
                    child: Center(
                      child: Text(
                        '$_pages',
                        key: const ValueKey('ai-pages'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: _pages < 40
                        ? () => setState(() => _pages++)
                        : null,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('ai-prompt'),
                controller: _prompt,
                minLines: 4,
                maxLines: 8,
                onChanged: (_) {
                  if (_showError) setState(() => _showError = false);
                },
                decoration: InputDecoration(
                  labelText: l10n.t('aiPrompt'),
                  hintText: l10n.t('aiPromptHint'),
                  alignLabelWithHint: true,
                  border: const OutlineInputBorder(),
                  errorText: _showError ? l10n.t('aiPromptRequired') : null,
                ),
              ),
              const SizedBox(height: 14),
              Text(l10n.t('aiOptions')),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  extra(
                    'aiPhotos',
                    Icons.image_outlined,
                    _photos,
                    (v) => setState(() => _photos = v),
                  ),
                  extra(
                    'aiLinks',
                    Icons.link_rounded,
                    _links,
                    (v) => setState(() => _links = v),
                  ),
                  extra(
                    'aiDiagram',
                    Icons.account_tree_outlined,
                    _diagrams,
                    (v) => setState(() => _diagrams = v),
                  ),
                  extra(
                    'aiColors',
                    Icons.palette_outlined,
                    _colors,
                    (v) => setState(() => _colors = v),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.t('cancel')),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('ai-create'),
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
