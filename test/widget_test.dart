import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import 'package:midad/app.dart';
import 'package:midad/core/services/blank_pdf.dart';
import 'package:midad/shared/widgets/auto_hide_bar.dart';

void main() {
  testWidgets('shows an honest empty workspace and Arabic navigation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    await tester.pumpWidget(const ProviderScope(child: MidadApp()));
    await tester.pump();
    expect(find.text('مِداد'), findsWidgets);
    expect(find.text('لا توجد مستندات بعد'), findsOneWidget);
    expect(find.text('المستندات'), findsOneWidget);
    expect(find.text('أدوات PDF'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('الإعدادات').last);
    await tester.pumpAndSettle();
    expect(find.text('المظهر'), findsWidgets);
  });

  testWidgets('new document sheet offers Word, PDF, TXT and templates', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    await tester.pumpWidget(const ProviderScope(child: MidadApp()));
    await tester.pump();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('مستند Word'), findsWidgets);
    expect(find.text('مستند PDF جديد'), findsWidgets);
    expect(find.text('مستند نصي'), findsWidgets);
    expect(find.text('.pdf'), findsWidgets);
    expect(find.text('قالب'), findsWidgets);
  });

  test('blank PDF is a real, non-empty PDF document', () {
    final bytes = blankPdfBytes();
    expect(bytes.length, greaterThan(200));
    final header = latin1.decode(bytes.sublist(0, 8));
    expect(header.startsWith('%PDF-1.'), isTrue);
    final body = latin1.decode(bytes);
    expect(body.contains('/Type /Catalog'), isTrue);
    expect(body.contains('/Type /Page'), isTrue);
    expect(body.contains('%EOF'), isTrue);
    expect(body.contains('/MediaBox [0 0 595.28 841.89]'), isTrue);
  });

  test('chrome hides after the idle delay and comes back on demand', () async {
    final chrome = ChromeVisibility(
      idleDelay: const Duration(milliseconds: 40),
    );
    var notifications = 0;
    chrome.addListener(() => notifications++);
    chrome.start();
    expect(chrome.isVisible, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(chrome.isVisible, isFalse);
    expect(notifications, 1);
    chrome.show();
    expect(chrome.isVisible, isTrue);
    chrome.hide();
    expect(chrome.isVisible, isFalse);
    chrome.toggle();
    expect(chrome.isVisible, isTrue);
    chrome.showPersistent();
    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(chrome.isVisible, isTrue);
    chrome.dispose();
  });

  testWidgets('a hidden chrome keeps the content mounted', (tester) async {
    final chrome = ChromeVisibility();
    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: chrome,
          builder: (context, _) => Scaffold(
            appBar: chrome.isVisible ? AppBar(title: const Text('bar')) : null,
            body: Stack(
              children: [
                const Center(child: Text('document')),
                if (!chrome.isVisible) ToolbarRevealStrip(onTap: chrome.show),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('bar'), findsOneWidget);
    chrome.hide();
    await tester.pumpAndSettle();
    expect(find.text('bar'), findsNothing);
    expect(find.text('document'), findsOneWidget);
    chrome.show();
    await tester.pumpAndSettle();
    expect(find.text('bar'), findsOneWidget);
    chrome.dispose();
  });
}
