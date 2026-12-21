import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/shared/widgets/auto_hide_chrome.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('hiding the bars leaves the Android system bars alone', () {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call.method);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final chrome = ChromeController();
    chrome.toggle();
    expect(chrome.visible, isFalse);
    chrome.toggle();
    expect(chrome.visible, isTrue);
    expect(calls.where((c) => c.startsWith('SystemChrome')), isEmpty);
    chrome.dispose();
  });
}
