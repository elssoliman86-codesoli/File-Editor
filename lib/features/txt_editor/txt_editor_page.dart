import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arabic_text/arabic_text.dart';
import 'package:document_core/document_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:txt_engine/txt_engine.dart';

import '../../core/providers/app_providers.dart';
import '../../core/services/document_export_service.dart';
import '../../core/services/document_saver.dart';
import '../../core/settings/settings_controller.dart';
import '../../shared/widgets/text_size_button.dart';
import '../../core/services/html_export.dart';
import '../../data/models/document_record.dart';
import '../../data/models/editor_session.dart';
import '../../data/repositories/workspace_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/auto_hide_chrome.dart';
import '../../shared/widgets/markdown_preview.dart';
import '../../shared/widgets/search_replace_bar.dart';
import '../ai/ai_edit_adapters.dart';
import '../ai/chat/ai_assistant_panel.dart';
import '../ai/chat/ai_document_handle.dart';
import '../documents/version_history_sheet.dart';
import '../voice/voice_ui.dart';

class TxtEditorPage extends ConsumerStatefulWidget {
  const TxtEditorPage({required this.record, super.key});
  final DocumentRecord record;

  @override
  ConsumerState<TxtEditorPage> createState() => _TxtEditorPageState();
}

class _TxtEditorPageState extends ConsumerState<TxtEditorPage> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  final _nameController = TextEditingController();
  final _focus = FocusNode();
  final _chrome = ChromeController();
  final _history = _TextHistory();
  EditorSession? _session;
  Timer? _autosave;
  Timer? _statsTimer;
  Timer? _renameTimer;
  final _stats = ValueNotifier<TextStatistics>(TextStatistics.from(''));
  bool _preview = false;
  bool _aiOpen = false;
  Object? _loadError;
  String _encoding = 'utf-8';
  String _eol = '\n';
  bool _bom = false;
  bool _rtl = true;
  bool _wrap = true;
  bool _search = false;
  bool _dirty = false;
  bool _saving = false;
  int _historyVersion = 0;

  bool get _isMarkdown => widget.record.kind == DocumentKind.markdown;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.record.name;
    _focus.addListener(_syncChrome);
    _chrome.show();
    _load();
  }

  /// The top bar stays while typing or searching and fades when only reading.
  void _syncChrome() {
    _chrome.frozen = _focus.hasFocus || _search;
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final session = await ref
          .read(workspaceProvider)
          .loadSession(widget.record);
      if (!mounted) return;
      _session = session;
      _textController.text = session.text;
      _encoding = session.record.encoding;
      _eol = session.record.eol;
      _history.reset(session.text);
      _stats.value = TextStatistics.from(session.text);
      // An existing Markdown file opens rendered; a brand-new one opens for editing.
      _preview =
          _isMarkdown && !widget.record.dirty && session.text.trim().isNotEmpty;
      _textController.addListener(_onEdit);
      setState(() {});
      _schedule();
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  void _onEdit() {
    if (!_dirty) setState(() => _dirty = true);
    _historyVersion++;
    // Statistics are recomputed once typing pauses instead of on every key.
    _statsTimer?.cancel();
    _statsTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) _stats.value = TextStatistics.from(_textController.text);
    });
    if (_historyVersion % 8 == 0) _history.push(_textController.text);
    _schedule();
  }

  void _schedule() {
    _autosave?.cancel();
    _autosave = Timer(const Duration(seconds: 5), _saveRecovery);
  }

  Future<void> _saveRecovery() async {
    if (_session == null) return;
    await ref
        .read(workspaceProvider)
        .saveRecovery(
          _session!.record,
          text: _textController.text,
          encoding: _encoding,
          eol: _eol,
        );
  }

  @override
  void dispose() {
    _autosave?.cancel();
    _statsTimer?.cancel();
    if (_renameTimer?.isActive ?? false) {
      _renameTimer!.cancel();
      unawaited(
        ref.read(workspaceProvider).rename(widget.record, _nameController.text),
      );
    }
    if (_session != null) unawaited(_saveRecovery());
    _focus.removeListener(_syncChrome);
    _chrome.dispose();
    _focus.dispose();
    _textController.dispose();
    _scrollController.dispose();
    _nameController.dispose();
    _stats.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fontSize = ref.watch(settingsProvider).editorFontSize;
    if (_loadError != null)
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('${l10n.t('errorOpen')}\n$_loadError')),
      );
    if (_session == null)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _saveRecovery();
        if (context.mounted) Navigator.pop(context);
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true):
              _saveTxt,
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
              setState(() => _search = true),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: AutoHideBar(
              controller: _chrome,
              bar: _buildAppBar(l10n),
              reserveSpace: true,
              child: SafeArea(
                child: Column(
                  children: [
                    if (_isMarkdown)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: false,
                              icon: const Icon(Icons.edit_outlined),
                              label: Text(l10n.t('edit')),
                            ),
                            ButtonSegment(
                              value: true,
                              icon: const Icon(Icons.visibility_outlined),
                              label: Text(l10n.t('preview')),
                            ),
                          ],
                          selected: {_preview},
                          onSelectionChanged: (value) =>
                              setState(() => _preview = value.first),
                        ),
                      ),
                    if (_search && !_preview)
                      SearchReplaceBar(
                        source: _textController.text,
                        onChanged: (_) {},
                        onNavigate: (match) =>
                            _textController.selection = TextSelection(
                              baseOffset: match.start,
                              extentOffset: match.end,
                            ),
                        onReplaceAll: (request) {
                          final result = const TextSearchEngine().replaceAll(
                            _textController.text,
                            request.query,
                            request.replacement,
                            options: request.options,
                          );
                          _setText(result);
                        },
                        onClose: () {
                          _search = false;
                          _syncChrome();
                        },
                      ),
                    Expanded(
                      child: AiAssistantHost(
                        open: _aiOpen,
                        handle: _aiHandle,
                        onClose: () => setState(() => _aiOpen = false),
                        child: Container(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF0D1424)
                              : Colors.white,
                          child: _preview
                              ? MarkdownPreview(
                                  data: _textController.text,
                                  rtl: _rtl,
                                )
                              : _wrap
                              ? TextField(
                                  controller: _textController,
                                  focusNode: _focus,
                                  scrollController: _scrollController,
                                  maxLines: null,
                                  expands: true,
                                  textAlignVertical: TextAlignVertical.top,
                                  textDirection: _rtl
                                      ? TextDirection.rtl
                                      : TextDirection.ltr,
                                  textAlign: _rtl
                                      ? TextAlign.right
                                      : TextAlign.left,
                                  keyboardType: TextInputType.multiline,
                                  style: TextStyle(
                                    fontFamily: 'NotoNaskhArabic',
                                    fontSize: fontSize,
                                    height: 1.7,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface,
                                  ),
                                  decoration: InputDecoration(
                                    contentPadding: const EdgeInsets.all(20),
                                    border: InputBorder.none,
                                    filled: false,
                                    hintText: l10n.t('notes'),
                                    hintTextDirection: _rtl
                                        ? TextDirection.rtl
                                        : TextDirection.ltr,
                                  ),
                                )
                              : SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minWidth: 1600,
                                    ),
                                    child: TextField(
                                      controller: _textController,
                                      focusNode: _focus,
                                      scrollController: _scrollController,
                                      maxLines: null,
                                      textAlignVertical: TextAlignVertical.top,
                                      textDirection: _rtl
                                          ? TextDirection.rtl
                                          : TextDirection.ltr,
                                      textAlign: _rtl
                                          ? TextAlign.right
                                          : TextAlign.left,
                                      keyboardType: TextInputType.multiline,
                                      style: TextStyle(
                                        fontFamily: 'NotoNaskhArabic',
                                        fontSize: fontSize,
                                        height: 1.7,
                                      ),
                                      decoration: const InputDecoration(
                                        contentPadding: EdgeInsets.all(20),
                                        border: InputBorder.none,
                                        filled: false,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                    ValueListenableBuilder<TextStatistics>(
                      valueListenable: _stats,
                      builder: (context, stats, _) => _StatusBar(
                        stats: stats,
                        encoding: _encoding,
                        eol: _eol,
                        onEncoding: _changeEncoding,
                        onEol: (value) => setState(() => _eol = value),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(AppLocalizations l10n) {
    return AppBar(
      titleSpacing: 0,
      title: TextField(
        controller: _nameController,
        decoration: const InputDecoration(
          border: InputBorder.none,
          filled: false,
          isDense: true,
        ),
        style: const TextStyle(fontWeight: FontWeight.w700),
        onChanged: (_) {
          _renameTimer?.cancel();
          _renameTimer = Timer(
            const Duration(milliseconds: 600),
            () => ref
                .read(workspaceProvider)
                .rename(widget.record, _nameController.text),
          );
        },
      ),
      actions: [
        const TextSizeButton(),
        IconButton(
          key: const ValueKey('ai-assistant-toggle'),
          tooltip: l10n.t('aiAssistant'),
          isSelected: _aiOpen,
          onPressed: () => setState(() => _aiOpen = !_aiOpen),
          icon: const Icon(Icons.auto_awesome_outlined),
          selectedIcon: const Icon(Icons.auto_awesome_rounded),
        ),
        if (!_preview) ...[
          IconButton(
            tooltip: l10n.t('undo'),
            onPressed: _history.canUndo ? _undo : null,
            icon: const Icon(Icons.undo_rounded),
          ),
          IconButton(
            tooltip: l10n.t('redo'),
            onPressed: _history.canRedo ? _redo : null,
            icon: const Icon(Icons.redo_rounded),
          ),
          IconButton(
            tooltip: l10n.t('search'),
            onPressed: () {
              _search = !_search;
              _syncChrome();
            },
            icon: const Icon(Icons.search_rounded),
          ),
        ],
        IconButton(
          tooltip: l10n.t('save'),
          onPressed: _saving ? null : _saveTxt,
          icon: const Icon(Icons.save_outlined),
        ),
        PopupMenuButton<String>(
          onSelected: _menu,
          itemBuilder: (_) => [
            PopupMenuItem(value: 'pdf', child: Text(l10n.t('exportPdf'))),
            PopupMenuItem(value: 'html', child: Text(l10n.t('exportHtml'))),
            PopupMenuItem(
              value: 'speak',
              child: Text(l10n.t('voiceReadAloud')),
            ),
            PopupMenuItem(
              value: 'dictate',
              child: Text(l10n.t('voiceDictate')),
            ),
            PopupMenuItem(value: 'share', child: Text(l10n.t('share'))),
            PopupMenuItem(value: 'print', child: Text(l10n.t('print'))),
            PopupMenuItem(
              value: 'history',
              child: Text(l10n.t('versionHistory')),
            ),
            PopupMenuItem(
              value: 'rtl',
              child: Text(_rtl ? l10n.t('ltr') : l10n.t('rtl')),
            ),
            PopupMenuItem(
              value: 'wrap',
              child: Text('Word wrap: ${_wrap ? 'ON' : 'OFF'}'),
            ),
          ],
        ),
      ],
    );
  }

  /// How the assistant reaches this file.
  /// Puts [text] at the cursor (replacing a selection), keeping the state
  /// before it in the version history.
  void _insertAtCursor(String text, {String label = 'ai'}) {
    final value = _textController.text;
    final selection = _textController.selection;
    final start = selection.isValid
        ? selection.start.clamp(0, value.length)
        : value.length;
    final end = selection.isValid
        ? selection.end.clamp(start, value.length)
        : start;
    unawaited(
      ref
          .read(workspaceProvider)
          .snapshot(widget.record, text: value, label: label),
    );
    _history.push(value);
    _textController.value = TextEditingValue(
      text: value.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    setState(() => _dirty = true);
  }

  AiDocumentHandle get _aiHandle => AiDocumentHandle(
    key: widget.record.id,
    name: _nameController.text,
    plain: true,
    read: () async => textToItems(_textController.text),
    selection: () {
      final s = _textController.selection;
      return s.isValid ? (s.start, s.end) : (0, 0);
    },
    write: (items) {
      unawaited(
        ref
            .read(workspaceProvider)
            .snapshot(widget.record, text: _textController.text, label: 'ai'),
      );
      _setText(itemsToText(items));
    },
    undo: _undo,
    selectedText: () {
      final s = _textController.selection;
      final text = _textController.text;
      if (!s.isValid || s.isCollapsed || s.end > text.length) return '';
      return text.substring(s.start, s.end);
    },
    selectionChanges: _textController,
    insertAtCursor: _insertAtCursor,
  );

  void _setText(String value) {
    _history.push(_textController.text);
    _textController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() => _dirty = true);
  }

  void _undo() {
    final value = _history.undo(_textController.text);
    if (value != null) _setTextFromHistory(value);
  }

  void _redo() {
    final value = _history.redo(_textController.text);
    if (value != null) _setTextFromHistory(value);
  }

  void _setTextFromHistory(String value) {
    _textController.text = value;
    setState(() {});
  }

  Future<void> _changeEncoding(String encoding) async {
    setState(() => _encoding = encoding);
    await _saveRecovery();
  }

  Future<Uint8List> _bytes() => ref
      .read(workspaceProvider)
      .buildDocument(
        _session!,
        text: _textController.text,
        encoding: _encoding,
        eol: _eol,
        bom: _bom,
      );

  Future<void> _saveTxt() async {
    setState(() => _saving = true);
    try {
      final bytes = await _bytes();
      final decoded = const TextCodec().decode(
        bytes,
        requestedEncoding: _encoding,
      );
      if (decoded.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n') !=
          _textController.text
              .replaceAll('\r\n', '\n')
              .replaceAll('\r', '\n')) {
        throw const FormatException('Text read-back differs from the editor.');
      }
      final outcome = await ref
          .read(documentSaverProvider)
          .save(
            widget.record,
            name: _nameController.text,
            kind: widget.record.kind,
            bytes: bytes,
          );
      await ref.read(workspaceProvider).markExported(widget.record, bytes);
      if (mounted) {
        setState(() => _dirty = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(saveOutcomeMessage(context.l10n.t, outcome)),
          ),
        );
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${context.l10n.t('errorSave')}\n$error')),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _menu(String action) async {
    final exporter = DocumentExportService(ref.read(storageChannelProvider));
    if (action == 'rtl') {
      setState(() => _rtl = !_rtl);
      return;
    }
    if (action == 'wrap') {
      setState(() => _wrap = !_wrap);
      return;
    }
    try {
      if (action == 'pdf') {
        final bytes = await exporter.textToPdf(
          title: _nameController.text,
          text: _textController.text,
          rtl: _rtl,
        );
        await exporter.save(
          name:
              '${_nameController.text.replaceAll(RegExp(r'\.(txt|md)$'), '')}.pdf',
          kind: DocumentKind.pdf,
          bytes: bytes,
        );
      } else if (action == 'html') {
        final html = _isMarkdown
            ? HtmlExport.fromMarkdown(
                _nameController.text,
                _textController.text,
              )
            : HtmlExport.fromText(_nameController.text, _textController.text);
        await exporter.saveAs(
          name:
              '${_nameController.text.replaceAll(RegExp(r'\.(txt|md)$'), '')}.html',
          mimeType: 'text/html',
          bytes: Uint8List.fromList(utf8.encode(html)),
        );
      } else if (action == 'speak') {
        final sel = _textController.selection;
        final all = _textController.text;
        final text = sel.isValid && !sel.isCollapsed && sel.end <= all.length
            ? all.substring(sel.start, sel.end)
            : all;
        await readAloud(context, ref, text);
      } else if (action == 'dictate') {
        await showDictationSheet(
          context,
          onInsert: (text) => _insertAtCursor(text, label: 'voice'),
        );
      } else if (action == 'history') {
        await showVersionHistorySheet(
          context,
          repository: ref.read(workspaceProvider),
          record: widget.record,
          currentBytes: () async => WorkspaceRepository.payloadBytes(
            widget.record,
            text: _textController.text,
          ),
          onRestore: (bytes) async {
            _setText(utf8.decode(bytes, allowMalformed: true));
            await _saveRecovery();
          },
        );
      } else if (action == 'share') {
        await exporter.share(
          _nameController.text,
          await _bytes(),
          widget.record.kind.mimeType,
        );
      } else if (action == 'print') {
        await exporter.printText(
          title: _nameController.text,
          text: _textController.text,
          rtl: _rtl,
        );
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
    }
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.stats,
    required this.encoding,
    required this.eol,
    required this.onEncoding,
    required this.onEol,
  });
  final TextStatistics stats;
  final String encoding;
  final String eol;
  final ValueChanged<String> onEncoding;
  final ValueChanged<String> onEol;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            Center(
              child: Text(
                '${stats.lines} ${context.l10n.t('lines')} · ${stats.words} ${context.l10n.t('words')} · ${stats.characters} ${context.l10n.t('characters')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(width: 18),
            DropdownButton<String>(
              value: encoding,
              underline: const SizedBox(),
              items: const [
                'utf-8',
                'utf-16le',
                'utf-16be',
                'windows-1256',
                'iso-8859-6',
                'windows-1252',
              ].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
              onChanged: (v) {
                if (v != null) onEncoding(v);
              },
            ),
            const SizedBox(width: 18),
            DropdownButton<String>(
              value: eol,
              underline: const SizedBox(),
              items: const [
                DropdownMenuItem(value: '\n', child: Text('LF')),
                DropdownMenuItem(value: '\r\n', child: Text('CRLF')),
                DropdownMenuItem(value: '\r', child: Text('CR')),
              ],
              onChanged: (v) {
                if (v != null) onEol(v);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _TextHistory {
  final List<String> _undo = [];
  final List<String> _redo = [];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  void reset(String text) {
    _undo
      ..clear()
      ..add(text);
    _redo.clear();
  }

  void push(String text) {
    if (_undo.isEmpty || _undo.last != text) _undo.add(text);
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  String? undo(String current) {
    if (_undo.length < 2) return null;
    _redo.add(current);
    _undo.removeLast();
    return _undo.last;
  }

  String? redo(String current) {
    if (_redo.isEmpty) return null;
    _undo.add(current);
    return _redo.removeLast();
  }
}
