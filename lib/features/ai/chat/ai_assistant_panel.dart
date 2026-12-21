import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:markdown/markdown.dart' as md;

import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/markdown_preview.dart' show looksRtl;
import '../../documents/document_actions.dart' show startAiGenerator;
import '../ai_edit_diff.dart';
import '../preferences/ai_preferences.dart';
import '../preferences/ai_preferences_sheet.dart';
import '../strategy/ai_task_detector.dart';
import 'ai_chat_controller.dart';
import 'ai_chat_message.dart';
import 'ai_code_highlight.dart';
import 'ai_custom_commands.dart';
import 'ai_document_handle.dart';
import 'ai_retriever.dart';

/// Wraps an editor and, when [open], shows the assistant next to it (a side
/// panel on wide screens, a bottom panel on phones). The document stays
/// visible and editable the whole time.
class AiAssistantHost extends ConsumerStatefulWidget {
  const AiAssistantHost({
    required this.open,
    required this.handle,
    required this.onClose,
    required this.child,
    super.key,
  });

  final bool open;
  final AiDocumentHandle handle;
  final VoidCallback onClose;
  final Widget child;

  @override
  ConsumerState<AiAssistantHost> createState() => _AiAssistantHostState();
}

class _AiAssistantHostState extends ConsumerState<AiAssistantHost> {
  bool _expanded = false;

  static const sideBreakpoint = 840.0;
  static const sideWidth = 400.0;

