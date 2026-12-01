import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'pdf_marks.dart';
import 'pdf_marks_layer.dart';

/// Bottom toolbar of the PDF editor: tools, colours and stroke width.
class PdfEditToolbar extends StatelessWidget {
  const PdfEditToolbar({
    required this.settings,
    required this.onSignature,
    super.key,
  });

  final ValueNotifier<PdfEditSettings> settings;
  final VoidCallback onSignature;

  static const _colors = <Color>[
    Color(0xFF111111),
    Color(0xFFE53935),
    Color(0xFF1E6BFF),
    Color(0xFF16A34A),
    Color(0xFFFFD600),
    Color(0xFFFF8F00),
    Color(0xFF8E24AA),
  ];

  static const _widths = <double>[0.003, 0.006, 0.012];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      elevation: 10,
      child: SafeArea(
        top: false,
        child: ValueListenableBuilder<PdfEditSettings>(
          valueListenable: settings,
          builder: (context, value, _) {
            Widget tool(MarkTool tool, IconData icon, String key) {
              final selected = value.tool == tool;
              return IconButton(
                tooltip: l10n.t(key),
                isSelected: selected,
                style: selected
                    ? IconButton.styleFrom(
                        backgroundColor: scheme.primaryContainer,
                        foregroundColor: scheme.onPrimaryContainer,
                      )
                    : null,
                onPressed: () => settings.value = value.copyWith(tool: tool),
                icon: Icon(icon),
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: [
                      tool(
                        MarkTool.hand,
                        Icons.pan_tool_alt_outlined,
                        'toolHand',
                      ),
                      tool(MarkTool.move, Icons.open_with_rounded, 'toolMove'),
                      tool(MarkTool.pen, Icons.edit_rounded, 'toolPen'),
                      tool(
                        MarkTool.highlighter,
                        Icons.highlight_rounded,
                        'toolHighlighter',
                      ),
                      tool(
                        MarkTool.text,
                        Icons.text_fields_rounded,
                        'toolText',
                      ),
                      tool(
                        MarkTool.rectangle,
                        Icons.crop_square_rounded,
                        'toolRectangle',
                      ),
                      tool(
                        MarkTool.ellipse,
                        Icons.circle_outlined,
                        'toolEllipse',
                      ),
                      tool(
                        MarkTool.line,
                        Icons.horizontal_rule_rounded,
                        'toolLine',
                      ),
                      tool(
                        MarkTool.arrow,
                        Icons.arrow_right_alt_rounded,
                        'toolArrow',
                      ),
                      tool(
                        MarkTool.whiteout,
                        Icons.format_color_reset_outlined,
                        'toolWhiteout',
                      ),
                      tool(
                        MarkTool.eraser,
                        Icons.cleaning_services_outlined,
                        'toolEraser',
                      ),
                      IconButton(
                        tooltip: l10n.t('toolSignature'),
                        onPressed: onSignature,
                        icon: const Icon(Icons.draw_outlined),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 46,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final color in _colors)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 9,
                          ),
                          child: InkResponse(
                            onTap: () =>
                                settings.value = value.copyWith(color: color),
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: value.color == color
                                      ? scheme.primary
                                      : scheme.outlineVariant,
                                  width: value.color == color ? 3 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(width: 12),
                      for (final width in _widths)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ChoiceChip(
                            label: Container(
                              width: 22,
                              height: width * 1400,
                              decoration: BoxDecoration(
                                color: scheme.onSurface,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            selected: value.width == width,
                            onSelected: (_) =>
                                settings.value = value.copyWith(width: width),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// What the text dialog returns. [text] is empty when an existing text is to
/// be deleted. [align] is `left`, `center`, `right` or null (natural).
typedef TextMarkInput = ({String text, double pt, String? align, bool bold});

/// Asks for the text of a new (or existing) text mark: the words, the size in
/// points like any word processor, the alignment and the weight. Returns null
/// when cancelled.
Future<TextMarkInput?> showTextMarkDialog(
  BuildContext context, {
  String initialText = '',
  double pt = 16,
  String? align,
  bool bold = false,
  bool editing = false,
}) async {
  final controller = TextEditingController(text: initialText);
  var size = pt.clamp(6.0, 120.0);
  var alignment = align ?? 'auto';
  var weight = bold;
  final result = await showDialog<TextMarkInput>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        final l10n = context.l10n;
        return AlertDialog(
          title: Text(l10n.t('toolText')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 6,
                  decoration: InputDecoration(hintText: l10n.t('textMarkHint')),
                ),
                const SizedBox(height: 14),
                Text('${l10n.t('fontSize')}: ${size.round()}'),
                Row(
                  children: [
                    IconButton(
                      onPressed: size > 6
                          ? () =>
                                setState(() => size = (size - 1).clamp(6, 120))
                          : null,
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                    Expanded(
                      child: Slider(
                        value: size,
                        min: 6,
                        max: 120,
                        onChanged: (value) =>
                            setState(() => size = value.roundToDouble()),
                      ),
                    ),
                    IconButton(
                      onPressed: size < 120
                          ? () =>
                                setState(() => size = (size + 1).clamp(6, 120))
                          : null,
                      icon: const Icon(Icons.add_circle_outline_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: 'auto',
                            icon: Icon(Icons.notes_rounded),
                          ),
                          ButtonSegment(
                            value: 'left',
                            icon: Icon(Icons.format_align_left_rounded),
                          ),
                          ButtonSegment(
                            value: 'center',
                            icon: Icon(Icons.format_align_center_rounded),
                          ),
                          ButtonSegment(
                            value: 'right',
                            icon: Icon(Icons.format_align_right_rounded),
                          ),
                        ],
                        selected: {alignment},
                        onSelectionChanged: (value) =>
                            setState(() => alignment = value.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      isSelected: weight,
                      tooltip: l10n.t('bold'),
                      onPressed: () => setState(() => weight = !weight),
                      icon: const Icon(Icons.format_bold_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            if (editing)
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, (
                  text: '',
                  pt: size,
                  align: null,
                  bold: weight,
                )),
                child: Text(l10n.t('delete')),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                Navigator.pop(
                  dialogContext,
                  text.isEmpty
                      ? null
                      : (
                          text: text,
                          pt: size,
                          align: alignment == 'auto' ? null : alignment,
                          bold: weight,
                        ),
                );
              },
              child: Text(l10n.t('done')),
            ),
          ],
        );
      },
    ),
  );
  controller.dispose();
  return result;
}

/// Lets the user draw a signature. Returns strokes in units of the pad width,
/// or null when cancelled or empty.
Future<List<List<Offset>>?> showSignatureDialog(BuildContext context) {
  return showDialog<List<List<Offset>>>(
    context: context,
    builder: (dialogContext) => const _SignatureDialog(),
  );
}

class _SignatureDialog extends StatefulWidget {
  const _SignatureDialog();

  @override
  State<_SignatureDialog> createState() => _SignatureDialogState();
}

class _SignatureDialogState extends State<_SignatureDialog> {
  static const _padHeight = 170.0;
  final List<List<Offset>> _strokes = [];
  double _width = 300;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.t('toolSignature')),
      content: LayoutBuilder(
        builder: (context, constraints) {
          _width = constraints.maxWidth.isFinite ? constraints.maxWidth : 300;
          return SizedBox(
            width: _width,
            height: _padHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.black26),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: GestureDetector(
                  onPanStart: (details) =>
                      setState(() => _strokes.add([details.localPosition])),
                  onPanUpdate: (details) =>
                      setState(() => _strokes.last.add(details.localPosition)),
                  child: CustomPaint(
                    size: Size(_width, _padHeight),
                    painter: _PadPainter([
                      for (final s in _strokes) List<Offset>.of(s),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: _strokes.isEmpty ? null : () => setState(_strokes.clear),
          child: Text(l10n.t('clear')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: _strokes.isEmpty
              ? null
              : () => Navigator.pop(context, [
                  for (final stroke in _strokes)
                    [for (final point in stroke) point / _width],
                ]),
          child: Text(l10n.t('done')),
        ),
      ],
    );
  }
}

class _PadPainter extends CustomPainter {
  const _PadPainter(this.strokes);

  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF111111)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final stroke in strokes) {
      if (stroke.length == 1) {
        canvas.drawCircle(stroke.first, 1.5, paint);
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (final point in stroke.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_PadPainter oldDelegate) => true;
}
