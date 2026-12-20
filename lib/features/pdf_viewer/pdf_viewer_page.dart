import 'dart:async';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:document_core/document_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pdfrx/pdfrx.dart';

import '../ai/ai_edit_adapters.dart';
import '../ai/ai_ocr_flow.dart';
import '../voice/voice_ui.dart';
import '../ai/ai_source_text.dart' show AiNoTextException, readDocumentText;
import '../ai/chat/ai_assistant_panel.dart';
import '../ai/chat/ai_document_handle.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/document_export_service.dart';
import '../../data/models/document_record.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/auto_hide_chrome.dart';
import '../../shared/widgets/markdown_preview.dart' show looksRtl;
import '../pdf_editor/pdf_edit_toolbar.dart';
import '../pdf_editor/pdf_flatten_service.dart';
import '../pdf_editor/pdf_marks.dart';
import '../pdf_editor/pdf_marks_layer.dart';
import '../pdf_editor/pdf_page_ops.dart';

class PdfViewerPage extends ConsumerStatefulWidget {
  const PdfViewerPage({
    required this.record,
    this.startEditing = false,
    super.key,
  });
  final DocumentRecord record;

  /// Opens straight in the editing tools (used for a freshly created PDF).
  final bool startEditing;

  @override
  ConsumerState<PdfViewerPage> createState() => _PdfViewerPageState();
}

class _PdfViewerPageState extends ConsumerState<PdfViewerPage> {
  bool _aiOpen = false;
  String? _ocrResult;
  Future<String>? _aiText;
  final _controller = PdfViewerController();
  final _searchController = TextEditingController();
  late final PdfTextSearcher _searcher;
  final _store = PdfMarkStore();
  final _settings = ValueNotifier<PdfEditSettings>(const PdfEditSettings());

  // Page position and count change constantly while scrolling. They live in
  // notifiers so only the small page indicator rebuilds, not the whole screen.
  final _pageNumber = ValueNotifier<int>(1);
  final _pageCount = ValueNotifier<int>(0);

  bool _searchVisible = false;
  bool _night = false;
  // Only the app bar and page bar hide. Android's own bars are left alone:
  // switching immersive mode resized the window and could leave the viewer
  // showing nothing but its background.
  final _chrome = ChromeController();
  bool _editing = false;
  bool _saving = false;
  bool _hasMarks = false;

  /// Pages were added to the working copy (marks alone do not show that).
  bool _structureChanged = false;
  int? _pendingPage;
  bool _panLocked = false;
  int _revision = 0;
  List<PdfOutlineNode> _outline = const [];

  // The viewer compares its params on every rebuild; a fresh object each time
  // makes it re-evaluate layout. Keep one instance per configuration instead.
  PdfViewerParams? _params;
  String? _paramsKey;

  @override
  void initState() {
    super.initState();
    _searcher = PdfTextSearcher(_controller)..addListener(_onSearch);
    _store.addListener(_onStore);
    _settings.addListener(_onSettings);
    if (widget.startEditing) {
      _editing = true;
      _chrome.frozen = true;
    } else {
      _chrome.show();
    }
    // EXPERIMENT: guard disabled to see whether the test reproduces the bug.
    // _chrome.addListener(_onChromeChanged);
  }

  Timer? _settle;

