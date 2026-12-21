import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/core/settings/settings_controller.dart';
import 'package:midad/features/document_editor/word_ribbon.dart';
import 'package:midad/l10n/app_localizations.dart';
import 'package:midad/shared/widgets/text_size_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child) => ProviderScope(
  child: MaterialApp(
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    home: Scaffold(body: child),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('ribbon: the size control is visible and changes the selection', (
    tester,
  ) async {
    final controller = QuillController.basic();
    controller.document.insert(0, 'hello world');
    controller.updateSelection(
      const TextSelection(baseOffset: 0, extentOffset: 5),
      ChangeSource.local,
    );
    await tester.pumpWidget(
      _app(
        WordRibbon(controller: controller, rtl: false, onInsertImage: () {}),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('size-up')), findsOneWidget);
    expect(find.byKey(const ValueKey('size-down')), findsOneWidget);
    expect(find.text('18'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('size-up')));
    await tester.pump();
    var style = controller.getSelectionStyle().attributes;
    expect(style['size']?.value, '20');

    await tester.tap(find.byKey(const ValueKey('size-down')));
    await tester.tap(find.byKey(const ValueKey('size-down')));
    await tester.pump();
    style = controller.getSelectionStyle().attributes;
    expect(style['size']?.value, '16');
  });

  testWidgets('ribbon: picking a size for the whole document', (tester) async {
    final controller = QuillController.basic();
    controller.document.insert(0, 'one\ntwo');
    await tester.pumpWidget(
      _app(
        WordRibbon(controller: controller, rtl: false, onInsertImage: () {}),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('size-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('size-whole')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('size-28')));
    await tester.pumpAndSettle();
    final ops = controller.document.toDelta().toJson();
    final sizes = [
      for (final op in ops)
        if (op['attributes'] != null) (op['attributes'] as Map)['size'],
    ];
    expect(sizes, isNotEmpty);
    expect(sizes.every((s) => s == '28'), isTrue);
  });

  testWidgets('text editors: the size panel changes and keeps the size', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        Consumer(
          builder: (context, ref, _) => Column(
            children: [
              const TextSizeButton(),
              Text(
                'size=${ref.watch(settingsProvider).editorFontSize.round()}',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('size=18'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('text-size-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-size-up')));
    await tester.tap(find.byKey(const ValueKey('text-size-up')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('text-size-value')), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('size=20'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('fontSize'), 20);
  });
}
