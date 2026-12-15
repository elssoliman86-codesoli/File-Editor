import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/preferences/ai_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('defaults', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final prefs = await container
        .read(aiPreferencesProvider.notifier)
        .loaded();
    expect(prefs, const AiPreferences());
    expect(prefs.mode, AiResponseMode.adaptive);
    expect(prefs.sendTemperature, isTrue);
  });

  test('saved preferences survive a restart', () async {
    final first = ProviderContainer();
    await first.read(aiPreferencesProvider.notifier).loaded();
    await first
        .read(aiPreferencesProvider.notifier)
        .save(
          const AiPreferences(
            mode: AiResponseMode.educational,
            detail: 5,
            length: 2,
            formality: 4,
            creativity: 1,
            depth: 5,
            technical: 2,
            sendTemperature: false,
          ),
        );
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    final loaded = await second
        .read(aiPreferencesProvider.notifier)
        .loaded();
    expect(loaded.mode, AiResponseMode.educational);
    expect(loaded.detail, 5);
    expect(loaded.length, 2);
    expect(loaded.formality, 4);
    expect(loaded.creativity, 1);
    expect(loaded.depth, 5);
    expect(loaded.technical, 2);
    expect(loaded.sendTemperature, isFalse);
  });

  test('levels are kept inside 1..5 and unknown modes fall back', () async {
    SharedPreferences.setMockInitialValues({
      'aiprefs.mode': 'nonsense',
      'aiprefs.detail': 99,
      'aiprefs.length': -4,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final loaded = await container
        .read(aiPreferencesProvider.notifier)
        .loaded();
    expect(loaded.mode, AiResponseMode.adaptive);
    expect(loaded.detail, 5);
    expect(loaded.length, 1);
    expect(const AiPreferences().copyWith(creativity: 12).creativity, 5);
  });

  test('reset restores the defaults', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(aiPreferencesProvider.notifier);
    await controller.loaded();
    await controller.save(const AiPreferences(detail: 5));
    await controller.reset();
    expect(container.read(aiPreferencesProvider), const AiPreferences());
  });
}
