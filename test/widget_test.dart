import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import 'package:midad/app.dart';
import 'package:midad/core/services/blank_pdf.dart';
import 'package:midad/shared/widgets/auto_hide_bar.dart';

void main() {
  testWidgets('shows an honest empty workspace and Arabic navigation', (tester) async {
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

  testWidgets('offers direct creation of Word, PDF and TXT documents', (tester) async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    await tester.pumpWidget(const ProviderScope(child: MidadApp()));
    await tester.pump();
    expect(find.text('مستند Word جديد'), findsOneWidget);
    expect(find.text('مستند PDF جديد'), findsOneWidget);
    expect(find.text('مستند نصي جديد'), findsOneWidget);
  });

  testWidgets('new document sheet lists every creation option', (tester) async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    await tester.pumpWidget(const ProviderScope(child: MidadApp()));
    await tester.pump();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('مستند Word جديد'), findsWidgets);
    expect(find.text('مستند PDF جديد'), findsWidgets);
    expect(find.text('مستند نصي جديد'), findsWidgets);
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
    expect(Uint8List.fromList(bytes).isEmpty, isFalse);
  });

  test('chrome hides after the idle delay and comes back on demand', () async {
    final chrome = ChromeVisibility(idleDelay: const Duration(milliseconds: 40));
    var notifications = 0;
    chrome.addListener(() => notifications++);
    chrome.start();
    expect(chrome.isVisible, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(chrome.isVisible, isFalse);
    expect(notifications, 1);
    chrome.show();
    expect(chrome.isVisible, isTrue);
    chrome.hide();
    expect(chrome.isVisible, isFalse);
    chrome.toggle();
    expect(chrome.isVisible, isTrue);
    chrome.dispose();
  });

  testWidgets('AutoHideBar collapses and expands its child', (tester) async {
    Widget build(bool visible) => MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            AutoHideBar(visible: visible, child: const SizedBox(height: 60, width: double.infinity)),
          ],
        ),
      ),
    );
    await tester.pumpWidget(build(true));
    final expanded = tester.getSize(find.byType(AutoHideBar)).height;
    await tester.pumpWidget(build(false));
    await tester.pumpAndSettle();
    final collapsed = tester.getSize(find.byType(AutoHideBar)).height;
    expect(expanded, greaterThan(collapsed));
    expect(collapsed, lessThan(1));
  });
}