  @override
  Widget build(BuildContext context) {
    final controller =
        ref.watch(aiAssistantRegistryProvider).of(widget.handle.key)
          ..attach(widget.handle);
    final panel = AiAssistantPanel(
      controller: controller,
      onClose: widget.onClose,
      expanded: _expanded,
      onToggleExpand: () => setState(() => _expanded = !_expanded),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= sideBreakpoint) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: widget.child),
              if (widget.open)
                SizedBox(
                  width: sideWidth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(
                          color: Theme.of(context).dividerColor,
                        ),
                      ),
                    ),
                    child: panel,
                  ),
                ),
            ],
          );
        }
        final height = widget.open
            ? (box.maxHeight * (_expanded ? .88 : .5)).clamp(230.0, 620.0)
            : 0.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: widget.child),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: height > box.maxHeight ? box.maxHeight : height,
              clipBehavior: Clip.hardEdge,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  top: BorderSide(color: Theme.of(context).dividerColor),
                ),
              ),
              child: OverflowBox(
                alignment: Alignment.topCenter,
                minHeight: 0,
                maxHeight: widget.open ? height : 0,
                child: widget.open ? panel : const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The conversation, quick actions and composer.
class AiAssistantPanel extends ConsumerStatefulWidget {
  const AiAssistantPanel({
    required this.controller,
    required this.onClose,
    required this.expanded,
    required this.onToggleExpand,
    super.key,
  });

  final AiAssistantController controller;
  final VoidCallback onClose;
  final bool expanded;
  final VoidCallback onToggleExpand;

  @override
  ConsumerState<AiAssistantPanel> createState() => _AiAssistantPanelState();
}

class _AiAssistantPanelState extends ConsumerState<AiAssistantPanel> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  bool _stick = true;
  bool _revising = false;

  AiAssistantController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      _stick = p.maxScrollExtent - p.pixels < 90;
    });
    c.addListener(_follow);
  }

  @override
  void didUpdateWidget(covariant AiAssistantPanel old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_follow);
      widget.controller.addListener(_follow);
    }
  }

  @override
  void dispose() {
    c.removeListener(_follow);
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    if (!mounted || !_stick) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send({String? text, AiTask? task, AiIntent? intent}) async {
    final value = (text ?? _text.text).trim();
    if (value.isEmpty || c.busy) return;
    final revising = _revising;
    setState(() {
      _text.clear();
      _revising = false;
      _stick = true;
    });
    await c.send(
      value,
      task: task,
      intent: intent ?? (revising ? AiIntent.edit : null),
    );
  }

  Future<void> _translate() async {
    final l10n = context.l10n;
    final h = c.handle;
    var toEnglish = true;
    if (h != null) {
      final items = await h.read();
      final sample = items.map((i) => i.text).join(' ');
      toEnglish = AiTaskDetector.languageOf(sample) == AiLanguage.ar;
    }
    await _send(
      text: l10n.t(toEnglish ? 'aiQuickTranslateToEn' : 'aiQuickTranslateToAr'),
      task: AiTask.translation,
    );
  }

  void _toast(String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), duration: const Duration(seconds: 3)),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final canEdit = c.handle?.canEdit ?? false;
          return Column(
            children: [
              _header(l10n, scheme),
              Expanded(
                child: c.messages.isEmpty
                    ? _empty(l10n, scheme, canEdit)
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                        itemCount: c.messages.length,
                        itemBuilder: (context, i) => _bubble(
                          c.messages[i],
                          isLast: i == c.messages.length - 1,
                        ),
                      ),
              ),
              _selectionBar(l10n, scheme),
              _commandRow(l10n),
              _quickActions(l10n),
              _composer(l10n, scheme, canEdit),
            ],
          );
        },
      ),
    );
  }

  Widget _header(AppLocalizations l10n, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 4, 0),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_rounded, color: scheme.primary, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.t('aiAssistant'),
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                Text(
                  c.handle?.name ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          PopupMenuButton<int>(
            key: const ValueKey('ai-mode-menu'),
            tooltip: l10n.t('aiMode'),
            icon: Icon(
              aiModeIcon(
                c.modeOverride ?? ref.watch(aiPreferencesProvider).mode,
              ),
            ),
            // -1 is "use my preferences"; the others index AiResponseMode.
            onSelected: (v) =>
                c.setMode(v < 0 ? null : AiResponseMode.values[v]),
            itemBuilder: (_) => [
              CheckedPopupMenuItem<int>(
                value: -1,
                checked: c.modeOverride == null,
                child: Text(l10n.t('aiModeAuto')),
              ),
              for (final mode in AiResponseMode.values)
                CheckedPopupMenuItem<int>(
                  value: mode.index,
                  checked: c.modeOverride == mode,
                  child: Text(aiModeLabel(l10n, mode)),
                ),
            ],
          ),
          IconButton(
            key: const ValueKey('ai-cmd-add'),
            tooltip: l10n.t('aiCmdNew'),
            icon: const Icon(Icons.bolt_rounded),
            onPressed: () => _commandDialog(),
          ),
          IconButton(
            key: const ValueKey('ai-prefs-button'),
            tooltip: l10n.t('aiPrefs'),
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => showAiPreferencesSheet(context),
          ),
          if (c.messages.isNotEmpty)
            IconButton(
              tooltip: l10n.t('aiClearChat'),
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: c.clear,
            ),
          IconButton(
            tooltip: l10n.t(widget.expanded ? 'aiCollapse' : 'aiExpand'),
            icon: Icon(
              widget.expanded
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_up_rounded,
            ),
            onPressed: widget.onToggleExpand,
          ),
          IconButton(
            tooltip: l10n.t('close'),
            icon: const Icon(Icons.close_rounded),
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
  }

  Widget _empty(AppLocalizations l10n, ColorScheme scheme, bool canEdit) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_awesome_rounded,
              size: 36,
              color: scheme.primary.withValues(alpha: .7),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.t('aiPanelEmpty'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (!canEdit) ...[
              const SizedBox(height: 10),
              Text(
                l10n.t('aiReadOnly'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _quickActions(AppLocalizations l10n) {
    final canEdit = c.handle?.canEdit ?? false;
    Widget chip(String key, IconData icon, VoidCallback run) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: ActionChip(
        avatar: Icon(icon, size: 16),
        label: Text(l10n.t(key)),
        visualDensity: VisualDensity.compact,
        onPressed: c.busy ? null : run,
      ),
    );
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          chip(
            'aiQuickSummarize',
            Icons.short_text_rounded,
            () => _send(
              text: l10n.t('aiQuickSummarizeText'),
              task: AiTask.summarization,
              intent: AiIntent.ask,
            ),
          ),
          chip('aiQuickTranslate', Icons.translate_rounded, _translate),
          chip(
            'aiQuickExplain',
            Icons.lightbulb_outline_rounded,
            () => _send(
              text: l10n.t('aiQuickExplainText'),
              task: AiTask.explanation,
              intent: AiIntent.ask,
            ),
          ),
          if (canEdit) ...[
            chip(
              'aiQuickProofread',
              Icons.spellcheck_rounded,
              () => _send(
                text: l10n.t('aiQuickProofreadText'),
                task: AiTask.rewriting,
                intent: AiIntent.edit,
              ),
            ),
            chip(
              'aiQuickRewrite',
              Icons.auto_fix_high_rounded,
              () => _send(
                text: l10n.t('aiQuickRewriteText'),
                task: AiTask.rewriting,
                intent: AiIntent.edit,
              ),
            ),
            chip(
              'aiQuickContinue',
              Icons.edit_note_rounded,
              () => _send(
                text: l10n.t('aiQuickContinueText'),
                task: AiTask.general,
                intent: AiIntent.edit,
              ),
            ),
          ],
          if (canEdit)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ActionChip(
                key: const ValueKey('ai-translate-doc'),
                avatar: const Icon(Icons.g_translate_rounded, size: 16),
                label: Text(l10n.t('aiTranslateDoc')),
                visualDensity: VisualDensity.compact,
                onPressed: c.busy
                    ? null
                    : () => _send(
                        text: l10n.t('aiTranslateDocText'),
                        task: AiTask.translation,
                        intent: AiIntent.edit,
                      ),
              ),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: ActionChip(
              key: const ValueKey('ai-suggest'),
              avatar: const Icon(Icons.tips_and_updates_outlined, size: 16),
              label: Text(l10n.t('aiSuggest')),
              visualDensity: VisualDensity.compact,
              onPressed: c.busy ? null : c.suggest,
            ),
          ),
          if (c.handle?.insertAtCursor != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ActionChip(
                key: const ValueKey('ai-complete'),
                avatar: const Icon(Icons.edit_note_rounded, size: 16),
                label: Text(l10n.t('aiComplete')),
                visualDensity: VisualDensity.compact,
                onPressed: c.busy ? null : c.complete,
              ),
            ),
        ],
      ),
    );
  }

  /// The user's own commands: tap to run, long-press to edit.
  Widget _commandRow(AppLocalizations l10n) {
    final commands = ref.watch(aiCustomCommandsProvider);
    if (commands.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final command in commands)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: GestureDetector(
                onLongPress: () => _commandDialog(command),
                child: ActionChip(
                  key: ValueKey('ai-cmd-${command.id}'),
                  avatar: const Icon(Icons.bolt_rounded, size: 16),
                  label: Text(command.name),
                  visualDensity: VisualDensity.compact,
                  onPressed: c.busy
                      ? null
                      : () => _send(
                          text: command.prompt,
                          intent: command.edit ? AiIntent.edit : AiIntent.ask,
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Creates, edits or deletes one of the user's saved commands.
  Future<void> _commandDialog([AiCustomCommand? existing]) => showDialog<void>(
    context: context,
    builder: (_) => _CommandDialog(
      existing: existing,
      notifier: ref.read(aiCustomCommandsProvider.notifier),
    ),
  );

  /// Shows what is selected in the editor with one-tap actions for it.
  Widget _selectionBar(AppLocalizations l10n, ColorScheme scheme) {
    final h = c.handle;
    final read = h?.selectedText;
    if (h == null || read == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: h.selectionChanges ?? c,
      builder: (context, _) {
        final text = read().trim();
        if (text.isEmpty) return const SizedBox.shrink();
        final preview = text.replaceAll(RegExp(r'\s+'), ' ');
        final canEdit = h.canEdit;
        final toEnglish = AiTaskDetector.languageOf(text) == AiLanguage.ar;
        Widget action(
          String key,
          IconData icon,
          String message,
          AiTask task,
          AiIntent intent,
        ) => ActionChip(
          key: ValueKey('ai-sel-$key'),
          avatar: Icon(icon, size: 16),
          label: Text(
            l10n.t('aiSel${key[0].toUpperCase()}${key.substring(1)}'),
          ),
          visualDensity: VisualDensity.compact,
          onPressed: c.busy
              ? null
              : () => _send(text: message, task: task, intent: intent),
        );
        return Container(
          key: const ValueKey('ai-selection-bar'),
          margin: const EdgeInsets.fromLTRB(12, 2, 12, 4),
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.text_fields_rounded,
                    size: 16,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      preview.length > 70
                          ? '${preview.substring(0, 70)}…'
                          : preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: looksRtl(preview)
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                children: [
                  action(
                    'explain',
                    Icons.lightbulb_outline_rounded,
                    l10n.t('aiSelExplainText'),
                    AiTask.explanation,
                    AiIntent.ask,
                  ),
                  ActionChip(
                    key: const ValueKey('ai-sel-translate'),
                    avatar: const Icon(Icons.translate_rounded, size: 16),
                    label: Text(l10n.t('aiSelTranslate')),
                    visualDensity: VisualDensity.compact,
                    onPressed: c.busy
                        ? null
                        : () => _send(
                            text: l10n.t(
                              toEnglish
                                  ? 'aiSelTranslateToEn'
                                  : 'aiSelTranslateToAr',
                            ),
                            task: AiTask.translation,
                            intent: canEdit ? AiIntent.edit : AiIntent.ask,
                          ),
                  ),
                  if (canEdit) ...[
                    action(
                      'rewrite',
                      Icons.auto_fix_high_rounded,
                      l10n.t('aiSelRewriteText'),
                      AiTask.rewriting,
                      AiIntent.edit,
                    ),
                    action(
                      'fix',
                      Icons.spellcheck_rounded,
                      l10n.t('aiSelFixText'),
                      AiTask.rewriting,
                      AiIntent.edit,
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _composer(AppLocalizations l10n, ColorScheme scheme, bool canEdit) {
    final rtl = _text.text.trim().isEmpty ? null : looksRtl(_text.text);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
      child: Column(
        children: [
          if (canEdit)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(
                spacing: 6,
                children: [
                  for (final (intent, key) in <(AiIntent?, String)>[
                    (null, 'aiIntentAuto'),
                    (AiIntent.ask, 'aiIntentAsk'),
                    (AiIntent.edit, 'aiIntentEdit'),
                  ])
                    ChoiceChip(
                      key: ValueKey('ai-intent-${intent?.name ?? 'auto'}'),
                      label: Text(l10n.t(key)),
                      visualDensity: VisualDensity.compact,
                      selected: c.intentOverride == intent,
                      onSelected: (_) => c.setIntent(intent),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('ai-composer'),
                  controller: _text,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 5,
                  textDirection: rtl == null
                      ? null
                      : (rtl ? TextDirection.rtl : TextDirection.ltr),
                  textInputAction: TextInputAction.newline,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: l10n.t(
                      _revising ? 'aiReviseHint' : 'aiPanelHint',
                    ),
                    isDense: true,
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              c.busy
                  ? IconButton.filledTonal(
                      key: const ValueKey('ai-stop'),
                      tooltip: l10n.t('aiStop'),
                      onPressed: c.stop,
                      icon: const Icon(Icons.stop_rounded),
                    )
                  : IconButton.filled(
                      key: const ValueKey('ai-send'),
                      onPressed: _text.text.trim().isEmpty ? null : _send,
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
            ],
          ),
        ],
      ),
    );
  }

  // -- messages ------------------------------------------------------------

  String _time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _bubble(AiChatMessage m, {required bool isLast}) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final rtl = looksRtl(m.text);
    final maxWidth = MediaQuery.sizeOf(context).width * .92;
    final body = m.isUser
        ? SelectableText(
            m.text,
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            style: TextStyle(color: scheme.onPrimaryContainer, height: 1.5),
          )
        : _assistantBody(m, rtl, scheme, l10n);
    return Align(
      alignment: m.isUser
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        constraints: BoxConstraints(maxWidth: maxWidth > 560 ? 560 : maxWidth),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        decoration: BoxDecoration(
          color: m.isUser
              ? scheme.primaryContainer
              : m.error
              ? scheme.errorContainer.withValues(alpha: .5)
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            body,
            const SizedBox(height: 4),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                _time(m.time),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: .7),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _assistantBody(
    AiChatMessage m,
    bool rtl,
    ColorScheme scheme,
    AppLocalizations l10n,
  ) {
    final children = <Widget>[];
    if (m.notConfigured) {
      children.addAll([
        Text(l10n.t('aiNotConfigured')),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: () => context.push('/ai-settings'),
          child: Text(l10n.t('aiOpenSettings')),
        ),
      ]);
    } else if (m.hint == AiHint.needsText) {
      children.add(Text(l10n.t('aiNeedsText')));
    } else if (m.hint == AiHint.generator) {
      children.addAll([
        Text(l10n.t('aiDocRequest')),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: () => startAiGenerator(context, ref),
          icon: const Icon(Icons.auto_awesome_rounded),
          label: Text(l10n.t('aiOpenGenerator')),
        ),
      ]);
    } else if (m.error) {
      children.addAll([
        SelectableText(
          m.text,
          style: TextStyle(color: scheme.onErrorContainer),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: c.busy ? null : c.regenerate,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(l10n.t('retry')),
          ),
        ),
      ]);
    } else {
      if (m.streaming && m.text.isEmpty) {
        children.add(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Text(
                m.status.isEmpty
                    ? l10n.t('aiWriting')
                    : '${l10n.t(m.translating ? 'aiTranslatingPart' : 'aiReadingPart')} ${m.status}',
              ),
            ],
          ),
        );
      } else if (m.text.isNotEmpty) {
        children.add(
          Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: MarkdownBody(
              data: m.text,
              selectable: true,
              extensionSet: md.ExtensionSet.gitHubFlavored,
              styleSheet: _markdownStyle(scheme),
              builders: {'pre': _CodeBlockBuilder(scheme, l10n, _toast)},
              onTapLink: (_, href, _) {
                if (href != null) Clipboard.setData(ClipboardData(text: href));
              },
            ),
          ),
        );
      }
      if (m.completion.isNotEmpty) {
        children.add(_completionCard(m, rtl, scheme, l10n));
      }
      if (m.tips.isNotEmpty) {
        children.add(_tipsCard(m, scheme, l10n));
      }
      if (m.sources.isNotEmpty && !m.streaming) {
        children
          ..add(const SizedBox(height: 6))
          ..add(_sources(m, l10n, scheme));
      }
      final proposal = m.proposal;
      if (proposal != null) {
        children
          ..add(const SizedBox(height: 8))
          ..add(_proposalCard(m, proposal, l10n, scheme));
      }
      if (!m.streaming && m.text.trim().isNotEmpty && proposal == null) {
        children
          ..add(const SizedBox(height: 4))
          ..add(_answerActions(m, l10n));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  MarkdownStyleSheet _markdownStyle(ColorScheme scheme) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium?.copyWith(height: 1.55);
    return MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      listBullet: body,
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        backgroundColor: scheme.surfaceContainerHighest,
      ),
      blockquoteDecoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(8),
      ),
      tableBorder: TableBorder.all(color: scheme.outlineVariant),
      tableCellsPadding: const EdgeInsets.all(6),
    );
  }

  /// A continuation of the text at the cursor, to take or leave.
  Widget _completionCard(
    AiChatMessage m,
    bool rtl,
    ColorScheme scheme,
    AppLocalizations l10n,
  ) {
    final pending = m.completionState == AiProposalState.pending;
    final canInsert = c.handle?.insertAtCursor != null;
    return Container(
      key: const ValueKey('ai-completion'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.t('aiCompletion'),
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 4),
          SelectableText(
            m.completion.trim(),
            textDirection: looksRtl(m.completion)
                ? TextDirection.rtl
                : TextDirection.ltr,
            style: const TextStyle(height: 1.6),
          ),
          const SizedBox(height: 6),
          if (pending)
            Wrap(
              spacing: 8,
              children: [
                if (canInsert)
                  FilledButton.icon(
                    key: const ValueKey('ai-completion-accept'),
                    onPressed: () => c.acceptCompletion(m),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(l10n.t('aiAccept')),
                  ),
                OutlinedButton(
                  key: const ValueKey('ai-completion-reject'),
                  onPressed: () => c.dismissCompletion(m),
                  child: Text(l10n.t('aiReject')),
                ),
                TextButton.icon(
                  key: const ValueKey('ai-completion-again'),
                  onPressed: c.busy
                      ? null
                      : () {
                          c.dismissCompletion(m);
                          c.complete();
                        },
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l10n.t('aiAnother')),
                ),
              ],
            )
          else
            Text(
              l10n.t(
                m.completionState == AiProposalState.applied
                    ? 'aiApplied'
                    : 'aiRejected',
              ),
              style: Theme.of(context).textTheme.labelSmall,
            ),
        ],
      ),
    );
  }

  /// Suggested improvements: tap one to run it as an edit for approval.
  Widget _tipsCard(AiChatMessage m, ColorScheme scheme, AppLocalizations l10n) {
    final canEdit = c.handle?.canEdit ?? false;
    return Column(
      key: const ValueKey('ai-tips'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.t('aiSuggestions'),
          style: Theme.of(context).textTheme.labelSmall,
        ),
        for (var i = 0; i < m.tips.length; i++)
          if (!m.tips[i].dismissed)
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 4, 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      m.tips[i].text,
                      textDirection: looksRtl(m.tips[i].text)
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                    ),
                  ),
                  if (canEdit && !m.tips[i].applied)
                    TextButton(
                      key: ValueKey('ai-tip-apply-$i'),
                      onPressed: c.busy ? null : () => c.applyTip(m, i),
                      child: Text(l10n.t('aiApply')),
                    ),
                  if (m.tips[i].applied)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.check_rounded, size: 18),
                    )
                  else
                    IconButton(
                      key: ValueKey('ai-tip-dismiss-$i'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => c.dismissTip(m, i),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  /// The paragraphs (and PDF pages) an answer rests on. Tapping one shows
  /// the text it came from.
  Widget _sources(AiChatMessage m, AppLocalizations l10n, ColorScheme scheme) {
    return Wrap(
      spacing: 6,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '${l10n.t('aiSources')}:',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        for (final source in m.sources)
          ActionChip(
            key: ValueKey('ai-source-${source.paragraph.number}'),
            label: Text(source.paragraph.label),
            avatar: const Icon(Icons.format_quote_rounded, size: 14),
            visualDensity: VisualDensity.compact,
            onPressed: () => _showSource(source, l10n),
          ),
      ],
    );
  }

  void _showSource(AiSource source, AppLocalizations l10n) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${l10n.t('aiParagraph')} ${source.paragraph.label}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: SelectableText(
                    source.paragraph.text,
                    textDirection: looksRtl(source.paragraph.text)
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    style: const TextStyle(height: 1.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _answerActions(AiChatMessage m, AppLocalizations l10n) {
    final canEdit = c.handle?.canEdit ?? false;
    final last = c.messages.isNotEmpty && identical(c.messages.last, m);
    return Wrap(
      spacing: 2,
      children: [
        _small(Icons.copy_rounded, l10n.t('aiCopy'), () async {
          await Clipboard.setData(ClipboardData(text: m.text));
          _toast(l10n.t('aiCopied'));
        }),
        if (canEdit && m.intent != AiIntent.edit)
          _small(Icons.south_rounded, l10n.t('aiInsert'), () async {
            final done = await c.insertAnswer(m);
            if (done) _toast(l10n.t('aiInserted'));
          }),
        if (last && !c.busy)
          _small(Icons.refresh_rounded, l10n.t('aiRegenerate'), c.regenerate),
      ],
    );
  }

  Widget _small(IconData icon, String tooltip, VoidCallback onTap) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      onPressed: onTap,
      icon: Icon(icon),
    );
  }

  Widget _proposalCard(
    AiChatMessage m,
    AiProposal proposal,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final grouped = proposal.groups.isNotEmpty;
    final shown = proposal.changes.take(6).toList();
    final more = proposal.changes.length - shown.length;
    Widget state(String key, IconData icon, {Color? color}) => Row(
      children: [
        Icon(icon, size: 18, color: color ?? scheme.primary),
        const SizedBox(width: 6),
        Expanded(child: Text(l10n.t(key))),
      ],
    );
    final footer = switch (proposal.state) {
      AiProposalState.pending => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          FilledButton.icon(
            key: const ValueKey('ai-apply'),
            onPressed: grouped && proposal.acceptedCount == 0
                ? null
                : () async {
                    final ok = await c.apply(m);
                    if (!ok && mounted) _toast(l10n.t('aiStale'));
                  },
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(
              grouped
                  ? '${l10n.t('aiApply')} (${proposal.acceptedCount}/${proposal.groups.length})'
                  : l10n.t('aiApply'),
            ),
          ),
          OutlinedButton(
            key: const ValueKey('ai-reject'),
            onPressed: () => c.reject(m),
            child: Text(l10n.t('aiReject')),
          ),
          TextButton(
            key: const ValueKey('ai-revise'),
            onPressed: () {
              setState(() => _revising = true);
              _focus.requestFocus();
            },
            child: Text(l10n.t('aiRevise')),
          ),
        ],
      ),
      AiProposalState.applied => Row(
        children: [
          Expanded(child: state('aiApplied', Icons.check_circle_rounded)),
          TextButton(
            key: const ValueKey('ai-undo'),
            onPressed: () => c.undo(m),
            child: Text(l10n.t('undo')),
          ),
        ],
      ),
      AiProposalState.rejected => state(
        'aiRejected',
        Icons.cancel_outlined,
        color: scheme.outline,
      ),
      AiProposalState.superseded => state(
        'aiSuperseded',
        Icons.history_rounded,
        color: scheme.outline,
      ),
      AiProposalState.stale => state(
        'aiStale',
        Icons.warning_amber_rounded,
        color: scheme.error,
      ),
      AiProposalState.undone => state(
        'aiUndone',
        Icons.undo_rounded,
        color: scheme.outline,
      ),
    };
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.t('aiProposal'),
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: scheme.primary, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          if (grouped)
            for (var i = 0; i < proposal.groups.length; i++)
              _groupTile(m, proposal, i, l10n, scheme)
          else ...[
            for (final change in shown) _changeTile(change, scheme),
            if (more > 0)
              Text('+$more', style: Theme.of(context).textTheme.bodySmall),
          ],
          if (proposal.skipped > 0)
            Text(
              '${l10n.t('aiSkippedOps')}: ${proposal.skipped}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          footer,
        ],
      ),
    );
  }

  /// One operation of a proposal with a checkbox: the user keeps or drops
  /// each change on its own before applying.
  Widget _groupTile(
    AiChatMessage m,
    AiProposal proposal,
    int index,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final group = proposal.groups[index];
    final pending = proposal.state == AiProposalState.pending;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: scheme.surfaceContainerLow,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            key: ValueKey('ai-change-$index'),
            value: group.accepted,
            visualDensity: VisualDensity.compact,
            onChanged: pending
                ? (v) => c.setChangeAccepted(m, index, v ?? false)
                : null,
          ),
          Expanded(
            child: Opacity(
              opacity: group.accepted ? 1 : .45,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8, top: 6),
                child: Column(
                  children: [
                    for (final change in group.changes.take(3))
                      _changeTile(change, scheme),
                    if (group.changes.length > 3)
                      Text(
                        '+${group.changes.length - 3}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _changeTile(AiChange change, ColorScheme scheme) {
    final (icon, color) = switch (change.kind) {
      AiChangeKind.added => (Icons.add_circle_outline_rounded, Colors.green),
      AiChangeKind.removed => (
        Icons.remove_circle_outline_rounded,
        scheme.error,
      ),
      AiChangeKind.modified => (Icons.edit_outlined, scheme.primary),
    };
    String clip(String s) => s.length > 160 ? '${s.substring(0, 160)}…' : s;
    final after = change.after.isNotEmpty ? change.after : change.note;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (change.before.isNotEmpty)
                  _diffLine(
                    clip(change.before),
                    scheme.error.withValues(alpha: .10),
                    TextStyle(
                      decoration:
                          after.isNotEmpty ||
                              change.kind == AiChangeKind.removed
                          ? TextDecoration.lineThrough
                          : null,
                      color: scheme.onSurfaceVariant,
                      fontSize: 12.5,
                    ),
                  ),
                if (after.isNotEmpty)
                  _diffLine(
                    clip(after),
                    Colors.green.withValues(alpha: .12),
                    const TextStyle(fontSize: 13.5),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _diffLine(String text, Color background, TextStyle style) {
  return Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 2),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: style,
      textDirection: looksRtl(text) ? TextDirection.rtl : TextDirection.ltr,
    ),
  );
}

/// Fenced code in answers: monospace, always left-to-right, highlighted,
/// with a copy button.
class _CodeBlockBuilder extends MarkdownElementBuilder {
  _CodeBlockBuilder(this.scheme, this.l10n, this.toast);
  final ColorScheme scheme;
  final AppLocalizations l10n;
  final void Function(String) toast;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent.replaceAll(RegExp(r'\n$'), '');
    final base = TextStyle(
      fontFamily: 'monospace',
      fontSize: 12.5,
      height: 1.45,
      color: scheme.onSurface,
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        children: [
          Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 12, 40, 12),
              child: SelectableText.rich(
                TextSpan(
                  children: AiCodeHighlight.spans(
                    code,
                    base: base,
                    scheme: scheme,
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            end: 0,
            child: IconButton(
              tooltip: l10n.t('aiCopy'),
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.copy_rounded),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                toast(l10n.t('aiCopied'));
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The form for one custom command. It owns its text controllers so they live
/// exactly as long as the dialog (including its closing animation).
class _CommandDialog extends StatefulWidget {
  const _CommandDialog({required this.existing, required this.notifier});

  final AiCustomCommand? existing;
  final AiCustomCommandsController notifier;

  @override
  State<_CommandDialog> createState() => _CommandDialogState();
}

class _CommandDialogState extends State<_CommandDialog> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _prompt = TextEditingController(
    text: widget.existing?.prompt ?? '',
  );
  late bool _edit = widget.existing?.edit ?? false;

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final existing = widget.existing;
    return AlertDialog(
      title: Text(l10n.t(existing == null ? 'aiCmdNew' : 'aiCmdEditTitle')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('ai-cmd-name'),
              controller: _name,
              maxLength: 30,
              decoration: InputDecoration(labelText: l10n.t('aiCmdName')),
            ),
            TextField(
              key: const ValueKey('ai-cmd-prompt'),
              controller: _prompt,
              minLines: 3,
              maxLines: 6,
              decoration: InputDecoration(
                labelText: l10n.t('aiCmdPrompt'),
                hintText: l10n.t('aiCmdPromptHint'),
              ),
            ),
            SwitchListTile(
              key: const ValueKey('ai-cmd-edit'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.t('aiCmdEdits')),
              value: _edit,
              onChanged: (v) => setState(() => _edit = v),
            ),
          ],
        ),
      ),
      actions: [
        if (existing != null)
          TextButton(
            key: const ValueKey('ai-cmd-delete'),
            onPressed: () {
              widget.notifier.remove(existing.id);
              Navigator.pop(context);
            },
            child: Text(l10n.t('aiCmdDelete')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          key: const ValueKey('ai-cmd-save'),
          onPressed: () {
            final name = _name.text.trim();
            final prompt = _prompt.text.trim();
            if (name.isEmpty || prompt.isEmpty) return;
            widget.notifier.upsert(
              AiCustomCommand(
                id: existing?.id ?? AiCustomCommandsController.newId(),
                name: name,
                prompt: prompt,
                edit: _edit,
              ),
            );
            Navigator.pop(context);
          },
          child: Text(l10n.t('aiCmdSave')),
        ),
      ],
    );
  }
}
