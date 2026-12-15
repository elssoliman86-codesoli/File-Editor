import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import 'ai_preferences.dart';

/// Opens the AI preferences over whatever screen is showing (the editor's
/// assistant panel, or Settings). It is a sheet, not a separate screen, so
/// nobody has to leave their document to change how the assistant answers.
Future<void> showAiPreferencesSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => const AiPreferencesView(),
  );
}

String aiModeLabel(AppLocalizations l10n, AiResponseMode mode) =>
    l10n.t(switch (mode) {
      AiResponseMode.adaptive => 'aiModeAdaptive',
      AiResponseMode.analytical => 'aiModeAnalytical',
      AiResponseMode.educational => 'aiModeEducational',
      AiResponseMode.concise => 'aiModeConcise',
    });

IconData aiModeIcon(AiResponseMode mode) => switch (mode) {
  AiResponseMode.adaptive => Icons.auto_awesome_rounded,
  AiResponseMode.analytical => Icons.account_tree_rounded,
  AiResponseMode.educational => Icons.school_rounded,
  AiResponseMode.concise => Icons.bolt_rounded,
};

class AiPreferencesView extends ConsumerWidget {
  const AiPreferencesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final prefs = ref.watch(aiPreferencesProvider);
    final controller = ref.read(aiPreferencesProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    Widget slider(String labelKey, int value, AiPreferences Function(int) set) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(l10n.t(labelKey))),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    l10n.t('aiLevel$value'),
                    style: TextStyle(
                      color: scheme.onPrimaryContainer,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            Slider(
              value: value.toDouble(),
              min: AiPreferences.minLevel.toDouble(),
              max: AiPreferences.maxLevel.toDouble(),
              divisions: AiPreferences.maxLevel - AiPreferences.minLevel,
              label: l10n.t('aiLevel$value'),
              onChanged: (v) => controller.save(set(v.round())),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.t('aiPrefs'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            l10n.t('aiPrefsSub'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Text(l10n.t('aiMode'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in AiResponseMode.values)
                ChoiceChip(
                  key: ValueKey('ai-mode-${mode.name}'),
                  avatar: Icon(aiModeIcon(mode), size: 18),
                  label: Text(aiModeLabel(l10n, mode)),
                  selected: prefs.mode == mode,
                  onSelected: (_) =>
                      controller.save(prefs.copyWith(mode: mode)),
                ),
            ],
          ),
          const SizedBox(height: 18),
          slider(
            'aiPrefDetail',
            prefs.detail,
            (v) => prefs.copyWith(detail: v),
          ),
          slider(
            'aiPrefLength',
            prefs.length,
            (v) => prefs.copyWith(length: v),
          ),
          slider(
            'aiPrefFormality',
            prefs.formality,
            (v) => prefs.copyWith(formality: v),
          ),
          slider(
            'aiPrefCreativity',
            prefs.creativity,
            (v) => prefs.copyWith(creativity: v),
          ),
          slider('aiPrefDepth', prefs.depth, (v) => prefs.copyWith(depth: v)),
          slider(
            'aiPrefTechnical',
            prefs.technical,
            (v) => prefs.copyWith(technical: v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.t('aiPrefTemperature')),
            subtitle: Text(l10n.t('aiPrefTemperatureSub')),
            value: prefs.sendTemperature,
            onChanged: (v) =>
                controller.save(prefs.copyWith(sendTemperature: v)),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: controller.reset,
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(l10n.t('aiPrefReset')),
            ),
          ),
        ],
      ),
    );
  }
}
