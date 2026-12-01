import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import 'ai_client.dart';
import 'ai_config.dart';
import 'ai_web_chat.dart';

/// Base URL, API key, connection test and the one main model.
class AiSettingsPage extends ConsumerStatefulWidget {
  const AiSettingsPage({super.key});

  @override
  ConsumerState<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends ConsumerState<AiSettingsPage> {
  final _base = TextEditingController();
  final _key = TextEditingController();
  List<String> _models = const [];
  String _model = '';
  int _timeout = AiConfig.defaultTimeoutMinutes;
  bool _hideKey = true;
  bool _testing = false;
  String? _error;
  bool _connected = false;
  bool _loaded = false;
  bool _webLoaded = false;
  final _webUrl = TextEditingController();

  @override
  void dispose() {
    _base.dispose();
    _key.dispose();
    _webUrl.dispose();
    super.dispose();
  }

  void _fill(AiConfig config) {
    if (_loaded) return;
    _loaded = true;
    _base.text = config.baseUrl;
    _key.text = config.apiKey;
    _model = config.model;
    _timeout = config.timeoutMinutes;
  }

  AiConfig get _config => AiConfig(
    baseUrl: _base.text,
    apiKey: _key.text,
    model: _model,
    timeoutMinutes: _timeout,
  );

  Future<void> _pickTimeout(int minutes) async {
    setState(() => _timeout = minutes);
    await ref.read(aiConfigProvider.notifier).save(_config);
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _error = null;
      _connected = false;
    });
    try {
      final models = await AiClient(_config).listModels();
      if (!mounted) return;
      setState(() {
        _models = models;
        _connected = true;
        if (!models.contains(_model)) _model = '';
      });
      await ref.read(aiConfigProvider.notifier).save(_config);
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _pick(String model) async {
    setState(() => _model = model);
    await ref.read(aiConfigProvider.notifier).save(_config);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    _fill(ref.watch(aiConfigProvider));
    // The stored config may arrive after the first frame.
    ref.listen(aiConfigProvider, (_, next) {
      if (_base.text.isEmpty && _key.text.isEmpty) {
        _base.text = next.baseUrl;
        _key.text = next.apiKey;
        setState(() {
          _model = next.model;
          _timeout = next.timeoutMinutes;
        });
      }
    });
    ref.listen(aiWebChatProvider, (_, next) {
      if (_webUrl.text.isEmpty) _webUrl.text = next.url;
    });
    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('aiSettings'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                colors: [
                  scheme.primary.withAlpha(46),
                  scheme.tertiary.withAlpha(30),
                ],
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  color: scheme.primary,
                  size: 34,
                ),
                const SizedBox(width: 14),
                Expanded(child: Text(l10n.t('aiKeyNote'))),
              ],
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            key: const ValueKey('ai-base-url'),
            controller: _base,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: l10n.t('aiBaseUrl'),
              hintText: 'https://api.example.com/v1',
              prefixIcon: const Icon(Icons.link_rounded),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('ai-api-key'),
            controller: _key,
            obscureText: _hideKey,
            textDirection: TextDirection.ltr,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.t('aiApiKey'),
              prefixIcon: const Icon(Icons.key_rounded),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _hideKey
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () => setState(() => _hideKey = !_hideKey),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            l10n.t('aiTimeout'),
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(l10n.t('aiTimeoutHint')),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in AiConfig.timeoutChoices)
                ChoiceChip(
                  key: ValueKey('ai-timeout-$m'),
                  label: Text('$m ${l10n.t('aiMinutes')}'),
                  selected: _timeout == m,
                  onSelected: (_) => _pickTimeout(m),
                ),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('ai-test'),
            onPressed: _testing ? null : _test,
            icon: _testing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.wifi_tethering_rounded),
            label: Text(l10n.t('aiTest')),
          ),
          if (_connected) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.check_circle_rounded, color: scheme.primary),
                const SizedBox(width: 8),
                Text('${l10n.t('aiConnected')} (${_models.length})'),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                _error!,
                textDirection: TextDirection.ltr,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ],
          const SizedBox(height: 22),
          Text(
            l10n.t('aiMainModel'),
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (_model.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.memory_rounded),
                title: Text(_model, textDirection: TextDirection.ltr),
                subtitle: Text(l10n.t('aiMainModelHint')),
                trailing: const Icon(Icons.star_rounded, color: Colors.amber),
              ),
            )
          else
            Text(l10n.t('aiNoModel')),
          if (_models.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(l10n.t('aiModels')),
            const SizedBox(height: 6),
            for (final id in _models)
              ListTile(
                key: ValueKey('ai-model-$id'),
                dense: true,
                leading: Icon(
                  id == _model
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: id == _model ? scheme.primary : null,
                ),
                title: Text(id, textDirection: TextDirection.ltr),
                onTap: () => _pick(id),
              ),
          ],
          const SizedBox(height: 26),
          _webChatCard(context),
        ],
      ),
    );
  }

  /// Optional web chat helper: switch, address, sign-in.
  Widget _webChatCard(BuildContext context) {
    final l10n = context.l10n;
    final web = ref.watch(aiWebChatProvider);
    final controller = ref.read(aiWebChatProvider.notifier);
    if (!_webLoaded) {
      _webLoaded = true;
      _webUrl.text = web.url;
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const ValueKey('ai-web-switch'),
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.forum_outlined),
              title: Text(l10n.t('aiWebChat')),
              subtitle: Text(l10n.t('aiWebChatSub')),
              value: web.enabled,
              onChanged: (value) => controller.save(
                AiWebChatConfig(enabled: value, url: _webUrl.text),
              ),
            ),
            if (web.enabled) ...[
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('ai-web-url'),
                controller: _webUrl,
                keyboardType: TextInputType.url,
                textDirection: TextDirection.ltr,
                autocorrect: false,
                onChanged: (value) =>
                    controller.save(AiWebChatConfig(enabled: true, url: value)),
                decoration: InputDecoration(
                  labelText: l10n.t('aiWebUrl'),
                  hintText: 'https://chatgpt.com',
                  prefixIcon: const Icon(Icons.public_rounded),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                key: const ValueKey('ai-web-login'),
                onPressed: web.address == null
                    ? null
                    : () => context.push('/ai-web-login'),
                icon: const Icon(Icons.login_rounded),
                label: Text(l10n.t('aiWebLogin')),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.t('aiWebNote'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
