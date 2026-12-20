import 'dart:io';
import 'dart:ui' as ui;

import 'package:document_core/document_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:midad/data/models/document_record.dart';
import 'package:midad/features/pdf_viewer/pdf_viewer_page.dart';
import 'package:midad/l10n/app_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// Share of near-white pixels: the paper of the page. The viewer background
/// is dark, so an empty screen scores ~0.
Future<double> _paperShare(GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: .25);
  final data = (await image.toByteData())!;
  final px = data.buffer.asUint8List();
  var white = 0;
  for (var i = 0; i + 3 < px.length; i += 4) {
    if (px[i] > 235 && px[i + 1] > 235 && px[i + 2] > 235) white++;
  }
  final share = white / (px.length / 4);
  image.dispose();
  return share;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('double tap hides and shows the bars, the page stays visible', (
    tester,
  ) async {
    await pdfrxFlutterInitialize();
    final source = pw.Document();
    for (var i = 1; i <= 3; i++) {
      source.addPage(
        pw.Page(build: (_) => pw.Center(child: pw.Text('Reading page $i'))),
      );
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/midad-reading-mode.pdf');
    await file.writeAsBytes(await source.save());

    final record = DocumentRecord(
      id: 'reading-mode',
      name: 'reading.pdf',
      kind: DocumentKind.pdf,
      originalPath: file.path,
      payloadPath: file.path,
      lastOpened: 0,
      updatedAt: 0,
      favorite: false,
      dirty: false,
      encoding: 'utf-8',
      eol: '\n',
    );
    final key = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: PdfViewerPage(record: record),
          ),
        ),
      ),
    );

    // Wait until the first page is painted.
    var share = 0.0;
    for (var i = 0; i < 60 && share < .15; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      share = await tester.runAsync(() => _paperShare(key)) ?? 0;
    }
    expect(share, greaterThan(.15), reason: 'the page must show at first');
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);

    final center = tester.getCenter(find.byType(PdfViewer));
    var visible = true;
    for (var round = 1; round <= 10; round++) {
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 1200));
      visible = !visible;
      expect(
        find.byIcon(Icons.chevron_right_rounded),
        visible ? findsOneWidget : findsNothing,
        reason: 'round $round: the bars must be ${visible ? 'back' : 'gone'}',
      );
      final now = await tester.runAsync(() => _paperShare(key)) ?? 0;
      expect(
        now,
        greaterThan(.15),
        reason: 'round $round: the page vanished (paper share $now)',
      );
    }
  });
}
