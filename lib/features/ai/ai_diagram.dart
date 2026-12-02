import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart';

import 'ai_blocks.dart';
import 'ai_theme.dart';

/// Draws a [DiagramBlock] to a PNG with `dart:ui` only (works offline, with any
/// text direction). Five kinds: `flow` (layered boxes), `tree` (centred
/// hierarchy), `cycle` (nodes on a ring), `timeline` and `mind` (a centre with
/// branches). Every picture is drawn at twice the page resolution.
class AiDiagram {
  const AiDiagram._();

  static const kinds = ['flow', 'tree', 'cycle', 'timeline', 'mind'];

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

  static const _family = 'Tajawal';
  static const _scale = 2.0;

  static Future<Uint8List> render(
    DiagramBlock block, {
    required bool rtl,
    String accent = '#1E3A8A',
    String accent2 = '#0EA5E9',
    bool colors = true,
    double width = 1000,
  }) async {
    final palette = _palette(accent, accent2, colors);
    final nodes = block.nodes.take(10).toList();
    final kind = kinds.contains(block.kind) ? block.kind : 'flow';
    final canvasBox = _Canvas(width, rtl, palette);
    switch (kind) {
      case 'tree':
        canvasBox.tree(nodes, block.edges);
      case 'cycle':
        canvasBox.cycle(nodes, block.edges);
      case 'timeline':
        canvasBox.timeline(nodes);
      case 'mind':
        canvasBox.mind(nodes, block.edges);
      default:
        canvasBox.flow(nodes, block.edges);
    }
    return canvasBox.toPng();
  }

  static List<Color> _palette(String accent, String accent2, bool colors) {
    Color c(String hex) => Color(int.parse('FF${hex.substring(1)}', radix: 16));
    if (!colors) {
      return [
        c('#334155'),
        c('#475569'),
        c('#64748B'),
        c('#1F2937'),
        c('#52525B'),
        c('#6B7280'),
      ];
    }
    return [
      c(accent),
      c(accent2),
      c(AiColors.shade(accent2, 0.2)),
      c(AiColors.tint(accent, 0.25)),
      c('#0F766E'),
      c('#B45309'),
    ];
  }
}

class _Box {
  _Box(this.text, this.color);
  final String text;
  final Color color;
  Rect rect = Rect.zero;
  late TextPainter painter;
}

class _Canvas {
  _Canvas(this.width, this.rtl, this.palette);

  final double width;
  final bool rtl;
  final List<Color> palette;
  late double height;
  final List<void Function(Canvas)> _ops = [];

  TextDirection get _dir => rtl ? TextDirection.rtl : TextDirection.ltr;

  Color _color(int i) => palette[i % palette.length];

