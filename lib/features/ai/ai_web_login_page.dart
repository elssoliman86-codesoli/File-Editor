import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/app_localizations.dart';
import 'ai_client.dart';
import 'ai_web_chat.dart';

/// Shows the user's chat site so they can sign in once (the session is kept by
/// the WebView), and lets them test that the helper can talk to it.
class AiWebLoginPage extends ConsumerStatefulWidget {
  const AiWebLoginPage({super.key});

  @override
  ConsumerState<AiWebLoginPage> createState() => _AiWebLoginPageState();
}

class _AiWebLoginPageState extends ConsumerState<AiWebLoginPage> {
  AiWebChatBridge? _bridge;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    final address = ref.read(aiWebChatProvider).address;
    if (address != null) {
      _bridge = AiWebChatBridge(address);
      _bridge!.driver.load(address).catchError((Object _) {});
    }
  }

  Future<void> _test() async {
    final bridge = _bridge;
    if (bridge == null) return;
    setState(() => _testing = true);
    final l10n = context.l10n;
    String message;
    try {
      final reply = await bridge.ask('Reply with exactly one word: OK');
      message =
          '${l10n.t('aiWebTestOk')}: ${reply.length > 80 ? reply.substring(0, 80) : reply}';
    } on AiException catch (e) {
      message = '${l10n.t('aiWebTestFail')}: ${e.message}';
    } on Object catch (e) {
      message = '${l10n.t('aiWebTestFail')}: $e';
    }
    if (!mounted) return;
    setState(() => _testing = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final controller = _bridge?.webController;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('aiWebLogin')),
        actions: [
          IconButton(
            key: const ValueKey('ai-web-test'),
            tooltip: l10n.t('aiWebTest'),
            onPressed: _testing || controller == null ? null : _test,
            icon: _testing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.science_outlined),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.t('aiWebDone')),
          ),
        ],
      ),
      body: controller == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.t('aiWebNoAddress'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    l10n.t('aiWebLoginHint'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                Expanded(child: WebViewWidget(controller: controller)),
              ],
            ),
    );
  }
}
