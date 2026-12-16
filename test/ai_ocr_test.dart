import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:midad/features/ai/ai_client.dart';
import 'package:midad/features/ai/ai_config.dart';
import 'package:midad/features/ai/ai_ocr.dart';

class _Vision extends AiClient {
  _Vision({this.failWith}) : super(const AiConfig());
  final Object? failWith;
  final List<List<AiMessage>> calls = [];

  @override
  Future<String> chat(
    List<AiMessage> messages, {
    double? temperature = 0.2,
    int? maxTokens,
  }) async {
    calls.add(messages);
    if (failWith != null) throw failWith!;
    final n = messages.last.images.length;
    return [for (var i = 0; i < n; i++) 'نص الصفحة'].join('\n');
  }
}

List<Uint8List> pages(int n) => [for (var i = 0; i < n; i++) Uint8List(3)];

void main() {
  test('pages go in groups of three, in order, with progress', () async {
    final model = _Vision();
    final progress = <(int, int)>[];
    final text = await AiOcr(model)
        .read(pages(7), onProgress: (d, t) => progress.add((d, t)));
    expect(model.calls.map((c) => c.last.images.length), [3, 3, 1]);
    expect(model.calls[1].last.content, contains('page 4'));
    expect(progress, [(3, 7), (6, 7), (7, 7)]);
    expect('نص الصفحة'.allMatches(text).length, 7);
    // The instructions ask for Arabic and English, exactly as written.
    expect(model.calls.first.first.content, contains('Arabic'));
    expect(model.calls.first.first.content, contains('never translate'));
  });

  test('cancelling stops before the next group', () async {
    final model = _Vision();
    var cancel = false;
    await AiOcr(model).read(
      pages(9),
      onProgress: (_, _) => cancel = true,
      cancelled: () => cancel,
    );
    expect(model.calls.length, 1);
  });

  test('a model that cannot see pictures gets a readable error', () async {
    final model = _Vision(
      failWith: const AiException('bad request', status: 400),
    );
    expect(
      AiOcr(model).read(pages(1)),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          contains('vision'),
        ),
      ),
    );
  });
}
