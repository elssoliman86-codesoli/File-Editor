import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/providers/app_providers.dart';
import '../../core/services/document_export_service.dart';
import '../../data/models/document_record.dart';
import '../../l10n/app_localizations.dart';
import '../../data/models/document_group.dart';
import '../documents/document_actions.dart';
import 'ai_block_view.dart';
import 'ai_client.dart';
import 'ai_config.dart';
import 'ai_planner.dart';
import 'ai_session.dart';
import 'ai_thinking.dart';
import 'ai_web_chat.dart';

/// Route arguments of `/ai-generate`.
class AiRunArgs {
  const AiRunArgs(this.request, {this.assist, this.webChat});
  final AiRequest request;
  final AiAssistTask? assist;

  /// Address of the user's web chat when the helper is switched on.
  final Uri? webChat;
}

/// Runs one generation and shows it: animation while the model plans, a single
/// questions form, then the document being written live, then Save / Share /
/// Edit.
class AiGeneratorPage extends ConsumerStatefulWidget {
  const AiGeneratorPage({
    super.key,
    required this.request,
    this.assist,
    this.webChat,
    this.session,
  });

  final AiRequest request;
  final Uri? webChat;

  /// Set when the AI assistant works on an existing file.
  final AiAssistTask? assist;

  /// Injected by tests.
  final AiSession? session;

  @override
  ConsumerState<AiGeneratorPage> createState() => _AiGeneratorPageState();
}

class _AiGeneratorPageState extends ConsumerState<AiGeneratorPage> {
  late final AiSession _session;
  AiWebChatBridge? _bridge;
  bool _helperNoticeShown = false;
  bool _partialNoticeShown = false;
  final _scroll = ScrollController();
  final _answers = <String, TextEditingController>{};
  DocumentRecord? _record;

  /// The first saved document of a generation; chat edits become derived
  /// files next to it.
  DocumentRecord? _base;
  bool _revised = false;
  bool _needsPersist = true;
  bool _persisting = false;
  bool _working = false;
  String? _persistError;

  @override
  void initState() {
    super.initState();
    if (widget.webChat != null) _bridge = AiWebChatBridge(widget.webChat!);
    _session =
        widget.session ??
        AiSession(
          planner: AiPlanner(AiClient(ref.read(aiConfigProvider))),
          request: widget.request,
          assist: widget.assist,
          helper: _bridge,
        );
    _session.addListener(_onChange);
    _session.start();
  }