  /// Safety net: after the bars hide or show, make sure the page is still
  /// inside the view; a lost position shows only the empty background.
  void _onChromeChanged() {
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 350), _keepPageInView);
  }

  /// [again] is the last chance: if the first repair did not bring the page
  /// back, the viewer is reloaded at the same page.
  void _keepPageInView([bool again = false]) {
    if (!mounted) return;
    if (!_controller.isReady) {
      if (again) _reloadViewer();
      return;
    }
    try {
      final view = _controller.visibleRect;
      final doc = Offset.zero & _controller.documentSize;
      final zoom = _controller.currentZoom;
      final lost =
          !zoom.isFinite ||
          zoom <= 0 ||
          !view.isFinite ||
          view.isEmpty ||
          !view.overlaps(doc);
      if (!lost) return;
      if (again) {
        _reloadViewer();
        return;
      }
      _controller.invalidate();
      _controller.goToPage(
        pageNumber: _pageNumber.value,
        duration: Duration.zero,
      );
      _settle = Timer(const Duration(milliseconds: 600), () {
        _keepPageInView(true);
      });
    } on Object {
      // The viewer is being rebuilt; nothing to fix.
    }
  }

  void _reloadViewer() {
    _pendingPage = _pageNumber.value;
    setState(() => _revision++);
  }

  void _onSearch() {
    if (mounted && _searchVisible) setState(() {});
  }

  void _onStore() {
    final has = _store.hasMarks;
    if (has != _hasMarks && mounted) setState(() => _hasMarks = has);
  }

  void _onSettings() {
    final lock = _editing && _settings.value.capturesTouch;
    if (lock != _panLocked && mounted) setState(() => _panLocked = lock);
  }

  @override
  void dispose() {
    _settle?.cancel();
    _chrome.removeListener(_onChromeChanged);
    _searcher
      ..removeListener(_onSearch)
      ..dispose();
    _store
      ..removeListener(_onStore)
      ..dispose();
    _settings
      ..removeListener(_onSettings)
      ..dispose();
    _chrome.dispose();
    _pageNumber.dispose();
    _pageCount.dispose();
    _searchController.dispose();
    super.dispose();
  }

  PdfViewerParams _viewerParams() {
    final overlays = _editing || _hasMarks;
    final pan = !(_editing && _settings.value.capturesTouch);
    final key = '$_night|$overlays|$pan';
    if (_params != null && _paramsKey == key) return _params!;
    _paramsKey = key;
    return _params = PdfViewerParams(
      backgroundColor: _night ? Colors.black : const Color(0xFF303642),
      pageImageColorFilter: _night ? _invert : null,
      maxImageBytesCachedOnMemory: 64 * 1024 * 1024,
      panEnabled: pan,
      onGeneralTap: _onGeneralTap,
      // Every page fills the screen width, so a landscape phone shows readable
      // text instead of a small whole-page thumbnail.
      layoutStrategy: const SequentialPagesLayout(fitMode: PdfFitMode.fill),
      pagePaintCallbacks: [_searcher.pageTextMatchPaintCallback],
      pageOverlaysBuilder: overlays ? _pageOverlays : null,
      onPageChanged: (pageNumber) => _pageNumber.value = pageNumber ?? 1,
      onDocumentChanged: _onDocumentChanged,
    );
  }

  /// Double tap hides or shows the bars (reading mode), like other readers.
  bool _onGeneralTap(
    BuildContext context,
    PdfViewerController controller,
    PdfViewerGeneralTapHandlerDetails details,
  ) {
    if (details.type != PdfViewerGeneralTapType.doubleTap || _editing) {
      return false;
    }
    _chrome.toggle();
    return true;
  }

  /// Hides every bar so the page can only be scrolled.
  void _enterFocusMode() {
    setState(() => _searchVisible = false);
    _chrome.frozen = false;
    _chrome.hide();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(context.l10n.t('focusHint')),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<void> _onDocumentChanged(PdfDocument? document) async {
    if (document == null) return;
    _pageCount.value = document.pages.length;
    final pending = _pendingPage;
    if (pending != null) {
      _pendingPage = null;
      _goToWhenReady(pending);
    }
    _outline = await document.loadOutline();
  }

  void _goToWhenReady(int page, [int attempt = 0]) {
    if (!mounted) return;
    if (_controller.isReady) {
      _controller.goToPage(pageNumber: page);
    } else if (attempt < 20) {
      Future<void>.delayed(
        const Duration(milliseconds: 150),
        () => _goToWhenReady(page, attempt + 1),
      );
    }
  }

  List<Widget> _pageOverlays(
    BuildContext context,
    Rect pageRect,
    PdfPage page,
  ) {
    return [
      Positioned.fill(
        child: PdfPageMarksLayer(
          key: ValueKey('marks-${page.pageNumber}'),
          page: page.pageNumber,
          store: _store,
          settings: _settings,
          onTextRequest: _addText,
          onTextEdit: _editText,
        ),
      ),
    ];
  }

  double _pageWidthPt(int page) {
    if (!_controller.isReady) return 595;
    final pages = _controller.document.pages;
    return pages[(page - 1).clamp(0, pages.length - 1)].width;
  }

  /// Box of a text line: left-aligned or natural text starts where the user
  /// tapped and runs to the right margin; centred and right-aligned text use
  /// the whole text column, like a line in a word processor.
  ({Offset position, double? width}) _textBox(Offset tap, String? align) {
    const left = 0.06;
    const right = 0.94;
    return switch (align) {
      'center' ||
      'right' => (position: Offset(left, tap.dy), width: right - left),
      'left' => (
        position: tap,
        width: (right - tap.dx).clamp(0.12, right - left).toDouble(),
      ),
      _ => (position: tap, width: null),
    };
  }

  void _rememberTextStyle(TextMarkInput input) {
    _settings.value = _settings.value.copyWith(
      fontPt: input.pt,
      textAlign: () => input.align,
      bold: input.bold,
    );
  }

  Future<void> _addText(int page, Offset position) async {
    final current = _settings.value;
    final result = await showTextMarkDialog(
      context,
      pt: current.fontPt,
      align: current.textAlign,
      bold: current.bold,
    );
    if (result == null) return;
    _rememberTextStyle(result);
    final box = _textBox(position, result.align);
    _store.commit(page, [
      ..._store.marksFor(page),
      TextMark(
        position: box.position,
        text: result.text,
        color: current.color,
        size: result.pt / _pageWidthPt(page),
        width: box.width,
        align: result.align,
        bold: result.bold,
      ),
    ]);
  }

  Future<void> _editText(int page, TextMark mark) async {
    final pageWidth = _pageWidthPt(page);
    final result = await showTextMarkDialog(
      context,
      editing: true,
      initialText: mark.text,
      pt: mark.size * pageWidth,
      align: mark.align,
      bold: mark.bold,
    );
    if (result == null) return;
    final marks = _store.marksFor(page);
    if (result.text.isEmpty) {
      _store.commit(page, [
        for (final item in marks)
          if (!identical(item, mark)) item,
      ]);
      return;
    }
    _rememberTextStyle(result);
    final box = _textBox(mark.position, result.align);
    final updated = TextMark(
      position: result.align == mark.align ? mark.position : box.position,
      text: result.text,
      color: mark.color,
      size: result.pt / pageWidth,
      width: result.align == mark.align ? mark.width : box.width,
      align: result.align,
      bold: result.bold,
    );
    _store.commit(page, [
      for (final item in marks) identical(item, mark) ? updated : item,
    ]);
  }

  /// Asks where to put new blank pages, inserts them into the working copy and
  /// jumps to the first one. Marks already drawn move with their pages.
  Future<void> _addPageFlow() async {
    if (!_controller.isReady) return;
    final l10n = context.l10n;
    final current = _pageNumber.value;
    final total = _controller.document.pages.length;
    var where = 'after';
    var count = 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(l10n.t('addPage')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioGroup<String>(
                groupValue: where,
                onChanged: (value) => setState(() => where = value ?? where),
                child: Column(
                  children: [
                    for (final option in const [
                      ('after', 'addPageAfter'),
                      ('before', 'addPageBefore'),
                      ('end', 'addPageEnd'),
                      ('start', 'addPageStart'),
                    ])
                      RadioListTile<String>(
                        dense: true,
                        value: option.$1,
                        title: Text(l10n.t(option.$2)),
                      ),
                  ],
                ),
              ),
              Row(
                children: [
                  Expanded(child: Text(l10n.t('pagesCount'))),
                  IconButton(
                    onPressed: count > 1 ? () => setState(() => count--) : null,
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                  ),
                  SizedBox(width: 28, child: Center(child: Text('$count'))),
                  IconButton(
                    onPressed: count < 20
                        ? () => setState(() => count++)
                        : null,
                    icon: const Icon(Icons.add_circle_outline_rounded),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              key: const ValueKey('add-page-confirm'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.t('done')),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final at = switch (where) {
      'before' => current,
      'start' => 1,
      'end' => total + 1,
      _ => current + 1,
    };
    setState(() => _saving = true);
    try {
      await insertBlankPages(widget.record.originalPath, at: at, count: count);
      if (!mounted) return;
      _store.insertPages(at, count);
      _pendingPage = at;
      _chrome.frozen = true;
      setState(() {
        _structureChanged = true;
        _editing = true;
        _revision++;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.t('pageAdded'))));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${l10n.t('pageAddFailed')}\n$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addSignature() async {
    final strokes = await showSignatureDialog(context);
    if (strokes == null || !_controller.isReady || !mounted) return;
    final number = _pageNumber.value;
    final page = _controller.document.pages[number - 1];
    // Placed in the middle of the current page at 30% of its width; the Move
    // tool repositions it.
    const scale = 0.3;
    final origin = Offset(0.35, page.height / page.width * 0.45);
    _store.commit(number, [
      ..._store.marksFor(number),
      InkMark(
        strokes: [
          for (final stroke in strokes)
            [for (final point in stroke) origin + point * scale],
        ],
        color: _settings.value.color,
        width: _settings.value.width * 0.7,
      ),
    ]);
    _settings.value = _settings.value.copyWith(tool: MarkTool.move);
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _saveEdits() async {
    if ((!_store.hasMarks && !_structureChanged) || _saving) return;
    final l10n = context.l10n;
    if (_store.hasMarks) {
      final proceed = await _confirm(
        l10n.t('flattenNoticeTitle'),
        l10n.t('flattenNotice'),
        l10n.t('save'),
      );
      if (!proceed || !mounted) return;
    }
    final hadMarks = _store.hasMarks;
    setState(() => _saving = true);
    try {
      final bytes = _store.hasMarks
          ? await const PdfAnnotationWriter().write(
              sourcePath: widget.record.originalPath,
              marks: {
                for (final page in _store.editedPages)
                  page: _store.marksFor(page),
              },
              passwordProvider: _askPassword,
            )
          : await File(widget.record.originalPath).readAsBytes();
      final base = widget.record.name.replaceAll(
        RegExp(r'\.pdf$', caseSensitive: false),
        '',
      );
      await DocumentExportService(ref.read(storageChannelProvider)).save(
        name: widget.startEditing || (_structureChanged && !hadMarks)
            ? '$base.pdf'
            : '$base (edited).pdf',
        kind: DocumentKind.pdf,
        bytes: bytes,
      );
      await ref.read(workspaceProvider).markExported(widget.record, bytes);
      if (!mounted) return;
      _store.clear();
      _chrome.frozen = false;
      setState(() {
        _editing = false;
        _structureChanged = false;
        _revision++;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.t('savedVerified'))));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${l10n.t('errorSave')}\n$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _leaveEditing() async {
    if (_hasMarks) {
      final l10n = context.l10n;
      final discard = await _confirm(
        l10n.t('discardTitle'),
        l10n.t('discardBody'),
        l10n.t('discard'),
      );
      if (!discard) return;
      _store.clear();
    }
    if (mounted) {
      _settings.value = _settings.value.copyWith(tool: MarkTool.hand);
      _chrome.frozen = false;
      setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopScope(
      canPop: !_hasMarks,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await _confirm(
          l10n.t('discardTitle'),
          l10n.t('discardBody'),
          l10n.t('discard'),
        );
        if (discard && context.mounted) {
          _store.clear();
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: _night ? Colors.black : const Color(0xFF303642),
        appBar: _editing ? _editAppBar(l10n) : null,
        body: _editing
            ? _pdfStack(l10n)
            : AutoHideBar(
                controller: _chrome,
                bar: _viewAppBar(l10n),
                child: AiAssistantHost(
                  open: _aiOpen,
                  handle: _aiHandle,
                  onClose: () => setState(() => _aiOpen = false),
                  child: _pdfStack(l10n),
                ),
              ),
        bottomNavigationBar: _editing
            ? PdfEditToolbar(settings: _settings, onSignature: _addSignature)
            : null,
      ),
    );
  }

  /// The assistant reads the PDF's text (it cannot edit a PDF here).
  AiDocumentHandle get _aiHandle => AiDocumentHandle(
    key: widget.record.id,
    name: widget.record.name,
    plain: true,
    read: () async {
      try {
        return textToItems(await (_aiText ??= _readForAssistant()));
      } on Object {
        _aiText = null; // declined or failed: ask again next time
        rethrow;
      }
    },
    selection: () => (0, 0),
  );

  /// The text the assistant works on: the text layer, or (after asking) the
  /// pages read as pictures when the file is a scan.
  Future<String> _readForAssistant() async {
    try {
      return await readDocumentText(widget.record);
    } on AiNoTextException {
      if (!mounted) rethrow;
      final read = _ocrResult ??= await runOcrWithConsent(
        context,
        ref,
        widget.record,
      );
      if (read == null) rethrow;
      return read;
    }
  }

  Widget _pdfStack(AppLocalizations l10n) => Stack(
    children: [
      Positioned.fill(
        child: PdfViewer.file(
          widget.record.originalPath,
          key: ValueKey('pdf-$_revision'),
          controller: _controller,
          passwordProvider: _askPassword,
          params: _viewerParams(),
        ),
      ),
      if (_searchVisible && !_editing) _searchBar(l10n),
      if (!_editing)
        ListenableBuilder(
          listenable: _chrome,
          builder: (context, _) =>
              _chrome.visible ? _pageBar() : const SizedBox.shrink(),
        ),
      if (_saving)
        const Positioned.fill(
          child: ColoredBox(
            color: Color(0x88000000),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
    ],
  );

  AppBar _viewAppBar(AppLocalizations l10n) => AppBar(
    automaticallyImplyLeading: true,
    title: Text(widget.record.name, overflow: TextOverflow.ellipsis),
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
        tooltip: l10n.t('editPdf'),
        onPressed: () {
          _chrome.frozen = true;
          setState(() => _editing = true);
        },
        icon: const Icon(Icons.edit_note_rounded),
      ),
      IconButton(
        tooltip: l10n.t('search'),
        onPressed: () => setState(() {
          _searchVisible = !_searchVisible;
          _chrome.frozen = _searchVisible;
        }),
        icon: const Icon(Icons.search_rounded),
      ),
      IconButton(
        key: const ValueKey('pdf-focus-mode'),
        tooltip: l10n.t('focusMode'),
        onPressed: _enterFocusMode,
        icon: const Icon(Icons.visibility_outlined),
      ),
      PopupMenuButton<String>(
        onSelected: _menu,
        itemBuilder: (_) => [
          PopupMenuItem(value: 'addPage', child: Text(l10n.t('addPage'))),
          PopupMenuItem(value: 'outline', child: Text(l10n.t('documents'))),
          PopupMenuItem(
            value: 'organizePages',
            child: Text(l10n.t('organize')),
          ),
          PopupMenuItem(
            value: 'thumbnails',
            child: Text(l10n.t('pageThumbnails')),
          ),
          PopupMenuItem(value: 'text', child: Text(l10n.t('extractText'))),
          PopupMenuItem(value: 'ocr', child: Text(l10n.t('ocrRead'))),
          PopupMenuItem(value: 'speak', child: Text(l10n.t('voiceReadAloud'))),
          PopupMenuItem(value: 'night', child: Text(l10n.t('darkMode'))),
          PopupMenuItem(value: 'share', child: Text(l10n.t('share'))),
          PopupMenuItem(value: 'print', child: Text(l10n.t('print'))),
        ],
      ),
    ],
  );

  AppBar _editAppBar(AppLocalizations l10n) => AppBar(
    leading: IconButton(
      tooltip: l10n.t('cancel'),
      onPressed: _saving ? null : _leaveEditing,
      icon: const Icon(Icons.close_rounded),
    ),
    title: Text(l10n.t('editPdf')),
    actions: [
      ListenableBuilder(
        listenable: _store,
        builder: (context, _) => Row(
          children: [
            IconButton(
              tooltip: l10n.t('undo'),
              onPressed: _store.canUndo ? _store.undo : null,
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              tooltip: l10n.t('redo'),
              onPressed: _store.canRedo ? _store.redo : null,
              icon: const Icon(Icons.redo_rounded),
            ),
            IconButton(
              key: const ValueKey('pdf-add-page'),
              tooltip: l10n.t('addPage'),
              onPressed: _saving ? null : _addPageFlow,
              icon: const Icon(Icons.note_add_outlined),
            ),
            IconButton(
              tooltip: l10n.t('savePdfCopy'),
              onPressed: (_hasMarks || _structureChanged) && !_saving
                  ? _saveEdits
                  : null,
              icon: const Icon(Icons.save_outlined),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _searchBar(AppLocalizations l10n) => Positioned(
    top: kToolbarHeight + MediaQuery.paddingOf(context).top + 8,
    left: 12,
    right: 12,
    child: Material(
      borderRadius: BorderRadius.circular(16),
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  filled: false,
                  hintText: l10n.t('search'),
                ),
                onSubmitted: _startSearch,
              ),
            ),
            Text(
              '${_searcher.currentIndex == null ? 0 : _searcher.currentIndex! + 1}/${_searcher.matches.length}',
            ),
            IconButton(
              onPressed: () {
                if (_searcher.hasMatches) _searcher.goToPrevMatch();
              },
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
            ),
            IconButton(
              onPressed: () {
                if (_searcher.hasMatches) _searcher.goToNextMatch();
              },
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
            ),
            IconButton(
              onPressed: () {
                _searcher.resetTextSearch();
                _chrome.frozen = false;
                setState(() => _searchVisible = false);
              },
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _pageBar() => Positioned(
    left: 16,
    right: 16,
    bottom: 14 + MediaQuery.paddingOf(context).bottom,
    child: Center(
      child: Material(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: .94),
        borderRadius: BorderRadius.circular(28),
        elevation: 8,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ValueListenableBuilder<int>(
            valueListenable: _pageCount,
            builder: (context, count, _) => ValueListenableBuilder<int>(
              valueListenable: _pageNumber,
              builder: (context, page, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: () {
                      if (_controller.isReady) {
                        _controller.goToPage(
                          pageNumber: (page - 1).clamp(1, count),
                        );
                      }
                    },
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                  InkWell(
                    onTap: _goToPage,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        '$page / ${count == 0 ? '…' : count}',
                        // The numbers must read "1 / 3" even in an RTL app.
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      if (_controller.isReady) {
                        _controller.goToPage(
                          pageNumber: (page + 1).clamp(1, count),
                        );
                      }
                    },
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  IconButton(
                    onPressed: () {
                      if (_controller.isReady) _controller.zoomDown();
                    },
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.zoom_out_rounded),
                  ),
                  IconButton(
                    onPressed: () {
                      if (_controller.isReady) _controller.zoomUp();
                    },
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.zoom_in_rounded),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<String?> _askPassword() async {
    final controller = TextEditingController();
    final result = await showDialog<String?>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.t('pdfPassword')),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(dialogContext, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(context.l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(context.l10n.t('unlock')),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  void _startSearch(String query) {
    if (query.isEmpty) return;
    _searcher.startTextSearch(
      query,
      caseInsensitive: true,
      startPageNumber: _pageNumber.value,
    );
  }

  Future<void> _goToPage() async {
    final controller = TextEditingController(text: '${_pageNumber.value}');
    final value = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.t('page')),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        actions: [
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, int.tryParse(controller.text)),
            child: Text(context.l10n.t('done')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null && value >= 1 && value <= _pageCount.value)
      _controller.goToPage(pageNumber: value);
  }

  Future<void> _menu(String action) async {
    if (action == 'night') {
      setState(() => _night = !_night);
      return;
    }
    if (action == 'addPage') {
      await _addPageFlow();
      return;
    }
    if (action == 'edit') {
      setState(() => _editing = true);
      return;
    }
    if (action == 'organizePages') {
      context.push('/pdf-organize/${widget.record.id}');
      return;
    }
    if (action == 'thumbnails') {
      await _showThumbnails();
      return;
    }
    if (action == 'outline') {
      await _showOutline();
      return;
    }
    if (action == 'text') {
      await _extractText();
      return;
    }
    if (action == 'ocr') {
      await _extractText(ocr: true);
      return;
    }
    if (action == 'speak') {
      var text = await _textLayer();
      if (text.isEmpty) text = _ocrResult ?? '';
      if (!mounted) return;
      await readAloud(context, ref, text);
      return;
    }
    final bytes = await File(widget.record.originalPath).readAsBytes();
    final exporter = DocumentExportService(ref.read(storageChannelProvider));
    if (action == 'share')
      await exporter.share(
        widget.record.name,
        bytes,
        DocumentKind.pdf.mimeType,
      );
    if (action == 'print') await exporter.printPdf(bytes, widget.record.name);
  }

  Future<void> _showThumbnails() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SizedBox(
        height: MediaQuery.of(context).size.height * .72,
        child: PdfDocumentViewBuilder.file(
          widget.record.originalPath,
          passwordProvider: _askPassword,
          builder: (context, document) {
            if (document == null)
              return const Center(child: CircularProgressIndicator());
            return GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                childAspectRatio: .68,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
              ),
              itemCount: document.pages.length,
              itemBuilder: (context, index) => InkWell(
                onTap: () {
                  Navigator.pop(context);
                  _controller.goToPage(pageNumber: index + 1);
                },
                child: Column(
                  children: [
                    Expanded(
                      child: PdfPageView(
                        document: document,
                        pageNumber: index + 1,
                        alignment: Alignment.center,
                      ),
                    ),
                    Text('${index + 1}'),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _showOutline() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: _outline.isEmpty
            ? Center(child: Text(context.l10n.t('noResults')))
            : ListView(
                children: _outline
                    .map(
                      (node) => ListTile(
                        title: Text(node.title),
                        leading: const Icon(Icons.bookmark_outline_rounded),
                        onTap: () {
                          if (node.dest != null)
                            _controller.goToPage(
                              pageNumber: node.dest!.pageNumber,
                            );
                          Navigator.pop(context);
                        },
                      ),
                    )
                    .toList(),
              ),
      ),
    );
  }

  /// The text of the PDF's own text layer, with page markers; empty when the
  /// file has none (a scan).
  Future<String> _textLayer() async {
    final document = await PdfDocument.openFile(
      widget.record.originalPath,
      passwordProvider: _askPassword,
    );
    try {
      final output = StringBuffer();
      var any = false;
      for (final page in document.pages) {
        final text = await page.loadText();
        final full = text?.fullText ?? '';
        if (full.trim().isNotEmpty) any = true;
        output
          ..writeln('--- ${page.pageNumber} ---')
          ..writeln(full);
      }
      return any ? output.toString() : '';
    } finally {
      await document.dispose();
    }
  }

  /// Shows the text of the file. A scan has no text layer, so (after asking)
  /// its pages are read by the user's vision model; [ocr] forces that even
  /// when there is a text layer.
  Future<void> _extractText({bool ocr = false}) async {
    var output = ocr ? '' : await _textLayer();
    if (output.isEmpty) {
      if (!mounted) return;
      final read = _ocrResult ??= await runOcrWithConsent(
        context,
        ref,
        widget.record,
      );
      if (read == null || !mounted) return;
      output = read;
    }
    if (!mounted) return;
    await _showTextSheet(output);
  }

  Future<void> _showTextSheet(String output) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: SelectableText(
                output,
                textDirection: looksRtl(output)
                    ? TextDirection.rtl
                    : TextDirection.ltr,
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: output)),
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(context.l10n.t('share')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    await DocumentExportService(
                      ref.read(storageChannelProvider),
                    ).save(
                      name: '${widget.record.name}.txt',
                      kind: DocumentKind.txt,
                      bytes: Uint8List.fromList(utf8.encode(output)),
                    );
                  },
                  child: Text(context.l10n.t('exportTxt')),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  static const _invert = ColorFilter.matrix([
    -1,
    0,
    0,
    0,
    255,
    0,
    -1,
    0,
    0,
    255,
    0,
    0,
    -1,
    0,
    255,
    0,
    0,
    0,
    1,
    0,
  ]);
}
