import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart';

import 'ai_blocks.dart';

/// Draws a [DiagramBlock] (boxes and arrows, top to bottom) to a PNG. It uses
/// only `dart:ui`, so it works offline and with any text direction.
class AiDiagram {
  const AiDiagram._();

  /// Layers: a node sits one level below its deepest parent. Edges that would
  /// close a cycle are ignored for layout (but still drawn).
  static List<List<int>> layout(
    List<String> nodes,
    List<(String, String)> edges,
  ) {
    final index = {for (var i = 0; i < nodes.length; i++) nodes[i]: i};
    final parents = List.generate(nodes.length, (_) => <int>{});
    for (final (from, to) in edges) {
      final a = index[from];
      final b = index[to];
      if (a != null && b != null && a != b) parents[b].add(a);
    }
    final level = List<int>.filled(nodes.length, 0);
    // Longest-path layering with a bounded number of relaxations: cycles stop
    // growing once the bound is reached.
    for (var pass = 0; pass < nodes.length; pass++) {
      var changed = false;
      for (var n = 0; n < nodes.length; n++) {
        for (final p in parents[n]) {
          if (level[p] + 1 > level[n] && level[p] + 1 < nodes.length) {
            level[n] = level[p] + 1;
            changed = true;
          }
        }
      }
      if (!changed) break;
    }
    final layers = <List<int>>[];
    for (var n = 0; n < nodes.length; n++) {
      while (layers.length <= level[n]) {
        layers.add([]);
      }
      layers[level[n]].add(n);
    }
    return [
      for (final layer in layers)
        if (layer.isNotEmpty) layer,
    ];
  }

  static Future<Uint8List> render(
    DiagramBlock block, {
    required bool rtl,
    String accent = '#1E3A8A',
    double width = 900,
  }) async {
    final color = Color(int.parse('FF${accent.substring(1)}', radix: 16));
    final nodes = block.nodes.take(10).toList();
    final layers = layout(nodes, block.edges);
    const boxHeight = 64.0;
    const vGap = 54.0;
    const pad = 28.0;
    final maxPerRow = layers.fold<int>(1, (m, l) => math.max(m, l.length));
    final boxWidth = math.min(
      240.0,
      (width - pad * 2 - 20.0 * (maxPerRow - 1)) / maxPerRow,
    );
    final height =
        pad * 2 + layers.length * boxHeight + (layers.length - 1) * vGap;

    final rects = <int, Rect>{};
    for (var l = 0; l < layers.length; l++) {
      final row = layers[l];
      final total = row.length * boxWidth + (row.length - 1) * 20.0;
      var x = (width - total) / 2;
      final y = pad + l * (boxHeight + vGap);
      for (final n in rtl ? row.reversed : row) {
        rects[n] = Rect.fromLTWH(x, y, boxWidth, boxHeight);
        x += boxWidth + 20;
      }
    }

    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width, height),
      Paint()..color = const Color(0xFFFFFFFF),
    );

    final line = Paint()
      ..color = const Color(0xFF64748B)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final index = {for (var i = 0; i < nodes.length; i++) nodes[i]: i};
    for (final (from, to) in block.edges) {
      final a = rects[index[from]];
      final b = rects[index[to]];
      if (a == null || b == null) continue;
      _arrow(canvas, a, b, line);
    }
    for (var i = 0; i < nodes.length; i++) {
      final rect = rects[i];
      if (rect == null) continue;
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(12));
      canvas.drawRRect(rrect, Paint()..color = color.withAlpha(0x14));
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final painter = TextPainter(
        text: TextSpan(
          text: nodes[i],
          style: const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 20,
            fontFamily: 'NotoNaskhArabic',
            fontWeight: FontWeight.w600,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: rect.width - 16);
      painter.paint(
        canvas,
        Offset(
          rect.center.dx - painter.width / 2,
          rect.center.dy - painter.height / 2,
        ),
      );
    }

    final image = await recorder.endRecording().toImage(
      width.round(),
      height.round(),
    );
    final data = await image.toByteData(format: ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  static void _arrow(Canvas canvas, Rect a, Rect b, Paint paint) {
    final down = b.center.dy > a.center.dy + 1;
    final up = b.center.dy < a.center.dy - 1;
    Offset from;
    Offset to;
    if (down) {
      from = Offset(a.center.dx, a.bottom);
      to = Offset(b.center.dx, b.top);
    } else if (up) {
      from = Offset(a.center.dx, a.top);
      to = Offset(b.center.dx, b.bottom);
    } else {
      final right = b.center.dx > a.center.dx;
      from = Offset(right ? a.right : a.left, a.center.dy);
      to = Offset(right ? b.left : b.right, b.center.dy);
    }
    canvas.drawLine(from, to, paint);
    final angle = math.atan2(to.dy - from.dy, to.dx - from.dx);
    const size = 11.0;
    final path = Path()
      ..moveTo(to.dx, to.dy)
      ..lineTo(
        to.dx - size * math.cos(angle - 0.45),
        to.dy - size * math.sin(angle - 0.45),
      )
      ..lineTo(
        to.dx - size * math.cos(angle + 0.45),
        to.dy - size * math.sin(angle + 0.45),
      )
      ..close();
    canvas.drawPath(path, Paint()..color = paint.color);
  }
}
