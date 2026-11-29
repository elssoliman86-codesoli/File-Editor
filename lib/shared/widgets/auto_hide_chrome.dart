import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shows a top bar while the user is touching the screen and hides it after a
/// few idle seconds, so documents get the whole screen.
class ChromeController extends ChangeNotifier {
  ChromeController({
    this.idle = const Duration(seconds: 4),
    this.immersive = false,
  });

  final Duration idle;

  /// Also hides the Android status and navigation bars while hidden.
  final bool immersive;

  bool _visible = true;
  bool _frozen = false;
  Timer? _timer;

  bool get visible => _visible;

  /// While frozen (search open, editing tools open) the bar never hides.
  set frozen(bool value) {
    if (_frozen == value) return;
    _frozen = value;
    if (value) {
      _timer?.cancel();
      _set(true);
    } else {
      _restart();
    }
  }

  void show() {
    _set(true);
    _restart();
  }

  void hide() {
    if (_frozen) return;
    _timer?.cancel();
    _set(false);
  }

  void _restart() {
    _timer?.cancel();
    if (_frozen) return;
    _timer = Timer(idle, hide);
  }

  void _set(bool value) {
    if (_visible == value) return;
    _visible = value;
    if (immersive) {
      SystemChrome.setEnabledSystemUIMode(
        value ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      );
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (immersive && !_visible) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }
}

/// Lays [bar] over the top of [child] and slides it away when [controller]
/// says so. Any touch on [child] brings it back (the touch itself still
/// reaches [child]).
class AutoHideBar extends StatelessWidget {
  const AutoHideBar({
    required this.controller,
    required this.bar,
    required this.child,
    this.reserveSpace = false,
    super.key,
  });

  /// Keeps the content [kToolbarHeight] lower (the child is expected to
  /// handle the status-bar inset itself). Used while the user is typing, so the
  /// bar never covers the line being edited).
  final bool reserveSpace;

  final ChromeController controller;
  final PreferredSizeWidget bar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => controller.show(),
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              padding: EdgeInsets.only(
                top: reserveSpace ? kToolbarHeight : 0,
              ),
              child: child,
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => IgnorePointer(
              ignoring: !controller.visible,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                offset: controller.visible
                    ? Offset.zero
                    : const Offset(0, -1.2),
                child: Material(
                  elevation: 4,
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(bottom: false, child: bar),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
