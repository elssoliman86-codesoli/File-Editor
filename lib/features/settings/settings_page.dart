import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../ai/preferences/ai_preferences_sheet.dart';
import '../../core/settings/app_settings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/settings/settings_controller.dart';
import '../../l10n/app_localizations.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(settingsProvider);
    final controller = ref.read(settingsProvider.notifier);
    void update(AppSettings next) => controller.update(next);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('settings'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          _section(context, l10n.t('appearance')),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.dark_mode_outlined),
                  title: Text(l10n.t('appearance')),
                  trailing: DropdownButton<ThemeMode>(
                    value: settings.themeMode,
                    underline: const SizedBox(),
                    items: [
                      DropdownMenuItem(
                        value: ThemeMode.dark,
                        child: Text(l10n.t('darkMode')),
                      ),
                      DropdownMenuItem(
                        value: ThemeMode.light,
                        child: Text(l10n.t('lightMode')),
                      ),
                      DropdownMenuItem(
                        value: ThemeMode.system,
                        child: Text(l10n.t('systemMode')),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null)
                        update(settings.copyWith(themeMode: value));
                    },
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: Text(l10n.t('accentColor')),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < AppPalette.accents.length; i++)
                          InkWell(
                            key: ValueKey('accent-$i'),
                            customBorder: const CircleBorder(),
                            onTap: () => update(settings.copyWith(accent: i)),
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: AppPalette.accents[i],
                                shape: BoxShape.circle,
                                border: settings.accent == i
                                    ? Border.all(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                        width: 3,
                                      )
                                    : null,
                              ),
                              child: settings.accent == i
                                  ? const Icon(
                                      Icons.check_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    )
                                  : null,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SwitchListTile(
                  title: Text(l10n.t('amoled')),
                  value: settings.amoled,
                  onChanged: (v) => update(settings.copyWith(amoled: v)),
                ),
                SwitchListTile(
                  title: Text(l10n.t('highContrast')),
                  value: settings.highContrast,
                  onChanged: (v) => update(settings.copyWith(highContrast: v)),
                ),
                ListTile(
                  leading: const Icon(Icons.language_rounded),
                  title: Text(l10n.t('language')),
                  trailing: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'ar', label: Text('العربية')),
                      ButtonSegment(value: 'en', label: Text('English')),
                    ],
                    selected: {settings.locale.languageCode},
                    onSelectionChanged: (values) =>
                        update(settings.copyWith(locale: Locale(values.first))),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _section(context, l10n.t('editor')),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: Text(l10n.t('fontSize')),
                  subtitle: Slider(
                    value: settings.editorFontSize,
                    min: 12,
                    max: 40,
                    divisions: 28,
                    label: settings.editorFontSize.round().toString(),
                    onChanged: (v) =>
                        update(settings.copyWith(editorFontSize: v)),
                  ),
                  trailing: Text(settings.editorFontSize.round().toString()),
                ),
                SwitchListTile(
                  title: Text(l10n.t('defaultRtl')),
                  value: settings.defaultRtl,
                  onChanged: (v) => update(settings.copyWith(defaultRtl: v)),
                ),
                ListTile(
                  title: Text(l10n.t('autosave')),
                  subtitle: Text(
                    '${settings.autosaveSeconds} ${l10n.t('lines')}',
                  ),
                  trailing: DropdownButton<int>(
                    value: settings.autosaveSeconds,
                    items: const [5, 12, 30, 60]
                        .map(
                          (v) =>
                              DropdownMenuItem(value: v, child: Text('$v s')),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null)
                        update(settings.copyWith(autosaveSeconds: v));
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _section(context, l10n.t('aiSettings')),
          Card(
            child: Column(
              children: [
                ListTile(
                  key: const ValueKey('settings-ai'),
                  leading: const Icon(Icons.auto_awesome_rounded),
                  title: Text(l10n.t('aiGenerator')),
                  subtitle: Text(l10n.t('aiSettingsSub')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/ai-settings'),
                ),
                ListTile(
                  key: const ValueKey('settings-ai-prefs'),
                  leading: const Icon(Icons.tune_rounded),
                  title: Text(l10n.t('aiPrefs')),
                  subtitle: Text(l10n.t('aiPrefsSub')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showAiPreferencesSheet(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _section(context, l10n.t('about')),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: Text(l10n.t('about')),
                  subtitle: const Text('Midad 0.1.0'),
                  onTap: () => context.push('/about'),
                ),
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: Text(l10n.t('privacyPolicy')),
                  onTap: () => context.push('/about'),
                ),
                ListTile(
                  leading: const Icon(Icons.rule_rounded),
                  title: Text(l10n.t('limitations')),
                  onTap: () => context.push('/about'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}
