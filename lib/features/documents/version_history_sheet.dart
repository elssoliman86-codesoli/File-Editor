import 'dart:convert';

import 'package:document_core/document_core.dart';
import 'package:flutter/material.dart';

import '../../data/models/document_record.dart';
import '../../data/repositories/version_history.dart';
import '../../data/repositories/workspace_repository.dart';
import '../../l10n/app_localizations.dart';

/// What a stored version says, for a one-line preview.
String versionPreview(DocumentRecord record, List<int> bytes) {
  final source = utf8.decode(bytes, allowMalformed: true);
  if (record.kind != DocumentKind.docx) return _oneLine(source);
  try {
    final ops = jsonDecode(source);
    if (ops is List) {
      return _oneLine(
        ops
            .whereType<Map<dynamic, dynamic>>()
            .map((op) => op['insert'])
            .whereType<String>()
            .join(),
      );
    }
  } on Object {
    // Fall through to an empty preview.
  }
  return '';
}

String _oneLine(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 90 ? '${flat.substring(0, 90)}…' : flat;
}

/// Lists the older versions of a document and lets the user go back to one.
///
/// [currentBytes] gives the document as it is now: it is kept as a version
/// before restoring, so a restore can itself be undone. [onRestore] puts the
/// chosen version into the editor.
Future<void> showVersionHistorySheet(
  BuildContext context, {
  required WorkspaceRepository repository,
  required DocumentRecord record,
  required Future<List<int>> Function() currentBytes,
  required Future<void> Function(List<int> bytes) onRestore,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _VersionSheet(
      repository: repository,
      record: record,
      currentBytes: currentBytes,
      onRestore: onRestore,
    ),
  );
}

class _VersionSheet extends StatefulWidget {
  const _VersionSheet({
    required this.repository,
    required this.record,
    required this.currentBytes,
    required this.onRestore,
  });

  final WorkspaceRepository repository;
  final DocumentRecord record;
  final Future<List<int>> Function() currentBytes;
  final Future<void> Function(List<int> bytes) onRestore;

  @override
  State<_VersionSheet> createState() => _VersionSheetState();
}

class _VersionSheetState extends State<_VersionSheet> {
  late Future<List<(VersionEntry, String)>> _entries = _load();

  Future<List<(VersionEntry, String)>> _load() async {
    final history = widget.repository.historyFor(widget.record);
    final entries = await history.list(widget.record.id);
    return [
      for (final e in entries)
        (e, versionPreview(widget.record, await history.read(e))),
    ];
  }

  String _when(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}  ${two(t.hour)}:${two(t.minute)}';
  }

  String _label(String label) => switch (label) {
    'opened' => context.l10n.t('versionOpened'),
    'ai' => context.l10n.t('versionAi'),
    'restore' => context.l10n.t('versionRestore'),
    'voice' => context.l10n.t('versionVoice'),
    _ => '',
  };

  Future<void> _restore(VersionEntry entry) async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.t('versionRestoreTitle')),
        content: Text(l10n.t('versionRestoreBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.t('cancel')),
          ),
          FilledButton(
            key: const ValueKey('version-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.t('versionRestoreAction')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final history = widget.repository.historyFor(widget.record);
    final bytes = await history.read(entry);
    // The state being replaced stays available.
    await history.record(
      widget.record.id,
      await widget.currentBytes(),
      label: 'restore',
      force: true,
    );
    await widget.onRestore(bytes);
    navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text(l10n.t('versionRestored'))));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                l10n.t('versionHistory'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              subtitle: Text(l10n.t('versionHistoryHint')),
            ),
            Flexible(
              child: FutureBuilder<List<(VersionEntry, String)>>(
                future: _entries,
                builder: (context, snapshot) {
                  final data = snapshot.data;
                  if (data == null) {
                    return const Padding(
                      padding: EdgeInsets.all(32),
                      child: CircularProgressIndicator(),
                    );
                  }
                  if (data.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(l10n.t('versionNone')),
                    );
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    itemCount: data.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final (entry, preview) = data[i];
                      final label = _label(entry.label);
                      return ListTile(
                        key: ValueKey('version-$i'),
                        title: Text(
                          label.isEmpty
                              ? _when(entry.time)
                              : '${_when(entry.time)} · $label',
                        ),
                        subtitle: Text(
                          preview.isEmpty ? '—' : preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: i == 0
                            ? Text(l10n.t('versionLatest'))
                            : TextButton(
                                key: ValueKey('version-restore-$i'),
                                onPressed: () => _restore(entry),
                                child: Text(l10n.t('versionRestoreAction')),
                              ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