  TextPainter _text(
    String text, {
    required double maxWidth,
    double size = 23,
    Color color = const Color(0xFF0F172A),
    FontWeight weight = FontWeight.w700,
    int lines = 3,
  }) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: size,
        fontFamily: AiDiagram._family,
        fontWeight: weight,
        height: 1.25,
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: _dir,
    maxLines: lines,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth);

  /// Sizes a node box around its text.
  _Box _box(String text, Color color, double maxWidth, {double size = 23}) {
    final box = _Box(text, color);
    box.painter = _text(text, maxWidth: maxWidth - 36, size: size);
    return box;
  }

  Size _boxSize(_Box b, {double minW = 120, double minH = 62}) => Size(
    math.max(minW, b.painter.width + 36),
    math.max(minH, b.painter.height + 28),
  );

  void _drawBox(Canvas canvas, _Box b, {bool solid = false}) {
    final rrect = RRect.fromRectAndRadius(b.rect, const Radius.circular(16));
    final shadow = RRect.fromRectAndRadius(
      b.rect.shift(const Offset(0, 4)),
      const Radius.circular(16),
    );
    canvas.drawRRect(shadow, Paint()..color = const Color(0x14000000));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = solid
            ? b.color
            : Color.lerp(b.color, const Color(0xFFFFFFFF), 0.88)!,
    );
    if (!solid) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = b.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
    final painter = solid
        ? _text(
            b.text,
            maxWidth: b.rect.width - 24,
            color: const Color(0xFFFFFFFF),
          )
        : b.painter;
    painter.paint(
      canvas,
      Offset(
        b.rect.center.dx - painter.width / 2,
        b.rect.center.dy - painter.height / 2,
      ),
    );
  }

  void _arrowHead(Canvas canvas, Offset tip, double angle, Color color) {
    const size = 15.0;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(
        tip.dx - size * math.cos(angle - 0.42),
        tip.dy - size * math.sin(angle - 0.42),
      )
      ..lineTo(
        tip.dx - size * math.cos(angle + 0.42),
        tip.dy - size * math.sin(angle + 0.42),
      )
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  Paint _line(Color color) => Paint()
    ..color = color
    ..strokeWidth = 3
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  /// A curved connector from [from] to [to] with an arrow head.
  void _curve(
    Canvas canvas,
    Offset from,
    Offset to,
    Color color, {
    bool vertical = true,
    double bow = 0,
  }) {
    final path = Path()..moveTo(from.dx, from.dy);
    if (bow != 0) {
      final mid = Offset.lerp(from, to, 0.5)!;
      final normal = Offset(-(to.dy - from.dy), to.dx - from.dx);
      final length = normal.distance == 0 ? 1.0 : normal.distance;
      final control = mid + normal / length * bow;
      path.quadraticBezierTo(control.dx, control.dy, to.dx, to.dy);
      canvas.drawPath(path, _line(color));
      _arrowHead(
        canvas,
        to,
        math.atan2(to.dy - control.dy, to.dx - control.dx),
        color,
      );
      return;
    }
    if (vertical) {
      final my = (from.dy + to.dy) / 2;
      path.cubicTo(from.dx, my, to.dx, my, to.dx, to.dy);
      canvas.drawPath(path, _line(color));
      _arrowHead(
        canvas,
        to,
        to.dy >= from.dy ? math.pi / 2 : -math.pi / 2,
        color,
      );
    } else {
      final mx = (from.dx + to.dx) / 2;
      path.cubicTo(mx, from.dy, mx, to.dy, to.dx, to.dy);
      canvas.drawPath(path, _line(color));
      _arrowHead(canvas, to, to.dx >= from.dx ? 0 : math.pi, color);
    }
  }

  Map<String, int> _index(List<String> nodes) => {
    for (var i = 0; i < nodes.length; i++) nodes[i]: i,
  };

  // ------------------------------------------------------------- flow ----

  void flow(List<String> nodes, List<(String, String)> edges) {
    final layers = AiDiagram.layout(nodes, edges);
    const pad = 36.0;
    const vGap = 64.0;
    const hGap = 28.0;
    final maxPerRow = layers.fold<int>(1, (m, l) => math.max(m, l.length));
    final boxMax = math.min(
      300.0,
      (width - pad * 2 - hGap * (maxPerRow - 1)) / maxPerRow,
    );
    final boxes = <int, _Box>{
      for (var i = 0; i < nodes.length; i++)
        i: _box(nodes[i], _color(_layerOf(layers, i)), boxMax),
    };
    var y = pad;
    for (final layer in layers) {
      final sizes = [
        for (final n in layer) _boxSize(boxes[n]!, minW: math.min(150, boxMax)),
      ];
      final rowHeight = sizes.fold<double>(0, (m, s) => math.max(m, s.height));
      final total =
          sizes.fold<double>(0, (sum, s) => sum + s.width) +
          hGap * (layer.length - 1);
      var x = (width - total) / 2;
      final order = rtl
          ? [for (var i = layer.length - 1; i >= 0; i--) i]
          : [for (var i = 0; i < layer.length; i++) i];
      for (final k in order) {
        final n = layer[k];
        final size = sizes[k];
        boxes[n]!.rect = Rect.fromLTWH(
          x,
          y + (rowHeight - size.height) / 2,
          size.width,
          size.height,
        );
        x += size.width + hGap;
      }
      y += rowHeight + vGap;
    }
    height = y - vGap + pad;
    final index = _index(nodes);
    _ops.add((canvas) {
      for (final (from, to) in edges) {
        final a = boxes[index[from]];
        final b = boxes[index[to]];
        if (a == null || b == null || a == b) continue;
        final down = b.rect.center.dy > a.rect.center.dy + 1;
        final up = b.rect.center.dy < a.rect.center.dy - 1;
        if (down) {
          _curve(canvas, a.rect.bottomCenter, b.rect.topCenter, a.color);
        } else if (up) {
          _curve(canvas, a.rect.topCenter, b.rect.bottomCenter, a.color);
        } else {
          final right = b.rect.center.dx > a.rect.center.dx;
          _curve(
            canvas,
            right ? a.rect.centerRight : a.rect.centerLeft,
            right ? b.rect.centerLeft : b.rect.centerRight,
            a.color,
            vertical: false,
          );
        }
      }
      for (var i = 0; i < nodes.length; i++) {
        _drawBox(canvas, boxes[i]!, solid: _layerOf(layers, i) == 0);
      }
    });
  }

  int _layerOf(List<List<int>> layers, int node) {
    for (var l = 0; l < layers.length; l++) {
      if (layers[l].contains(node)) return l;
    }
    return 0;
  }

  // ------------------------------------------------------------- tree ----

  void tree(List<String> nodes, List<(String, String)> edges) {
    final index = _index(nodes);
    final children = List.generate(nodes.length, (_) => <int>[]);
    final hasParent = List<bool>.filled(nodes.length, false);
    for (final (from, to) in edges) {
      final a = index[from];
      final b = index[to];
      if (a == null || b == null || a == b || hasParent[b]) continue;
      children[a].add(b);
      hasParent[b] = true;
    }
    final roots = [
      for (var i = 0; i < nodes.length; i++)
        if (!hasParent[i]) i,
    ];
    if (roots.isEmpty) roots.add(0);
    // Slot per leaf, parents centred over their children.
    final depth = List<int>.filled(nodes.length, 0);
    final slot = List<double>.filled(nodes.length, 0);
    var nextSlot = 0.0;
    final seen = <int>{};
    void place(int n, int d) {
      if (!seen.add(n)) return;
      depth[n] = d;
      final kids = children[n].where((c) => !seen.contains(c)).toList();
      if (kids.isEmpty) {
        slot[n] = nextSlot++;
        return;
      }
      for (final k in kids) {
        place(k, d + 1);
      }
      final placed = kids.where(seen.contains).toList();
      slot[n] =
          placed.map((k) => slot[k]).reduce((a, b) => a + b) / placed.length;
    }

    for (final r in roots) {
      place(r, 0);
    }
    for (var i = 0; i < nodes.length; i++) {
      if (!seen.contains(i)) place(i, 0);
    }
    final levels = depth.fold<int>(0, math.max) + 1;
    final slots = math.max(1.0, nextSlot);
    const pad = 36.0;
    const vGap = 70.0;
    final cell = (width - pad * 2) / slots;
    final boxMax = math.min(280.0, math.max(110.0, cell - 16));
    final boxes = <int, _Box>{
      for (var i = 0; i < nodes.length; i++)
        i: _box(nodes[i], _color(depth[i]), boxMax, size: slots > 4 ? 20 : 23),
    };
    final rowHeights = List<double>.filled(levels, 0);
    for (var i = 0; i < nodes.length; i++) {
      final s = _boxSize(boxes[i]!, minW: 100);
      rowHeights[depth[i]] = math.max(rowHeights[depth[i]], s.height);
    }
    final rowY = <double>[];
    var y = pad;
    for (var l = 0; l < levels; l++) {
      rowY.add(y);
      y += rowHeights[l] + vGap;
    }
    height = y - vGap + pad;
    for (var i = 0; i < nodes.length; i++) {
      final s = _boxSize(boxes[i]!, minW: 100);
      final cx = pad + (slot[i] + 0.5) * cell;
      final x = rtl ? width - cx : cx;
      boxes[i]!.rect = Rect.fromCenter(
        center: Offset(x, rowY[depth[i]] + rowHeights[depth[i]] / 2),
        width: math.min(s.width, cell - 8 < 100 ? 100 : cell - 8),
        height: s.height,
      );
    }
    _ops.add((canvas) {
      for (var p = 0; p < nodes.length; p++) {
        for (final c in children[p]) {
          final a = boxes[p]!;
          final b = boxes[c]!;
          final midY = (a.rect.bottom + b.rect.top) / 2;
          final path = Path()
            ..moveTo(a.rect.bottomCenter.dx, a.rect.bottom)
            ..lineTo(a.rect.bottomCenter.dx, midY)
            ..lineTo(b.rect.topCenter.dx, midY)
            ..lineTo(b.rect.topCenter.dx, b.rect.top - 2);
          canvas.drawPath(path, _line(a.color));
          _arrowHead(
            canvas,
            Offset(b.rect.topCenter.dx, b.rect.top),
            math.pi / 2,
            a.color,
          );
        }
      }
      for (var i = 0; i < nodes.length; i++) {
        _drawBox(canvas, boxes[i]!, solid: depth[i] == 0);
      }
    });
  }

  // ------------------------------------------------------------ cycle ----

  void cycle(List<String> nodes, List<(String, String)> edges) {
    final n = nodes.length;
    height = width * 0.92;
    final center = Offset(width / 2, height / 2);
    final rx = width * 0.34;
    final ry = height * 0.34;
    final boxMax = math.min(260.0, width * 0.26);
    final boxes = <int, _Box>{
      for (var i = 0; i < n; i++) i: _box(nodes[i], _color(i), boxMax),
    };
    for (var i = 0; i < n; i++) {
      final turn = (rtl ? -1 : 1) * 2 * math.pi * i / n - math.pi / 2;
      final s = _boxSize(boxes[i]!, minW: 120);
      boxes[i]!.rect = Rect.fromCenter(
        center: center + Offset(rx * math.cos(turn), ry * math.sin(turn)),
        width: s.width,
        height: s.height,
      );
    }
    final index = _index(nodes);
    final links = edges.isEmpty
        ? [for (var i = 0; i < n; i++) (nodes[i], nodes[(i + 1) % n])]
        : edges;
    _ops.add((canvas) {
      for (final (from, to) in links) {
        final a = boxes[index[from]];
        final b = boxes[index[to]];
        if (a == null || b == null || a == b) continue;
        final start = _edgePoint(a.rect, b.rect.center);
        final end = _edgePoint(b.rect, a.rect.center);
        final bow = (rtl ? -1 : 1) * 46.0;
        _curve(canvas, start, end, a.color, bow: bow);
      }
      for (var i = 0; i < n; i++) {
        _drawBox(canvas, boxes[i]!);
      }
    });
  }

  /// Where the line from the middle of [rect] towards [target] leaves it.
  Offset _edgePoint(Rect rect, Offset target) {
    final d = target - rect.center;
    if (d == Offset.zero) return rect.center;
    final sx = d.dx == 0 ? double.infinity : (rect.width / 2) / d.dx.abs();
    final sy = d.dy == 0 ? double.infinity : (rect.height / 2) / d.dy.abs();
    final scale = math.min(sx, sy);
    return rect.center + d * (scale + 0.0);
  }

  // --------------------------------------------------------- timeline ----

  void timeline(List<String> nodes) {
    final n = nodes.length;
    const pad = 40.0;
    final step = (width - pad * 2) / n;
    final cardW = math.min(300.0, step * 1.7);
    final cards = <_Box>[
      for (var i = 0; i < n; i++) _box(nodes[i], _color(i), cardW, size: 21),
    ];
    var topMax = 0.0;
    var bottomMax = 0.0;
    for (var i = 0; i < n; i++) {
      final h = _boxSize(cards[i], minW: 110, minH: 56).height;
      if (i.isEven) {
        topMax = math.max(topMax, h);
      } else {
        bottomMax = math.max(bottomMax, h);
      }
    }
    const gap = 46.0;
    final lineY = pad + topMax + gap;
    height = lineY + bottomMax + gap + pad;
    for (var i = 0; i < n; i++) {
      final s = _boxSize(cards[i], minW: 110, minH: 56);
      final cx = pad + step * (i + 0.5);
      final x = rtl ? width - cx : cx;
      final up = i.isEven;
      cards[i].rect = Rect.fromCenter(
        center: Offset(
          x.clamp(s.width / 2 + 8, width - s.width / 2 - 8),
          up ? lineY - gap - s.height / 2 : lineY + gap + s.height / 2,
        ),
        width: s.width,
        height: s.height,
      );
    }
    _ops.add((canvas) {
      final axis = Paint()
        ..color = const Color(0xFFCBD5E1)
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(pad / 2, lineY),
        Offset(width - pad / 2, lineY),
        axis,
      );
      for (var i = 0; i < n; i++) {
        final cx = pad + step * (i + 0.5);
        final x = rtl ? width - cx : cx;
        final up = i.isEven;
        final card = cards[i];
        canvas.drawLine(
          Offset(x, lineY),
          Offset(x, up ? card.rect.bottom : card.rect.top),
          Paint()
            ..color = card.color
            ..strokeWidth = 3,
        );
        canvas.drawCircle(Offset(x, lineY), 15, Paint()..color = card.color);
        canvas.drawCircle(
          Offset(x, lineY),
          15,
          Paint()
            ..color = const Color(0xFFFFFFFF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4,
        );
        final number = _text(
          '${i + 1}',
          maxWidth: 40,
          size: 17,
          color: const Color(0xFFFFFFFF),
          lines: 1,
        );
        number.paint(
          canvas,
          Offset(x - number.width / 2, lineY - number.height / 2),
        );
        _drawBox(canvas, card);
      }
    });
  }

  // ------------------------------------------------------------- mind ----

  void mind(List<String> nodes, List<(String, String)> edges) {
    final n = nodes.length;
    height = width * 0.9;
    final center = Offset(width / 2, height / 2);
    final boxMax = math.min(250.0, width * 0.25);
    final hub = _box(nodes.first, _color(0), 260, size: 27);
    final hubSize = _boxSize(hub, minW: 190, minH: 90);
    hub.rect = Rect.fromCenter(
      center: center,
      width: hubSize.width,
      height: hubSize.height,
    );
    final rest = <_Box>[];
    final others = n - 1;
    final rx = width * 0.36;
    final ry = height * 0.37;
    for (var i = 0; i < others; i++) {
      final box = _box(nodes[i + 1], _color(i + 1), boxMax, size: 21);
      final turn =
          (rtl ? -1 : 1) * 2 * math.pi * i / math.max(1, others) - math.pi / 2;
      final s = _boxSize(box, minW: 120, minH: 56);
      box.rect = Rect.fromCenter(
        center: center + Offset(rx * math.cos(turn), ry * math.sin(turn)),
        width: s.width,
        height: s.height,
      );
      rest.add(box);
    }
    final index = _index(nodes);
    final extra = [
      for (final (a, b) in edges)
        if (index[a] != null &&
            index[b] != null &&
            index[a] != 0 &&
            index[b] != 0 &&
            a != b)
          (index[a]!, index[b]!),
    ];
    _ops.add((canvas) {
      for (final box in rest) {
        final a = _edgePoint(hub.rect, box.rect.center);
        final b = _edgePoint(box.rect, hub.rect.center);
        final path = Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(
            (a.dx + b.dx) / 2 + (b.dy - a.dy) * 0.12,
            (a.dy + b.dy) / 2 - (b.dx - a.dx) * 0.12,
            b.dx,
            b.dy,
          );
        canvas.drawPath(path, _line(box.color)..strokeWidth = 5);
      }
      for (final (a, b) in extra) {
        final from = rest[a - 1];
        final to = rest[b - 1];
        _curve(
          canvas,
          _edgePoint(from.rect, to.rect.center),
          _edgePoint(to.rect, from.rect.center),
          from.color,
          bow: 36,
        );
      }
      _drawBox(canvas, hub, solid: true);
      for (final box in rest) {
        _drawBox(canvas, box);
      }
    });
  }

  // -------------------------------------------------------------- png ----

  Future<Uint8List> toPng() async {
    final w = width.round();
    final h = height.round();
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..scale(AiDiagram._scale);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width, height),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    for (final op in _ops) {
      op(canvas);
    }
    final image = await recorder.endRecording().toImage(
      (w * AiDiagram._scale).round(),
      (h * AiDiagram._scale).round(),
    );
    final data = await image.toByteData(format: ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }
}
