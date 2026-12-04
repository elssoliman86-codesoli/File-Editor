import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:document_core/document_core.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/app_providers.dart';
import '../../core/settings/settings_controller.dart';
import '../../data/models/document_record.dart';
import '../../l10n/app_localizations.dart';
import '../../data/models/document_group.dart';
import '../../shared/widgets/document_group_card.dart';
import '../../shared/widgets/document_tile.dart';
import '../ai/ai_assist_dialog.dart';
import '../ai/ai_client.dart';
import '../ai/ai_config.dart';
import '../ai/ai_generator_page.dart';
import '../ai/ai_planner.dart';
import '../ai/ai_request_dialog.dart';
import '../ai/ai_source_text.dart';
import '../ai/ai_web_chat.dart';
import '../pdf_editor/new_pdf_dialog.dart';
import '../pdf_editor/pdf_page_ops.dart';

Future<void> showError(BuildContext context, Object error) async {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('${context.l10n.t('errorOpen')}\n$error')),
  );
}

Future<void> importAndOpen(BuildContext context, WidgetRef ref) async {
  try {
    final records = await ref.read(workspaceProvider).importFiles();
    await ref.read(documentsProvider.notifier).refresh();
    if (records.isNotEmpty && context.mounted)
      await context.push('/document/${records.first.id}');
  } catch (error) {
    if (context.mounted) await showError(context, error);
  }
}

/// Shows the "new document" sheet and creates the chosen document.
///
/// The sheet only reports the choice. Creating and opening happen afterwards
/// with the caller's own [context], which stays mounted; the previous
/// implementation used the sheet's context after popping it, so the document
/// was created but never opened.
Future<void> showNewDocumentSheet(BuildContext context, WidgetRef ref) async {
  final l10n = context.l10n;
  final kind = await showModalBottomSheet<DocumentKind>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.t('newDocument'),
              style: Theme.of(sheetContext).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Card(
              key: const ValueKey('new-ai-tile'),
              margin: const EdgeInsets.only(bottom: 8),
              color: Theme.of(sheetContext).colorScheme.primaryContainer,
              child: ListTile(
                leading: Icon(
                  Icons.auto_awesome_rounded,
                  color: Theme.of(sheetContext).colorScheme.onPrimaryContainer,
                ),
                title: Text(
                  l10n.t('aiGenerator'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(l10n.t('aiGeneratorSub')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(sheetContext);
                  startAiGenerator(context, ref);
                },
              ),
            ),
            _newTile(
              sheetContext,
              Icons.description_outlined,
              l10n.t('wordDocument'),
              '.docx',
              DocumentKind.docx,
            ),
            _newTile(
              sheetContext,
              Icons.picture_as_pdf_outlined,
              l10n.t('newPdf'),
              '.pdf — ${l10n.t('newPdfSub')}',
              DocumentKind.pdf,
              tileKey: const ValueKey('new-pdf-tile'),
            ),
            _newTile(
              sheetContext,
              Icons.notes_rounded,
              l10n.t('textDocument'),
              '.txt',
              DocumentKind.txt,
            ),
            _newTile(
              sheetContext,
              Icons.code_rounded,
              l10n.t('markdownDocument'),
              '.md',
              DocumentKind.markdown,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.dashboard_customize_outlined),
              title: Text(l10n.t('template')),
              subtitle: Text(l10n.t('selectTemplate')),
              onTap: () {
                Navigator.pop(sheetContext);
                context.push('/templates');
              },
            ),
          ],
        ),
      ),
    ),
  );
  if (kind == null || !context.mounted) return;
  await createAndOpen(context, ref, kind);
}

/// Opens the "AI Generator" form. Without a saved connection (Base URL, key
/// and main model) it sends the user to the settings instead.
Future<bool> ensureAiConfigured(BuildContext context, WidgetRef ref) async {
  final config = await ref.read(aiConfigProvider.notifier).loaded();
  if (!context.mounted) return false;
  if (!config.ready) {
    final l10n = context.l10n;
    final open = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.auto_awesome_rounded),
        title: Text(l10n.t('aiGenerator')),
        content: Text(l10n.t('aiNotConfigured')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.t('aiOpenSettings')),
          ),
        ],
      ),
    );
    if (open == true && context.mounted) await context.push('/ai-settings');
    return false;
  }
  return true;
}

/// The web chat helper's address when it is switched on and usable.
Future<Uri?> _webChatAddress(WidgetRef ref) async =>
    (await ref.read(aiWebChatProvider.notifier).loaded()).address;

Future<void> startAiGenerator(BuildContext context, WidgetRef ref) async {
  if (!await ensureAiConfigured(context, ref) || !context.mounted) return;
  final request = await showAiRequestDialog(context);
  if (request == null || !context.mounted) return;
  final webChat = await _webChatAddress(ref);
  if (!context.mounted) return;
  await context.push(
    '/ai-generate',
    extra: AiRunArgs(request, webChat: webChat),
  );
}

