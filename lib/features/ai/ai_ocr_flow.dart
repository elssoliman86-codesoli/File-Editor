import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/document_record.dart';
import '../../l10n/app_localizations.dart';
import '../documents/document_actions.dart' show ensureAiConfigured;
import 'ai_client.dart';
import 'ai_config.dart';
import 'ai_ocr.dart';
import 'ai_source_text.dart';

/// Reads the text of a scanned file (a photo, or a PDF without a text layer)
/// with the user's own vision model — after asking. The pages leave the
/// device only if the user agrees, and only to the provider they set up.
///
/// Returns the text, or null when the user declined or cancelled, or when
/// reading failed (the failure is shown).
Future<String?> runOcrWithConsent(
  BuildContext context,
  WidgetRef ref,
  DocumentRecord record,
) async {
  if (!await ensureAiConfigured(context, ref) || !context.mounted) {
    return null;
  }
  final config = ref.read(aiConfigProvider);
  if (!await _askConsent(context, config) || !context.mounted) return null;

  final l10n = context.l10n;
  final progress = ValueNotifier<(int, int)>((0, 0));
  var cancelled = false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  // The progress dialog is not awaited: the work runs underneath it.
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      key: const ValueKey('ocr-progress'),
      title: Text(l10n.t('ocrReading')),
      content: ValueListenableBuilder<(int, int)>(
        valueListenable: progress,
        builder: (_, value, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: value.$2 == 0 ? null : value.$1 / value.$2,
            ),
            const SizedBox(height: 8),
            Text(value.$2 == 0 ? '…' : '${value.$1} / ${value.$2}'),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('ocr-cancel'),
          onPressed: () {
            cancelled = true;
            navigator.pop();
          },
          child: Text(l10n.t('cancel')),
        ),
      ],
    ),
  );
  String? text;
  try {
    final scans = await readDocumentScans(record);
    if (scans.isEmpty) {
      throw const AiException('There is nothing to read in this file.');
    }
    progress.value = (0, scans.length);
    text = await AiOcr(AiClient(config)).read(
      scans,
      onProgress: (done, total) => progress.value = (done, total),
      cancelled: () => cancelled,
    );
  } on Object catch (e) {
    if (!cancelled) {
      messenger.showSnackBar(
        SnackBar(content: Text(e is AiException ? e.message : '$e')),
      );
    }
    text = null;
  } finally {
    if (!cancelled) navigator.pop();
    progress.dispose();
  }
  if (cancelled || text == null || text.trim().isEmpty) return null;
  return text;
}

Future<bool> _askConsent(BuildContext context, AiConfig config) async {
  final l10n = context.l10n;
  final host = Uri.tryParse(config.baseUrl)?.host ?? '';
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('ocr-consent'),
      icon: const Icon(Icons.document_scanner_outlined),
      title: Text(l10n.t('ocrConsentTitle')),
      content: Text(
        '${l10n.t('ocrConsentBody')}${host.isEmpty ? '' : '\n\n$host'}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          key: const ValueKey('ocr-consent-yes'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.t('ocrConsentYes')),
        ),
      ],
    ),
  );
  return ok ?? false;
}
