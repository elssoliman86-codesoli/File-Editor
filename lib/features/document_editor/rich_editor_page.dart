import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arabic_text/arabic_text.dart';
import 'package:docx_engine/docx_engine.dart';
import 'package:document_core/document_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:txt_engine/txt_engine.dart';

import '../../core/providers/app_providers.dart';
import '../../core/services/document_export_service.dart';
import '../../core/services/document_saver.dart';
import '../../core/services/html_export.dart';
import '../../core/settings/settings_controller.dart';
import '../../data/models/document_record.dart';
import '../../data/models/editor_session.dart';
import '../../data/repositories/workspace_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/auto_hide_chrome.dart';
import '../../shared/widgets/compatibility_banner.dart';
import '../../shared/widgets/search_replace_bar.dart';
import '../ai/ai_edit.dart';
import '../ai/ai_edit_adapters.dart';
import '../ai/chat/ai_assistant_panel.dart';
import '../ai/chat/ai_document_handle.dart';
import '../documents/version_history_sheet.dart';
import '../voice/voice_ui.dart';
import 'table/table_embed.dart';
import 'word_ribbon.dart';

class RichEditorPage extends ConsumerStatefulWidget {
  const RichEditorPage({required this.record, super.key});
  final DocumentRecord record;

  @override
  ConsumerState<RichEditorPage> createState() => _RichEditorPageState();
}

