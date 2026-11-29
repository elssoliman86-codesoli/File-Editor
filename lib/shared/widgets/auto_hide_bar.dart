import 'dart:async';

import 'package:flutter/material.dart';

/// Tracks whether a document's chrome (top bar, toolbars) is visible.
///
/// The bar starts visible, hides itself after [idleDelay] without interaction
/// and can be revealed again by the user at any time.
class ChromeVisibility extends ChangeNotifier {
  ChromeVisibility({this.idleDelay = const Duration(seconds: 4)});

  final Duration idleDelay;
  Timer? _timer;
  bool _visible = true;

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
      notifyListeners();
    }
    _restart();
  }

  /// Shows the bar and keeps it visible until [show] or [toggle] is called.
  void showPersistent() {
    _timer?.cancel();
    if (!_visible) {
      _visible = true;
      notifyListeners();
    }
  }

  /// Hides the bar immediately.
  void hide() {
    _timer?.cancel();
    if (_visible) {
      _visible = false;
      notifyListeners();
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

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Collapses and expands a bar with a short, smooth size transition.
///
/// The child keeps its natural height while it is clipped away, so an
/// AppBar or toolbar is never squeezed mid-animation.
class AutoHideBar extends StatefulWidget {
  const AutoHideBar({
    required this.visible,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
    this.alignment = -1,
    super.key,
  });

  final bool visible;
  final Widget child;
  final Duration duration;

  /// -1 collapses towards the top edge, 1 towards the bottom edge.
  final double alignment;

  @override
  State<AutoHideBar> createState() => _AutoHideBarState();
}

class _AutoHideBarState extends State<AutoHideBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: widget.visible ? 1 : 0,
  );
  late final Animation<double> _animation = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didUpdateWidget(AutoHideBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (widget.visible) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizeTransition(
      sizeFactor: _animation,
      axisAlignment: widget.alignment,
      child: widget.child,
    );
  }
}

/// A thin, invisible strip placed over the top of a document page so that a
/// tap brings the hidden top bar back without disturbing normal editing taps.
class ToolbarRevealStrip extends StatelessWidget {
  const ToolbarRevealStrip({required this.onTap, this.height = 32, super.key});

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
