import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/settings/settings_controller.dart';
import '../../l10n/app_localizations.dart';

/// Smallest and largest text size the editors offer.
const double minTextSize = 12;
const double maxTextSize = 40;

/// App-bar button that opens a small panel to make the editor text larger or
/// smaller. The size is the app-wide editor size, so it is remembered.
class TextSizeButton extends ConsumerWidget {
  const TextSizeButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    key: const ValueKey('text-size-button'),
    tooltip: context.l10n.t('textSize'),
    onPressed: () => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => const TextSizePanel(),
    ),
    icon: const Icon(Icons.text_fields_rounded),
  );
}

class TextSizePanel extends ConsumerWidget {
  const TextSizePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(settingsProvider);
    final size = settings.editorFontSize.clamp(minTextSize, maxTextSize);
    void set(double value) {
      final current = ref.read(settingsProvider);
      ref
          .read(settingsProvider.notifier)
          .update(
            current.copyWith(
              editorFontSize: value.clamp(minTextSize, maxTextSize),
            ),
          );
    }

    void step(double delta) =>
        set(ref.read(settingsProvider).editorFontSize + delta);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.t('textSize'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton.filledTonal(
                  key: const ValueKey('text-size-down'),
                  tooltip: l10n.t('smallerText'),
                  onPressed: size > minTextSize ? () => step(-1) : null,
                  icon: const Icon(Icons.text_decrease_rounded),
                ),
                Expanded(
                  child: Slider(
                    key: const ValueKey('text-size-slider'),
                    value: size.toDouble(),
                    min: minTextSize,
                    max: maxTextSize,
                    divisions: (maxTextSize - minTextSize).round(),
                    label: size.round().toString(),
                    onChanged: set,
                  ),
                ),
                IconButton.filledTonal(
                  key: const ValueKey('text-size-up'),
                  tooltip: l10n.t('largerText'),
                  onPressed: size < maxTextSize ? () => step(1) : null,
                  icon: const Icon(Icons.text_increase_rounded),
                ),
              ],
            ),
            Text(
              size.round().toString(),
              key: const ValueKey('text-size-value'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ],
        ),
      ),
    );
  }
}
