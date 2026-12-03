import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'ai_attachment.dart';
import 'ai_client.dart';
import 'ai_planner.dart';
import 'ai_source_text.dart';
import 'ai_theme_picker.dart';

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

  /// A design chosen by the user; null = the model picks one.
  String? _theme;
  bool _showError = false;
  final List<AiAttachment> _files = [];
  bool _reading = false;
  String? _attachError;

  static Future<Uint8List> _bytesOf(PlatformFile file) async {
    try {
      return await file.readAsBytes();
    } on Object {
      final path = file.path;
      if (path == null) rethrow;
      return File(path).readAsBytes();
    }
  }

  Future<void> _attach() async {
    final l10n = context.l10n;
    if (_files.length >= AiAttachment.maxFiles) {
      setState(() => _attachError = l10n.t('aiAttachLimit'));
      return;
    }
    setState(() {
      _reading = true;
      _attachError = null;
    });
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: kAttachmentExtensions,
      );
      for (final file in picked) {
        if (_files.length >= AiAttachment.maxFiles) {
          _attachError = l10n.t('aiAttachLimit');
          break;
        }
        _files.add(await readAttachment(file.name, await _bytesOf(file)));
      }
    } on AiException catch (e) {
      _attachError = '${l10n.t('aiAttachFailed')}: ${e.message}';
    } on Object catch (e) {
      _attachError = '${l10n.t('aiAttachFailed')}: $e';
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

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
        themeId: _colors ? _theme : null,
        attachments: List.of(_files),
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
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const ValueKey('ai-attach'),
                onPressed: _reading ? null : _attach,
                icon: _reading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.attach_file_rounded),
                label: Text(l10n.t('aiAttach')),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.t('aiAttachHint'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (_files.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final f in _files)
                      InputChip(
                        key: ValueKey('ai-file-${f.name}'),
                        avatar: const Icon(
                          Icons.description_outlined,
                          size: 18,
                        ),
                        label: Text(f.name, overflow: TextOverflow.ellipsis),
                        onDeleted: () => setState(() => _files.remove(f)),
                      ),
                  ],
                ),
              ],
              if (_attachError != null) ...[
                const SizedBox(height: 6),
                Text(_attachError!, style: TextStyle(color: scheme.error)),
              ],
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
              if (_colors) ...[
                const SizedBox(height: 14),
                Text(l10n.t('aiDesign')),
                const SizedBox(height: 8),
                AiThemePicker(
                  selected: _theme,
                  onSelected: (id) => setState(() => _theme = id),
                ),
              ],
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