  @override
  void dispose() {
    _session
      ..removeListener(_onChange)
      ..cancel();
    _session.dispose();
    _scroll.dispose();
    for (final c in _answers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    final phase = _session.phase;
    if (phase == AiPhase.writing &&
        _session.helperError != null &&
        !_helperNoticeShown) {
      _helperNoticeShown = true;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 7),
          content: Text(
            _session.helperError is AiHelperSkipped
                ? context.l10n.t('aiWebSkipped')
                : '${context.l10n.t('aiWebSkipped')}\n${_session.helperError}',
          ),
        ),
      );
    }
    if (phase == AiPhase.done &&
        _session.partialError != null &&
        !_partialNoticeShown) {
      _partialNoticeShown = true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(
            '${context.l10n.t('aiPartial')}\n${_session.partialError}',
          ),
        ),
      );
    }
    if (phase == AiPhase.writing || phase == AiPhase.finishing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        final max = _scroll.position.maxScrollExtent;
        if (max - _scroll.offset < 420) {
          _scroll.animateTo(
            max,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
          );
        }
      });
    }
    if (phase == AiPhase.done && _needsPersist && !_persisting) _persist();
  }

  Future<void> _persist() async {
    _persisting = true;
    _needsPersist = false;
    try {
      final workspace = ref.read(workspaceProvider);
      final l10n = context.l10n;
      final assist = widget.assist;
      // Assistant results hang under the file they came from. A chat edit of a
      // generated document hangs under the first version.
      final parentId = assist?.sourceId ?? (_revised ? _base?.id : null);
      final label = assist != null
          ? (_session.label.isEmpty ? l10n.t('aiAssistLabel') : _session.label)
          : (_revised ? l10n.t('aiEditLabel') : null);
      // The previous derived version is replaced, the original never is.
      final old = _record;
      if (old != null && old.id != _base?.id) {
        await workspace.remove(old);
        await ref.read(documentsProvider.notifier).refresh();
      }
      final baseTitle = assist != null
          ? baseName(assist.sourceName)
          : widget.request.name;
      final name = uniqueDocumentName(
        ref.read(documentsProvider),
        label == null ? baseTitle : '$label - $baseTitle',
        widget.request.format.extension,
      );
      final record = await _session.persist(
        workspace,
        name,
        parentId: parentId,
        label: label,
      );
      await ref.read(documentsProvider.notifier).refresh();
      if (mounted) {
        setState(() {
          _record = record;
          if (assist == null && !_revised) _base = record;
          _persistError = null;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _persistError = '$e');
    } finally {
      _persisting = false;
    }
  }

  Future<List<int>> _bytes() => File(_record!.originalPath).readAsBytes();

  Future<void> _save() async {
    final record = _record;
    if (record == null) return;
    setState(() => _working = true);
    try {
      final bytes = await _bytes();
      await DocumentExportService(ref.read(storageChannelProvider)).save(
        name: record.name,
        kind: record.kind,
        bytes: Uint8List.fromList(bytes),
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.t('aiSaved'))));
      }
    } on Object catch (e) {
      if (mounted) await showError(context, e);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _share() async {
    final record = _record;
    if (record == null) return;
    try {
      final bytes = await _bytes();
      await DocumentExportService(ref.read(storageChannelProvider))
          .share(record.name, Uint8List.fromList(bytes), record.kind.mimeType);
    } on Object catch (e) {
      if (mounted) await showError(context, e);
    }
  }

  Future<void> _edit() async {
    final l10n = context.l10n;
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.edit_note_rounded),
                  const SizedBox(width: 10),
                  Text(
                    l10n.t('aiEditTitle'),
                    style: Theme.of(dialogContext).textTheme.titleLarge,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('ai-edit-field'),
                controller: controller,
                autofocus: true,
                minLines: 3,
                maxLines: 7,
                decoration: InputDecoration(
                  hintText: l10n.t('aiEditHint'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(l10n.t('cancel')),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('ai-edit-apply'),
                    onPressed: () =>
                        Navigator.pop(dialogContext, controller.text.trim()),
                    icon: const Icon(Icons.auto_fix_high_rounded),
                    label: Text(l10n.t('aiApply')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty) return;
    _needsPersist = true;
    _revised = true;
    await _session.revise(text);
    if (_session.error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.t('aiRevisionFailed'))));
    }
  }

  Future<bool> _confirmLeave() async {
    if (!_session.isBusy) return true;
    final l10n = context.l10n;
    final stop = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.t('aiStopTitle')),
        content: Text(l10n.t('aiStopBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.t('aiKeepGoing')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.t('aiStop')),
          ),
        ],
      ),
    );
    return stop ?? false;
  }

  String _phaseLabel(AppLocalizations l10n) {
    final note = _session.note;
    if (note != null) return l10n.t(note);
    return _basePhaseLabel(l10n);
  }

  String _basePhaseLabel(AppLocalizations l10n) => switch (_session.phase) {
    AiPhase.analyzing => l10n.t('aiAnalyzing'),
    AiPhase.researching => l10n.t('aiResearching'),
    AiPhase.writing => l10n.t('aiWriting'),
    AiPhase.finishing => l10n.t('aiFinishing'),
    AiPhase.done => l10n.t('aiDone'),
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final phase = _session.phase;
    return PopScope(
      canPop: !_session.isBusy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _confirmLeave()) {
          _session.cancel();
          navigator.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: widget.assist == null
              ? Text(widget.request.name)
              : Row(
                  children: [
                    const Icon(Icons.auto_awesome_rounded, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        baseName(widget.assist!.sourceName),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
          actions: [
            if (phase == AiPhase.writing || phase == AiPhase.finishing)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 14),
                child: Center(
                  child: Text(
                    _phaseLabel(l10n),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              ),
          ],
        ),
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: switch (phase) {
            AiPhase.researching when _bridge?.webController != null =>
              _researchingWithChat(l10n),
            AiPhase.analyzing || AiPhase.researching => AiThinking(
              key: ValueKey(phase),
              label: _phaseLabel(l10n),
              sublabel: l10n.t('aiThinkingSub'),
            ),
            AiPhase.asking => _questions(l10n),
            AiPhase.failed => _failed(l10n),
            _ => _paper(l10n),
          },
        ),
        bottomNavigationBar: phase == AiPhase.done ? _actions(l10n) : null,
      ),
    );
  }

  /// While the web chat helper works, its page is shown so the user can see
  /// (and, if needed, fix) what it is doing.
  Widget _researchingWithChat(AppLocalizations l10n) {
    final bridge = _bridge!;
    return Column(
      key: const ValueKey('ai-researching-chat'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          child: ValueListenableBuilder<String>(
            valueListenable: bridge.status,
            builder: (context, key, _) => Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.t(key.isEmpty ? 'aiWebWorking' : key),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                TextButton(
                  onPressed: bridge.skip,
                  child: Text(l10n.t('aiWebSkip')),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: WebViewWidget(controller: bridge.webController!),
            ),
          ),
        ),
      ],
    );
  }

  Widget _failed(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      key: const ValueKey('ai-failed'),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 56, color: scheme.error),
            const SizedBox(height: 14),
            Text(
              l10n.t('aiFailed'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            SelectableText(
              '${_session.error}',
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              children: [
                OutlinedButton.icon(
                  onPressed: () => context.pop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: Text(l10n.t('close')),
                ),
                FilledButton.icon(
                  onPressed: () {
                    _needsPersist = true;
                    _session.start();
                  },
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(l10n.t('retry')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _questions(AppLocalizations l10n) {
    final questions = _session.analysis.questions;
    for (final q in questions) {
      _answers.putIfAbsent(q.id, TextEditingController.new);
    }
    return ListView(
      key: const ValueKey('ai-questions'),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
      children: [
        Row(
          children: [
            const Icon(Icons.quiz_outlined),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l10n.t('aiQuestionsTitle'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(l10n.t('aiQuestionsSub')),
        const SizedBox(height: 16),
        for (final q in questions) ...[
          TextField(
            key: ValueKey('ai-q-${q.id}'),
            controller: _answers[q.id],
            minLines: q.multiline ? 3 : 1,
            maxLines: q.multiline ? 8 : 2,
            decoration: InputDecoration(
              labelText: q.label,
              hintText: q.hint.isEmpty ? null : q.hint,
              alignLabelWithHint: q.multiline,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 6),
        Row(
          children: [
            TextButton(
              onPressed: () => _session.submitAnswers(const {}),
              child: Text(l10n.t('aiSkip')),
            ),
            const Spacer(),
            FilledButton.icon(
              key: const ValueKey('ai-continue'),
              onPressed: () => _session.submitAnswers({
                for (final e in _answers.entries) e.key: e.value.text.trim(),
              }),
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(l10n.t('aiContinue')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _paper(AppLocalizations l10n) {
    final style = _session.style;
    final writing =
        _session.phase == AiPhase.writing ||
        _session.phase == AiPhase.finishing;
    return Directionality(
      textDirection: style.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        key: const ValueKey('ai-paper'),
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          if (writing)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: LinearProgressIndicator(minHeight: 3),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 26),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 14,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: DefaultTextStyle.merge(
              style: const TextStyle(color: Color(0xFF111827)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final block in _session.blocks)
                    _Appear(
                      key: ValueKey(identityHashCode(block)),
                      child: AiBlockView(block: block, style: style),
                    ),
                  if (writing) const _Caret(),
                ],
              ),
            ),
          ),
          if (_persistError != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _persistError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }

  Widget _actions(AppLocalizations l10n) {
    final ready = _record != null && !_working;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('ai-save'),
                onPressed: ready ? _save : null,
                icon: const Icon(Icons.download_rounded),
                label: Text(l10n.t('aiSave')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                key: const ValueKey('ai-share'),
                onPressed: ready ? _share : null,
                icon: const Icon(Icons.ios_share_rounded),
                label: Text(l10n.t('aiShare')),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.outlined(
              key: const ValueKey('ai-edit'),
              tooltip: l10n.t('aiEditRequest'),
              onPressed: _session.isBusy ? null : _edit,
              icon: const Icon(Icons.edit_note_rounded),
            ),
            const SizedBox(width: 4),
            IconButton.outlined(
              key: const ValueKey('ai-open'),
              tooltip: l10n.t('aiOpenInEditor'),
              onPressed: _record == null
                  ? null
                  : () => context.push('/document/${_record!.id}'),
              icon: const Icon(Icons.open_in_new_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fades and slides a new block in.
class _Appear extends StatelessWidget {
  const _Appear({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 14),
          child: child,
        ),
      ),
    );
  }
}

/// A blinking text cursor at the end of the page while the model writes.
class _Caret extends StatefulWidget {
  const _Caret();

  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _c,
      child: Container(
        width: 3,
        height: 20,
        margin: const EdgeInsets.only(top: 4),
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}
