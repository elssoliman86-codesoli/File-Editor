import 'dart:async';

import 'package:midad/features/ai/ai_client.dart';

/// Tests never wait between the client's automatic retries.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  AiClient.defaultRetryDelays = const [];
  await testMain();
}
