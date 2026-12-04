import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'ai_client.dart';
import 'ai_helper.dart';

/// The optional web chat helper (ChatGPT, Claude, Gemini… in a browser view).
class AiWebChatConfig {
  const AiWebChatConfig({this.enabled = false, this.url = ''});

  final bool enabled;
  final String url;

  /// A usable https address, or null when the helper is off.
  Uri? get address {
    if (!enabled) return null;
    var text = url.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
      return null;
    }
    return uri.scheme == 'https' || uri.scheme == 'http' ? uri : null;
  }
}

final aiWebChatProvider =
    NotifierProvider<AiWebChatController, AiWebChatConfig>(
      AiWebChatController.new,
    );

class AiWebChatController extends Notifier<AiWebChatConfig> {
  Future<void>? _loading;

  @override
  AiWebChatConfig build() {
    _loading = _load();
    return const AiWebChatConfig();
  }

  Future<AiWebChatConfig> loaded() async {
    await _loading;
    return state;
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    state = AiWebChatConfig(
      enabled: p.getBool('ai.web.enabled') ?? false,
      url: p.getString('ai.web.url') ?? '',
    );
  }

  Future<void> save(AiWebChatConfig next) async {
    state = next;
    final p = await SharedPreferences.getInstance();
    await Future.wait([
      p.setBool('ai.web.enabled', next.enabled),
      p.setString('ai.web.url', next.url.trim()),
    ]);
  }
}

/// What the bridge needs from a browser view. A fake is used in tests.
abstract class AiChatDriver {
  Future<void> load(Uri address);

  /// Runs JavaScript and returns its result as text.
  Future<String> eval(String script);
}

/// Real driver over Android's WebView. Cookies persist in the WebView's own
/// storage, so a login made once is kept.
class WebViewChatDriver implements AiChatDriver {
  WebViewChatDriver() {
    controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      // Without the `wv` marker some sites (including Google sign-in) refuse
      // to work inside an embedded view.
      ..setUserAgent(
        'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36',
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            final c = _pageLoaded;
            if (c != null && !c.isCompleted) c.complete();
          },
          onWebResourceError: (error) {
            final c = _pageLoaded;
            if (error.isForMainFrame == true && c != null && !c.isCompleted) {
              c.completeError(AiException('Page error: ${error.description}'));
            }
          },
        ),
      );
  }

  final WebViewController controller = WebViewController();
  Completer<void>? _pageLoaded;

  @override
  Future<void> load(Uri address) async {
    final done = Completer<void>();
    _pageLoaded = done;
    await controller.loadRequest(address);
    await done.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () => throw const AiException('The chat page did not load.'),
    );
  }

  @override
  Future<String> eval(String script) async {
    final result = await controller.runJavaScriptReturningResult(script);
    final text = result.toString();
    if (text.startsWith('"')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is String) return decoded;
      } on FormatException {
        // fall through
      }
    }
    return text;
  }
}

/// Thrown when the user skips the web chat helper.
class AiHelperSkipped implements Exception {
  const AiHelperSkipped();
  @override
  String toString() => 'The chat helper was skipped.';
}

/// Types a question into the user's web chat, waits for the complete reply and
/// returns it. Sites differ, so the page script tries the common selectors of
/// ChatGPT, Claude, Gemini and generic chat pages. When the page asks for a
/// sign-in the bridge waits for the user to do it in the visible view; when
/// the message cannot be typed or sent automatically, the question is copied
/// to the clipboard and the bridge keeps waiting while the user pastes and
/// sends it by hand. [status] always says what is happening (an l10n key).
class AiWebChatBridge implements AiHelper {
  AiWebChatBridge(
    this.address, {
    AiChatDriver? driver,
    this.poll = const Duration(milliseconds: 1500),
    this.inputWait = const Duration(seconds: 25),
    this.loginWait = const Duration(minutes: 4),
    this.replyStart = const Duration(seconds: 90),
    this.replyLimit = const Duration(minutes: 12),
    this.manualWait = const Duration(minutes: 5),
    this.settle = const Duration(milliseconds: 1500),
    this.stablePolls = 4,
  }) : driver = driver ?? WebViewChatDriver();

  final Uri address;
  final AiChatDriver driver;
  final Duration poll;
  final Duration inputWait;
  final Duration loginWait;
  final Duration replyStart;
  final Duration replyLimit;
  final Duration manualWait;
  final Duration settle;
  final int stablePolls;

  /// Key (see l10n) of what the bridge is doing now; empty when idle.
  final ValueNotifier<String> status = ValueNotifier('');

  bool _skipped = false;

  /// Gives up on the helper; the pending [ask] throws [AiHelperSkipped].
  void skip() => _skipped = true;

