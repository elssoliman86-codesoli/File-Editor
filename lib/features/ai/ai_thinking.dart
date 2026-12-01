import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The waiting animation: a glowing sparkle with orbiting dots and a label
/// that changes smoothly. Static when the system asks to reduce motion.
class AiThinking extends StatefulWidget {
  const AiThinking({super.key, required this.label, this.sublabel = ''});

  final String label;
  final String sublabel;

  @override
  State<AiThinking> createState() => _AiThinkingState();
}

class _AiThinkingState extends State<AiThinking>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 150,
            height: 150,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value;
                final pulse = 0.5 + 0.5 * math.sin(t * 2 * math.pi);
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 96 + 18 * pulse,
                      height: 96 + 18 * pulse,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            scheme.primary.withAlpha((90 + 70 * pulse).round()),
                            scheme.primary.withAlpha(0),
                          ],
                        ),
                      ),
                    ),
                    for (var i = 0; i < 3; i++)
                      Transform.translate(
                        offset: Offset.fromDirection(
                          (t + i / 3) * 2 * math.pi,
                          58,
                        ),
                        child: Container(
                          width: 11 - i * 2,
                          height: 11 - i * 2,
                          decoration: BoxDecoration(
                            color: i == 0 ? scheme.tertiary : scheme.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    Transform.rotate(
                      angle: math.sin(t * 2 * math.pi) * 0.18,
                      child: Icon(
                        Icons.auto_awesome_rounded,
                        size: 52,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 18),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            child: Text(
              widget.label,
              key: ValueKey(widget.label),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          if (widget.sublabel.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              widget.sublabel,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}
