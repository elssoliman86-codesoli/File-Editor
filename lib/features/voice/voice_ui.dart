import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/markdown_preview.dart' show looksRtl;
import '../ai/strategy/ai_task_detector.dart';
import 'voice_services.dart';
import 'voice_text.dart';

/// Reads [text] aloud. A bar with a Stop button stays on screen while it
/// plays; tapping the menu entry again also stops it.
Future<void> readAloud(BuildContext context, WidgetRef ref, String text) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final tts = ref.read(textToSpeechProvider);
  if (tts.speaking.value) {
    await tts.stop();
    messenger.hideCurrentSnackBar();
    return;
  }
  if (text.trim().isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.t('voiceNothing'))));
    return;
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(l10n.t('voiceReading')),
      duration: const Duration(days: 1),
      action: SnackBarAction(
        label: l10n.t('voiceStopReading'),
        onPressed: tts.stop,
      ),
    ),
  );
  try {
    await tts.speak(text);
  } on VoiceException catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(e.message)));
    return;
  } on Object catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$e')));
    return;
  }
  messenger.hideCurrentSnackBar();
}

/// Opens the dictation sheet. [onInsert] gets the text the user accepted.
Future<void> showDictationSheet(
  BuildContext context, {
  required void Function(String text) onInsert,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DictationSheet(onInsert: onInsert),
    ),
  );
}

/// Speak, see the words appear, fix them if needed, then insert them.
class DictationSheet extends ConsumerStatefulWidget {
  const DictationSheet({super.key, required this.onInsert});

  final void Function(String text) onInsert;

  @override
  ConsumerState<DictationSheet> createState() => _DictationSheetState();
}

class _DictationSheetState extends ConsumerState<DictationSheet> {
  final _text = TextEditingController();
  late final Dictation _dictation;
  AiLanguage? _language;
  bool _listening = false;
  bool _wanted = false;
  int _restarts = 0;
  String _base = '';
  String? _error;

  static const _maxRestarts = 40;

  @override
  void initState() {
    super.initState();
    // Kept in a field: `ref` must not be used while the widget is closing.
    _dictation = ref.read(dictationProvider);
  }

  @override
  void dispose() {
    _wanted = false;
    unawaited(_dictation.stop());
    _text.dispose();
    super.dispose();
  }

  AiLanguage get _lang =>
      _language ??
      (Localizations.localeOf(context).languageCode == 'ar'
          ? AiLanguage.ar
          : AiLanguage.en);

  Future<void> _start() async {
    final l10n = context.l10n;
    setState(() => _error = null);
    if (!await _dictation.initialize()) {
      if (mounted) setState(() => _error = l10n.t('voiceUnavailable'));
      return;
    }
    final id = VoiceText.pickLocale(await _dictation.locales(), _lang);
    if (id == null) {
      if (mounted) setState(() => _error = l10n.t('voiceNoLocale'));
      return;
    }
    if (!mounted) return;
    _wanted = true;
    _restarts = 0;
    await _listen(id);
  }

  Future<void> _listen(String id) async {
    _base = _text.text.trimRight();
    setState(() => _listening = true);
    await _dictation.listen(
      localeId: id,
      onResult: (r) {
        if (!mounted) return;
        final joined = _base.isEmpty ? r.text : '$_base ${r.text}';
        _text.value = TextEditingValue(
          text: joined,
          selection: TextSelection.collapsed(offset: joined.length),
        );
        if (r.isFinal) _base = joined;
        setState(() {});
      },
      onEnd: (error) {
        if (!mounted) return;
        if (error != null) {
          _wanted = false;
          setState(() {
            _listening = false;
            _error = error;
          });
        } else if (_wanted && _restarts++ < _maxRestarts) {
          // The recogniser stops at every pause; carry on until told to stop.
          unawaited(_listen(id));
        } else {
          setState(() => _listening = false);
        }
      },
    );
  }

  Future<void> _stop() async {
    _wanted = false;
    await _dictation.stop();
    if (mounted) setState(() => _listening = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final text = _text.text.trim();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.t('voiceDictate'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              l10n.t('voiceNotice'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            SegmentedButton<AiLanguage>(
              key: const ValueKey('dictation-language'),
              segments: const [
                ButtonSegment(value: AiLanguage.ar, label: Text('العربية')),
                ButtonSegment(value: AiLanguage.en, label: Text('English')),
              ],
              selected: {_lang},
              onSelectionChanged: _listening
                  ? null
                  : (s) => setState(() => _language = s.first),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('dictation-text'),
              controller: _text,
              minLines: 3,
              maxLines: 8,
              textDirection:
                  looksRtl(_text.text) ||
                      (_text.text.isEmpty && _lang == AiLanguage.ar)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                hintText: l10n.t('voiceTapToSpeak'),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  key: const ValueKey('dictation-error'),
                  style: TextStyle(color: scheme.error),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('dictation-toggle'),
                  onPressed: _listening ? _stop : _start,
                  style: _listening
                      ? FilledButton.styleFrom(backgroundColor: scheme.error)
                      : null,
                  icon: Icon(
                    _listening ? Icons.stop_rounded : Icons.mic_rounded,
                  ),
                  label: Text(
                    l10n.t(_listening ? 'voiceListening' : 'voiceStart'),
                  ),
                ),
                OutlinedButton(
                  key: const ValueKey('dictation-clear'),
                  onPressed: text.isEmpty
                      ? null
                      : () => setState(() {
                          _text.clear();
                          _base = '';
                        }),
                  child: Text(l10n.t('voiceClear')),
                ),
                FilledButton.tonal(
                  key: const ValueKey('dictation-insert'),
                  onPressed: text.isEmpty
                      ? null
                      : () async {
                          await _stop();
                          widget.onInsert(text);
                          if (context.mounted) Navigator.pop(context);
                        },
                  child: Text(l10n.t('voiceInsert')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