  void _check() {
    if (_skipped) throw const AiHelperSkipped();
  }

  /// The controller to show in a `WebViewWidget`, or null with a fake driver.
  WebViewController? get webController {
    final d = driver;
    return d is WebViewChatDriver ? d.controller : null;
  }

  static const _install = r'''
(function () {
  if (window.__midad) return 'ready';
  var q = function (sels) {
    for (var i = 0; i < sels.length; i++) {
      var el = document.querySelector(sels[i]);
      if (el) return el;
    }
    return null;
  };
  var INPUTS = ['#prompt-textarea', 'div[contenteditable="true"][role="textbox"]',
    'rich-textarea div[contenteditable="true"]', 'div.ProseMirror[contenteditable="true"]',
    'div[contenteditable="true"]', 'textarea'];
  var SEND = ['button[data-testid="send-button"]', 'button[aria-label*="Send" i]',
    'button[aria-label*="إرسال"]', 'button[aria-label*="Submit" i]',
    'button.send-button', 'button[type="submit"]'];
  var STOP = ['button[data-testid="stop-button"]', 'button[aria-label*="Stop" i]',
    'button[aria-label*="إيقاف"]'];
  var REPLIES = ['[data-message-author-role="assistant"]', 'div.font-claude-message',
    'div[data-is-streaming]', 'message-content', 'model-response .markdown',
    '.model-response-text', '.markdown'];
  var replies = function () {
    for (var i = 0; i < REPLIES.length; i++) {
      var n = document.querySelectorAll(REPLIES[i]);
      if (n.length) return Array.prototype.slice.call(n);
    }
    return [];
  };
  var lines = function (text) {
    var out = {};
    String(text || '').split('\n').forEach(function (l) {
      l = l.trim();
      if (l) out[l] = true;
    });
    return out;
  };
  window.__midad = {
    base: {}, sent: {},
    // Remembers what the page shows before the question is sent, so that
    // anything new afterwards can be read even on a site whose reply
    // elements are unknown.
    mark: function (text) {
      this.base = lines(document.body ? document.body.innerText : '');
      this.sent = lines(text);
      return 'marked';
    },
    fresh: function () {
      var now = String(document.body ? document.body.innerText : '').split('\n');
      var out = [];
      for (var i = 0; i < now.length; i++) {
        var l = now[i].trim();
        if (l.length > 2 && !this.base[l] && !this.sent[l]) out.push(l);
      }
      return out.join('\n');
    },
    hasInput: function () { return q(INPUTS) ? 'yes' : 'no'; },
    count: function () { return replies().length; },
    send: function (text) {
      var el = q(INPUTS);
      if (!el) return 'no-input';
      el.focus();
      var read = function () {
        return ((el.value !== undefined ? el.value : el.innerText) || '').trim().length;
      };
      if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') {
        var setter = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value').set;
        setter.call(el, text);
        el.dispatchEvent(new Event('input', { bubbles: true }));
      } else {
        var sel = window.getSelection();
        var range = document.createRange();
        range.selectNodeContents(el);
        sel.removeAllRanges();
        sel.addRange(range);
        var ok = false;
        try { ok = document.execCommand('insertText', false, text); } catch (e) {}
        if (!ok || read() === 0) {
          try {
            var data = new DataTransfer();
            data.setData('text/plain', text);
            el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
          } catch (e) {}
        }
        if (read() === 0) {
          el.textContent = text;
        }
        el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }));
      }
      return read() > 0 ? 'typed' : 'empty';
    },
    landed: function () {
      var el = q(INPUTS);
      var left = el ? ((el.value !== undefined ? el.value : el.innerText) || '').trim().length : 0;
      return (left === 0 || !!q(STOP)) ? 'yes' : 'no';
    },
    click: function () {
      var b = q(SEND);
      if (b && !b.disabled) { b.click(); return 'clicked'; }
      var el = q(INPUTS);
      if (el) {
        var ev = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true };
        el.dispatchEvent(new KeyboardEvent('keydown', ev));
        el.dispatchEvent(new KeyboardEvent('keyup', ev));
        return 'enter';
      }
      return 'no-send';
    },
    state: function () {
      var r = replies();
      var last = r.length ? r[r.length - 1] : null;
      return JSON.stringify({ count: r.length, text: last ? (last.innerText || '') : '', busy: !!q(STOP), fresh: this.fresh() });
    }
  };
  return 'ready';
})()
''';

  Future<String> _call(String expression) async {
    await driver.eval(_install);
    return driver.eval(expression);
  }

