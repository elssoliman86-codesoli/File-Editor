import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'ai_theme.dart';

/// A row of design choices: "auto" (the model picks) and one chip per theme.
class AiThemePicker extends StatelessWidget {
  const AiThemePicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  /// The chosen theme id; null = automatic.
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SingleChildScrollView(
      key: const ValueKey('ai-themes'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: ChoiceChip(
              key: const ValueKey('ai-theme-auto'),
              avatar: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(l10n.t('aiThemeAuto')),
              selected: selected == null,
              onSelected: (_) => onSelected(null),
            ),
          ),
          for (final t in AiTheme.presets)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: ChoiceChip(
                key: ValueKey('ai-theme-${t.id}'),
                avatar: _ThemeDots(t),
                label: Text(l10n.t('aiTheme_${t.id}')),
                selected: selected == t.id,
                onSelected: (_) => onSelected(t.id),
              ),
            ),
        ],
      ),
    );
  }
}

/// Two small dots in the colours of a design.
class _ThemeDots extends StatelessWidget {
  const _ThemeDots(this.theme);
  final AiTheme theme;

  static Color _color(String hex) =>
      Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

  @override
  Widget build(BuildContext context) {
    Widget dot(String hex) => Container(
      width: 11,
      height: 11,
      decoration: BoxDecoration(color: _color(hex), shape: BoxShape.circle),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        dot(theme.accent),
        const SizedBox(width: 2),
        dot(theme.accent2),
      ],
    );
  }
}
