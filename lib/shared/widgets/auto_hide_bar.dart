import 'dart:async';

import 'package:flutter/material.dart';

/// Tracks whether a document's chrome (top bar and toolbars) is visible.
///
/// The bar starts visible, hides itself after [idleDelay] without a touch and
/// comes back on demand. It is a plain [ChangeNotifier] so a page can rebuild
/// with an [AnimatedBuilder] instead of calling setState from a timer.
class ChromeVisibility extends ChangeNotifier {
  ChromeVisibility({this.idleDelay = const Duration(seconds: 4)});

  final Duration idleDelay;
  Timer? _timer;
  bool _visible = true;
  bool _disposed = false;

  bool get isVisible => _visible;

  /// Starts the idle countdown. Call once from initState.
  void start() {
    if (_visible) _restart();
  }

  /// Shows the bar and restarts the idle countdown.
  void show() {
    _timer?.cancel();
    if (!_visible) {
      _visible = true;
      _notify();
    }
    _restart();
  }

  /// Shows the bar and keeps it visible until [show] or [toggle] is called.
  void showPersistent() {
    _timer?.cancel();
    if (!_visible) {
      _visible = true;
      _notify();
    }
  }

  /// Hides the bar immediately.
  void hide() {
    _timer?.cancel();
    if (_visible) {
      _visible = false;
      _notify();
    }
  }

  void toggle() {
    if (_visible) {
      hide();
    } else {
      show();
    }
  }

  void _restart() {
    _timer?.cancel();
    _timer = Timer(idleDelay, hide);
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// A thin, nearly invisible strip over the top edge of a document page.
///
/// When the top bar is hidden this strip catches the tap that brings it back,
/// so the user never has to hit an exact icon. It is deliberately short and
/// only present while the bar is hidden, so editing taps are unaffected.
class ToolbarRevealStrip extends StatelessWidget {
  const ToolbarRevealStrip({required this.onTap, this.height = 34, super.key});

  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: const SizedBox.expand(),
      ),
    );
  }
}
