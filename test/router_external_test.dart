import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:midad/core/router/app_router.dart';

const _whatsapp = 'content://0@com.whatsapp.provider.media/item/35431fd2';

void main() {
  test('file links from other apps are not routes', () {
    expect(externalLocationRedirect(Uri.parse(_whatsapp)), '/home');
    expect(externalLocationRedirect(Uri.parse('file:///a/b.pdf')), '/home');
    expect(externalLocationRedirect(Uri.parse('/document/abc?edit=1')), isNull);
    expect(externalLocationRedirect(Uri.parse('/home')), isNull);
  });

  testWidgets('content location lands on home', (tester) async {
    final router = GoRouter(
      initialLocation: _whatsapp,
      redirect: (context, state) => externalLocationRedirect(state.uri),
      routes: [
        GoRoute(
          path: '/home',
          builder: (context, state) => const Text('home-page'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('home-page'), findsOneWidget);
  });
}