  Future<bool> _waitForInput(Duration limit) async {
    final deadline = DateTime.now().add(limit);
    while (DateTime.now().isBefore(deadline)) {
      _check();
      try {
        if (await _call('window.__midad.hasInput()') == 'yes') return true;
      } on Object {
        // The page is still navigating; try again.
      }
      await Future<void>.delayed(poll);
    }
    return false;
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on Object {
      // No clipboard (tests): the user can still type the question.
    }
  }

  @override
  Future<String> ask(String prompt) async {
    _skipped = false;
    try {
      return await _ask(prompt);
    } finally {
      status.value = '';
    }
  }

  Future<String> _ask(String prompt) async {
    status.value = 'aiWebLoading';
    await driver.load(address);

    // 1. Wait for the chat box. A sign-in page never shows one: say so and
    //    keep waiting while the user signs in inside the view.
    var hasInput = await _waitForInput(inputWait);
    if (!hasInput) {
      status.value = 'aiWebNeedLogin';
      hasInput = await _waitForInput(loginWait);
    }
    if (!hasInput) {
      await _copy(prompt);
      throw const AiException(
        'No chat box found on the page. Sign in from Settings first.',
      );
    }
    _check();
    await Future<void>.delayed(settle); // let the page finish hydrating

    // 2. Type and send, checking each step really happened.
    status.value = 'aiWebSending';
    final before = int.tryParse(await _call('window.__midad.count()')) ?? 0;
    await _call('window.__midad.mark(${jsonEncode(prompt)})');
    var delivered = false;
    for (var attempt = 0; attempt < 3 && !delivered; attempt++) {
      _check();
      final typed = await _call('window.__midad.send(${jsonEncode(prompt)})');
      if (typed != 'typed') {
        await Future<void>.delayed(poll);
        continue;
      }
      await Future<void>.delayed(settle);
      for (var click = 0; click < 3 && !delivered; click++) {
        final sent = await _call('window.__midad.click()');
        if (sent == 'no-send') break;
        await Future<void>.delayed(settle);
        // Let the page react, then see whether the box emptied (or the stop
        // button appeared): that is how a sent message looks.
        for (var look = 0; look < 3 && !delivered; look++) {
          delivered = await _call('window.__midad.landed()') == 'yes';
          if (!delivered) await Future<void>.delayed(poll);
        }
      }
    }

    // 3. Wait for a complete reply. When the message could not be sent by the
    //    script the question is on the clipboard and the user sends it.
    if (!delivered) {
      await _copy(prompt);
      status.value = 'aiWebManual';
      return _waitReply(before, startLimit: manualWait);
    }
    status.value = 'aiWebWaiting';
    return _waitReply(before, startLimit: replyStart);
  }

  /// A reply is complete when it exists, the stop button is gone and the text
  /// has not changed for a few polls. The wait has no fixed length while the
  /// chat shows it is working (thinking models can take minutes); it ends when
  /// nothing happens for [startLimit] or after [replyLimit] in all.
  Future<String> _waitReply(int before, {required Duration startLimit}) async {
    final started = DateTime.now();
    var progressAt = started;
    var last = '';
    var stable = 0;
    var errors = 0;
    while (DateTime.now().difference(started) < replyLimit) {
      _check();
      await Future<void>.delayed(poll);
      final String raw;
      try {
        raw = await _call('window.__midad.state()');
        errors = 0;
      } on Object {
        // The page is navigating or reloading: that is not the end.
        if (++errors > 12) {
          throw const AiException('The chat page stopped responding.');
        }
        continue;
      }
      final state = parseState(raw);
      if (state == null) continue;
      if (state.busy) progressAt = DateTime.now();
      final byElement = state.count > before && state.text.trim().isNotEmpty;
      // Sites whose reply element is unknown: whatever new text appeared.
      final text = byElement
          ? state.text
          : (state.fresh.trim().length >= 120 ? state.fresh : '');
      if (text.isEmpty) {
        if (DateTime.now().difference(progressAt) > startLimit) {
          throw const AiException('The chat did not answer in time.');
        }
        continue;
      }
      if (state.busy || text != last) {
        last = text;
        stable = 0;
        progressAt = DateTime.now();
        continue;
      }
      stable++;
      if (stable >= stablePolls) return text.trim();
    }
    if (last.trim().isNotEmpty) return last.trim();
    throw const AiException('The chat did not answer in time.');
  }

  /// Reads the page script's state report; null when it is not valid.
  static ({int count, String text, bool busy, String fresh})? parseState(
    String raw,
  ) {
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      return (
        count: (json['count'] as num?)?.toInt() ?? 0,
        text: '${json['text'] ?? ''}',
        busy: json['busy'] == true,
        fresh: '${json['fresh'] ?? ''}',
      );
    } on FormatException {
      return null;
    }
  }
}
