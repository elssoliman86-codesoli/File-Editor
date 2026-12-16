import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:midad/core/router/app_router.dart';

void main() {
  test('file links from other apps are not routes', () {
    expect(
      externalLocationRedirect(
        Uri.parse(
          'content://0@com.whatsapp.provider.media/item/35431fd2-d78c-4d9a',
        ),
      ),
      '/home',
    );
    expect(externalLocationRedirect(Uri.parse('file:///sdcard/a.pdf')), '/home');
    expect(externalLocationRedirect(Uri.parse('/document/abc?edit=1')), isNull);
    expect(externalLocationRedirect(Uri.parse('/home')), isNull);
  });

  testWidgets('a content:// location lands on the home page, not an error', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: 'content://0@com.whatsapp.provider.media/item/1',
      redirect: (context, state) => externalLocationRedirect(state.uri),
      routes: [
        GoRoute(path: '/home', builder: (context, state) => const Text('home-page')),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('home-page'), findsOneWidget);
  });
}