class _RichEditorPageState extends ConsumerState<RichEditorPage> {
  late final QuillController _controller;
  final _focusNode = FocusNode();
  final _chrome = ChromeController();
  final _scrollController = ScrollController();
  final _nameController = TextEditingController();
  EditorSession? _session;
  Timer? _autosave;
  Timer? _statsTimer;
  Timer? _renameTimer;
  final _stats = ValueNotifier<TextStatistics>(TextStatistics.from(''));
  Object? _loadError;
  bool _searchVisible = false;
  bool _aiOpen = false;
  bool _dirty = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.record.name;
    _controller = QuillController.basic();
    _focusNode.addListener(_syncChrome);
    _chrome.show();
    _load();
  }

  /// The bars stay while typing or searching and fade when only reading.
  void _syncChrome() {
    _chrome.frozen = _focusNode.hasFocus || _searchVisible;
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final session = await ref
          .read(workspaceProvider)
          .loadSession(widget.record);
      if (!mounted) return;
      _session = session;
      _controller.document = Document.fromJson(session.operations);
      _stats.value = TextStatistics.from(_controller.document.toPlainText());
      _controller.addListener(_onEdit);
      setState(() {});
      _scheduleAutosave();
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  void _onEdit() {
    if (!_dirty && mounted) setState(() => _dirty = true);
    // Word/character counts are recomputed when typing pauses, not per key.
    _statsTimer?.cancel();
    _statsTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted) {
        _stats.value = TextStatistics.from(_controller.document.toPlainText());
      }
    });
    _scheduleAutosave();
  }

  void _scheduleAutosave() {
    _autosave?.cancel();
    final seconds = ref.read(settingsProvider).autosaveSeconds;
    _autosave = Timer(Duration(seconds: seconds), _saveRecovery);
  }

  Future<void> _saveRecovery() async {
    final session = _session;
    if (session == null) return;
    await ref
        .read(workspaceProvider)
        .saveRecovery(session.record, operations: _operations);
  }

  List<Map<String, dynamic>> get _operations => _controller.document
      .toDelta()
      .toJson()
      .map((item) => Map<String, dynamic>.from(item as Map))
      .toList();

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
    if (_session != null) {
      unawaited(
        ref
            .read(workspaceProvider)
            .saveRecovery(_session!.record, operations: _operations),
      );
    }
    _controller.dispose();
    _focusNode.removeListener(_syncChrome);
    _chrome.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    _nameController.dispose();
    _stats.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('${l10n.t('errorOpen')}\n$_loadError'),
          ),
        ),
      );
    }
    if (_session == null)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _saveRecovery();
        if (context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        body: AutoHideBar(
          controller: _chrome,
          bar: _buildAppBar(l10n),
          reserveSpace: true,
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                CompatibilityBanner(
                  message: l10n.t('docxEditNotice'),
                  onDetails: _showWarnings,
                ),
                if (_searchVisible)
                  SearchReplaceBar(
                    source: _controller.document.toPlainText(),
                    onChanged: (_) {},
                    onNavigate: (match) => _controller.updateSelection(
                      TextSelection(
                        baseOffset: match.start,
                        extentOffset: match.end,
                      ),
                      ChangeSource.local,
                    ),
                    onReplaceAll: _replaceAll,
                    onClose: () {
                      _searchVisible = false;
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
                          ? const Color(0xFF111827)
                          : const Color(0xFFE9EDF5),
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 820),
                          child: Material(
                            color: Colors.white,
                            elevation: 4,
                            shadowColor: Colors.black26,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 28,
                              ),
                              child: QuillEditor(
                                controller: _controller,
                                focusNode: _focusNode,
                                scrollController: _scrollController,
                                config: QuillEditorConfig(
                                  scrollable: true,
                                  expands: true,
                                  maxContentWidth: 760,
                                  padding: const EdgeInsets.all(28),
                                  placeholder: l10n.t('selectTemplate'),
                                  customStyles: DefaultStyles(
                                    paragraph: DefaultTextBlockStyle(
                                      TextStyle(
                                        fontFamily: 'NotoNaskhArabic',
                                        fontSize: ref
                                            .watch(settingsProvider)
                                            .editorFontSize,
                                        color: Colors.black87,
                                        height: 1.7,
                                      ),
                                      const HorizontalSpacing(0, 0),
                                      const VerticalSpacing(0, 8),
                                      const VerticalSpacing(0, 0),
                                      null,
                                    ),
                                  ),
                                  embedBuilders: const [
                                    _Base64ImageEmbedBuilder(),
                                    TableEmbedBuilder(),
                                    PageBreakEmbedBuilder(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: _chrome,
                  builder: (context, _) => AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    alignment: Alignment.bottomCenter,
                    child: _chrome.visible
                        ? WordRibbon(
                            controller: _controller,
                            rtl: ref.watch(settingsProvider).defaultRtl,
                            baseSize: ref
                                .watch(settingsProvider)
                                .editorFontSize,
                            onInsertImage: _insertImage,
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ),
                ListenableBuilder(
                  listenable: _chrome,
                  builder: (context, _) => _chrome.visible
                      ? Container(
                          color: Theme.of(context).colorScheme.surface,
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                          alignment: AlignmentDirectional.centerEnd,
                          child: ValueListenableBuilder<TextStatistics>(
                            valueListenable: _stats,
                            builder: (context, stats, _) => Text(
                              '${stats.words} ${l10n.t('words')} · ${stats.characters} ${l10n.t('characters')}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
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
          fillColor: Colors.transparent,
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
        IconButton(
          key: const ValueKey('ai-assistant-toggle'),
          tooltip: l10n.t('aiAssistant'),
          isSelected: _aiOpen,
          onPressed: () => setState(() => _aiOpen = !_aiOpen),
          icon: const Icon(Icons.auto_awesome_outlined),
          selectedIcon: const Icon(Icons.auto_awesome_rounded),
        ),
        IconButton(
          tooltip: l10n.t('search'),
          onPressed: () {
            _searchVisible = !_searchVisible;
            _syncChrome();
          },
          icon: const Icon(Icons.search_rounded),
        ),
        IconButton(
          tooltip: l10n.t('save'),
          onPressed: _saving ? null : _saveDocx,
          icon: _saving
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
        ),
        PopupMenuButton<String>(
          onSelected: _menuAction,
          itemBuilder: (_) => [
            PopupMenuItem(value: 'pdf', child: Text(l10n.t('exportPdf'))),
            PopupMenuItem(value: 'txt', child: Text(l10n.t('exportTxt'))),
            PopupMenuItem(value: 'html', child: Text(l10n.t('exportHtml'))),
            PopupMenuItem(
              value: 'speak',
              child: Text(l10n.t('voiceReadAloud')),
            ),
            PopupMenuItem(
              value: 'dictate',
              child: Text(l10n.t('voiceDictate')),
            ),
            PopupMenuItem(
              value: 'history',
              child: Text(l10n.t('versionHistory')),
            ),
            PopupMenuItem(value: 'share', child: Text(l10n.t('share'))),
            PopupMenuItem(value: 'print', child: Text(l10n.t('print'))),
          ],
        ),
      ],
    );
  }

  /// How the assistant reaches this document.
  AiDocumentHandle get _aiHandle => AiDocumentHandle(
    key: widget.record.id,
    name: _nameController.text,
    plain: false,
    read: () async => quillToItems(_operations),
    selection: () {
      final s = _controller.selection;
      return s.isValid ? (s.start, s.end) : (0, 0);
    },
    write: _applyEditedItems,
    undo: () => _controller.undo(),
    selectedText: () {
      final s = _controller.selection;
      if (!s.isValid || s.isCollapsed) return '';
      final length = _controller.document.length;
      if (s.start >= length) return '';
      return _controller.document.getPlainText(
        s.start,
        (s.end > length ? length : s.end) - s.start,
      );
    },
    selectionChanges: _controller,
    insertAtCursor: _insertAtCursor,
  );

  /// Puts [text] at the cursor (replacing a selection), keeping the state
  /// before it in the version history.
  void _insertAtCursor(String text, {String label = 'ai'}) {
    final selection = _controller.selection;
    final length = _controller.document.length;
    final start = selection.isValid
        ? selection.start.clamp(0, length - 1)
        : length - 1;
    final end = selection.isValid
        ? selection.end.clamp(start, length - 1)
        : start;
    unawaited(
      ref
          .read(workspaceProvider)
          .snapshot(widget.record, operations: _operations, label: label),
    );
    _controller.replaceText(
      start,
      end - start,
      text,
      TextSelection.collapsed(offset: start + text.length),
    );
    if (mounted) setState(() => _dirty = true);
  }

  Future<void> _showHistory() {
    final repository = ref.read(workspaceProvider);
    return showVersionHistorySheet(
      context,
      repository: repository,
      record: widget.record,
      currentBytes: () async => WorkspaceRepository.payloadBytes(
        widget.record,
        operations: _operations,
      ),
      onRestore: (bytes) async {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! List) return;
        _replaceOperations([
          for (final op in decoded) Map<String, dynamic>.from(op as Map),
        ]);
        await _saveRecovery();
      },
    );
  }

  void _applyEditedItems(List<EditItem> items) {
    // The state before the assistant's change stays in the history.
    unawaited(
      ref
          .read(workspaceProvider)
          .snapshot(widget.record, operations: _operations, label: 'ai'),
    );
    _replaceOperations(itemsToQuill(items));
  }

  void _replaceOperations(List<Map<String, dynamic>> operations) {
    try {
      // A diff keeps the editor's undo history and leaves the rest alone.
      final diff = _controller.document.toDelta().diff(
        Delta.fromJson(operations),
      );
      _controller.compose(
        diff,
        const TextSelection.collapsed(offset: 0),
        ChangeSource.local,
      );
    } on Object {
      _controller.document = Document.fromJson(operations);
    }
    if (mounted) setState(() => _dirty = true);
  }

  Future<void> _insertImage() async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2000,
      imageQuality: 88,
    );
    if (image == null) return;
    final bytes = await image.readAsBytes();
    if (bytes.length > 20 * 1024 * 1024) return;
    final mime = image.name.toLowerCase().endsWith('.png')
        ? 'image/png'
        : 'image/jpeg';
    final data = 'data:$mime;base64,${base64Encode(bytes)}';
    final index = _controller.selection.extentOffset;
    _controller
      ..replaceText(index, 0, BlockEmbed.image(data), null)
      ..updateSelection(
        TextSelection.collapsed(offset: index + 1),
        ChangeSource.local,
      );
  }

  void _replaceAll(
    ({String query, String replacement, SearchOptions options}) request,
  ) {
    final ops = _operations;
    final matches = const TextSearchEngine().findAll(
      _controller.document.toPlainText(),
      request.query,
      options: request.options,
    );
    if (matches.isEmpty) return;
    var logical = 0;
    final updated = <Map<String, dynamic>>[];
    for (final op in ops) {
      final insert = op['insert'];
      if (insert is! String) {
        updated.add(op);
        logical++;
        continue;
      }
      final end = logical + insert.length;
      final relevant = matches
          .where((m) => m.start >= logical && m.end <= end)
          .toList();
      if (relevant.isEmpty) {
        updated.add(op);
        logical = end;
        continue;
      }
      var cursor = 0;
      for (final match in relevant) {
        final start = match.start - logical;
        final stop = match.end - logical;
        if (start < cursor) continue;
        if (start > cursor)
          updated.add({
            'insert': insert.substring(cursor, start),
            if (op['attributes'] != null) 'attributes': op['attributes'],
          });
        updated.add({
          'insert': request.replacement,
          if (op['attributes'] != null) 'attributes': op['attributes'],
        });
        cursor = stop;
      }
      if (cursor < insert.length)
        updated.add({
          'insert': insert.substring(cursor),
          if (op['attributes'] != null) 'attributes': op['attributes'],
        });
      logical = end;
    }
    _controller.document = Document.fromJson(updated);
    setState(() => _dirty = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${matches.length} ${context.l10n.t('replace')}')),
    );
  }

  Future<void> _menuAction(String action) async {
    final exporter = DocumentExportService(ref.read(storageChannelProvider));
    final text = _controller.document.toPlainText();
    try {
      if (action == 'pdf') {
        final bytes = await exporter.textToPdf(
          title: _nameController.text,
          text: text,
        );
        await _saveBytes('${_baseName()}.pdf', DocumentKind.pdf, bytes);
      } else if (action == 'txt') {
        await _saveBytes(
          '${_baseName()}.txt',
          DocumentKind.txt,
          Uint8List.fromList(utf8.encode(text)),
        );
      } else if (action == 'html') {
        final html = HtmlExport.fromOperations(
          _nameController.text,
          _operations,
        );
        final receipt = await exporter.saveAs(
          name: '${_baseName()}.html',
          mimeType: 'text/html',
          bytes: Uint8List.fromList(utf8.encode(html)),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${context.l10n.t('savedVerified')} · ${receipt.byteCount} bytes',
              ),
            ),
          );
        }
      } else if (action == 'speak') {
        final sel = _controller.selection;
        final doc = _controller.document;
        final text = sel.isValid && !sel.isCollapsed
            ? doc.getPlainText(sel.start, sel.end - sel.start)
            : doc.toPlainText();
        await readAloud(context, ref, text);
      } else if (action == 'dictate') {
        await showDictationSheet(
          context,
          onInsert: (text) => _insertAtCursor(text, label: 'voice'),
        );
      } else if (action == 'history') {
        await _showHistory();
      } else if (action == 'share') {
        final bytes = await _buildDocx();
        await exporter.share(
          _nameController.text,
          bytes,
          DocumentKind.docx.mimeType,
        );
      } else if (action == 'print') {
        await exporter.printText(title: _nameController.text, text: text);
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${context.l10n.t('errorSave')}\n$error')),
        );
    }
  }

  Future<Uint8List> _buildDocx() async {
    final session = _session!;
    return ref
        .read(workspaceProvider)
        .buildDocument(session, operations: _operations);
  }

  Future<void> _saveDocx() async {
    setState(() => _saving = true);
    try {
      final bytes = await _buildDocx();
      const DocxEngine().open(bytes);
      final outcome = await ref
          .read(documentSaverProvider)
          .save(
            widget.record,
            name: _nameController.text,
            kind: DocumentKind.docx,
            bytes: bytes,
          );
      await ref.read(workspaceProvider).markExported(widget.record, bytes);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(saveOutcomeMessage(context.l10n.t, outcome))),
        );
      }
      if (mounted) setState(() => _dirty = false);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${context.l10n.t('errorSave')}\n$error')),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveBytes(
    String name,
    DocumentKind kind,
    Uint8List bytes,
  ) async {
    final receipt = await DocumentExportService(
      ref.read(storageChannelProvider),
    ).save(name: name, kind: kind, bytes: bytes);
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${context.l10n.t('savedVerified')} · ${receipt.byteCount} bytes',
          ),
        ),
      );
  }

  String _baseName() {
    final name = _nameController.text;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  void _showWarnings() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.t('compatibility')),
        content: Text(
          [
            ...?_session?.originalDocx?.warnings,
            context.l10n.t('docxEditNotice'),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.t('close')),
          ),
        ],
      ),
    );
  }
}

class _Base64ImageEmbedBuilder extends EmbedBuilder {
  const _Base64ImageEmbedBuilder();

  @override
  String get key => BlockEmbed.imageType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final data = embedContext.node.value.data as String;
    try {
      final bytes = base64Decode(
        data.contains(',') ? data.split(',').last : data,
      );
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 480),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          semanticLabel: 'Document image',
        ),
      );
    } on FormatException {
      return const Text('[Image unavailable]');
    }
  }
}