/// "AI assistant" in a file's menu: asks what to do with the file, reads its
/// text and opens the live generation page. The original is never changed;
/// the result is a new file listed under it.
Future<void> startAiAssistant(
  BuildContext context,
  WidgetRef ref,
  DocumentRecord record,
) async {
  if (!await ensureAiConfigured(context, ref) || !context.mounted) return;
  final choice = await showAiAssistDialog(context, record);
  if (choice == null || !context.mounted) return;
  final instruction = choice.instruction;
  var text = '';
  var scans = const <Uint8List>[];
  try {
    if (record.kind == DocumentKind.image) {
      scans = await readDocumentScans(record);
    } else {
      try {
        text = await readDocumentText(record);
      } on AiNoTextException {
        // A scanned PDF: its pages are read by the vision model.
        scans = await readDocumentScans(record);
      }
    }
  } on Object catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is AiException ? e.message : '$e')),
      );
    }
    return;
  }
  if (text.trim().isEmpty && scans.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.t('aiEmptyFile'))));
    }
    return;
  }
  final (clipped, truncated) = clipSource(text);
  final format = switch (record.kind) {
    DocumentKind.pdf => AiFormat.pdf,
    DocumentKind.docx => AiFormat.docx,
    DocumentKind.markdown => AiFormat.markdown,
    DocumentKind.image => AiFormat.docx,
    _ => AiFormat.txt,
  };
  final webChat = await _webChatAddress(ref);
  if (!context.mounted) return;
  await context.push(
    '/ai-generate',
    extra: AiRunArgs(
      webChat: webChat,
      AiRequest(
        name: baseName(record.name),
        format: format,
        pages: 0,
        prompt: instruction,
        colors: choice.colors,
        themeId: choice.themeId,
      ),
      assist: AiAssistTask(
        sourceId: record.id,
        sourceName: record.name,
        instruction: instruction,
        sourceText: clipped,
        truncated: truncated,
        scans: scans,
      ),
    ),
  );
}

/// Creates an empty document of [kind] and opens it in its editor.
Future<void> createAndOpen(
  BuildContext context,
  WidgetRef ref,
  DocumentKind kind,
) async {
  try {
    final l10n = context.l10n;
    NewPdfSpec? pdfSpec;
    if (kind == DocumentKind.pdf) {
      pdfSpec = await showNewPdfDialog(context);
      if (pdfSpec == null || !context.mounted) return;
    }
    final settings = ref.read(settingsProvider);
    final workspace = ref.read(workspaceProvider);
    final base = l10n.t('newDocumentName');
    final name = uniqueDocumentName(
      ref.read(documentsProvider),
      base,
      kind.defaultExtension,
    );
    final spec = pdfSpec;
    final record = await workspace.create(
      kind: kind,
      name: name,
      text: kind == DocumentKind.markdown ? '# $base\n\n' : '',
      defaultRtl: settings.defaultRtl,
      pdfBytes: spec == null
          ? null
          : await buildBlankPdf(
              width: spec.landscape ? spec.paper.height : spec.paper.width,
              height: spec.landscape ? spec.paper.width : spec.paper.height,
              pages: spec.pages,
            ),
    );
    await ref.read(documentsProvider.notifier).refresh();
    if (context.mounted) {
      // A new PDF opens in the editing tools so the user can start typing.
      await context.push(
        '/document/${record.id}${kind == DocumentKind.pdf ? '?edit=1' : ''}',
      );
    }
  } catch (error) {
    if (context.mounted) await showError(context, error);
  }
}

/// "Name.ext", then "Name (2).ext", "Name (3).ext", ... like Office does.
String uniqueDocumentName(
  List<DocumentRecord> existing,
  String base,
  String extension,
) {
  final taken = {for (final record in existing) record.name.toLowerCase()};
  var candidate = '$base.$extension';
  for (var n = 2; taken.contains(candidate.toLowerCase()); n++) {
    candidate = '$base ($n).$extension';
  }
  return candidate;
}

Widget _newTile(
  BuildContext sheetContext,
  IconData icon,
  String title,
  String extension,
  DocumentKind kind, {
  Key? tileKey,
}) {
  return ListTile(
    key: tileKey,
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(extension),
    trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
    onTap: () => Navigator.pop(sheetContext, kind),
  );
}

Future<void> confirmRemoveDocument(
  BuildContext context,
  WidgetRef ref,
  DocumentRecord record,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(context.l10n.t('confirmDelete')),
      content: Text(context.l10n.t('confirmDeleteBody')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(context.l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(context.l10n.t('delete')),
        ),
      ],
    ),
  );
  if (confirmed == true)
    await ref.read(documentsProvider.notifier).remove(record);
}

/// One entry of the documents list: a plain tile for an untouched file, a
/// card listing the original and its AI-made files for an edited one.
Widget documentGroupItem(
  BuildContext context,
  WidgetRef ref,
  DocumentGroup group,
) {
  void open(DocumentRecord r) => context.push('/document/${r.id}');
  if (group.isGroup) {
    return DocumentGroupCard(
      group: group,
      onOpen: open,
      onAssist: (r) => startAiAssistant(context, ref, r),
      onDelete: (r) => confirmRemoveDocument(context, ref, r),
    );
  }
  final record = group.root;
  return DocumentTile(
    record: record,
    onOpen: () => open(record),
    onFavorite: () =>
        ref.read(documentsProvider.notifier).toggleFavorite(record),
    onDelete: () => confirmRemoveDocument(context, ref, record),
    onAssist: () => startAiAssistant(context, ref, record),
  );
}
