import 'dart:math' as math;

/// How a level-1 heading is drawn.
enum AiHeadingLook { underline, bar, band, centered, badge, banner }

/// How the cover page is composed.
enum AiCoverLook { centered, band, side, framed, split }

/// How callout boxes are drawn.
enum AiBoxLook { bar, card, outline, tab }

/// A document design: its layout choices and its default palette. Every
/// generated document picks one, so two files rarely look the same.
class AiTheme {
  const AiTheme({
    required this.id,
    required this.title,
    required this.accent,
    required this.accent2,
    required this.heading,
    required this.cover,
    required this.box,
    required this.header,
    required this.gridTable,
    this.sheet = false,
  });

  final String id;

  /// One-line description shown to the model so it can choose.
  final String title;
  final String accent;
  final String accent2;
  final AiHeadingLook heading;
  final AiCoverLook cover;
  final AiBoxLook box;

  /// A running header with the document title on every page.
  final bool header;

  /// Tables with full grid lines (otherwise only horizontal rules).
  final bool gridTable;

  /// A decorated study sheet: tinted page with a striped frame, banner
  /// headings, coloured key terms, a page-number badge. Only drawn when the
  /// document is in colour; in black and white every theme is plain.
  final bool sheet;

  static const classic = AiTheme(
    id: 'classic',
    title: 'formal navy, underlined headings, centred cover (assignments, official papers)',
    accent: '#1E3A8A',
    accent2: '#0EA5E9',
    heading: AiHeadingLook.underline,
    cover: AiCoverLook.centered,
    box: AiBoxLook.bar,
    header: false,
    gridTable: true,
  );

  static const modern = AiTheme(
    id: 'modern',
    title: 'teal and amber, side-bar headings, colour band cover (reports, business)',
    accent: '#0F766E',
    accent2: '#F59E0B',
    heading: AiHeadingLook.bar,
    cover: AiCoverLook.band,
    box: AiBoxLook.card,
    header: true,
    gridTable: false,
  );

  static const academic = AiTheme(
    id: 'academic',
    title: 'maroon, centred headings, framed cover (research papers, theses)',
    accent: '#7F1D1D',
    accent2: '#B45309',
    heading: AiHeadingLook.centered,
    cover: AiCoverLook.framed,
    box: AiBoxLook.outline,
    header: true,
    gridTable: true,
  );

  static const bold = AiTheme(
    id: 'bold',
    title: 'charcoal and orange, filled heading bands, split cover (marketing, projects)',
    accent: '#1F2937',
    accent2: '#F97316',
    heading: AiHeadingLook.band,
    cover: AiCoverLook.split,
    box: AiBoxLook.tab,
    header: false,
    gridTable: false,
  );

  static const soft = AiTheme(
    id: 'soft',
    title:
        'violet and pink, numbered badges, rounded cards (education, creative)',
    accent: '#6D28D9',
    accent2: '#EC4899',
    heading: AiHeadingLook.badge,
    cover: AiCoverLook.centered,
    box: AiBoxLook.card,
    header: false,
    gridTable: false,
  );

  static const ocean = AiTheme(
    id: 'ocean',
    title: 'sea blue and aqua, underlined headings, band cover (science, tech, health)',
    accent: '#0369A1',
    accent2: '#14B8A6',
    heading: AiHeadingLook.underline,
    cover: AiCoverLook.band,
    box: AiBoxLook.card,
    header: true,
    gridTable: false,
  );

  static const forest = AiTheme(
    id: 'forest',
    title: 'green and gold, side-bar headings, ribbon cover (environment, agriculture, economy)',
    accent: '#166534',
    accent2: '#CA8A04',
    heading: AiHeadingLook.bar,
    cover: AiCoverLook.side,
    box: AiBoxLook.bar,
    header: false,
    gridTable: true,
  );

  static const sunset = AiTheme(
    id: 'sunset',
    title: 'rust and purple, numbered badges, split cover (history, culture, media)',
    accent: '#C2410C',
    accent2: '#7C3AED',
    heading: AiHeadingLook.badge,
    cover: AiCoverLook.split,
    box: AiBoxLook.outline,
    header: true,
    gridTable: false,
  );

  static const study = AiTheme(
    id: 'study',
    title:
        'study sheet: tinted page with striped red/blue frame, dark banner headings with yellow text, '
        'red-outlined chapter boxes, diamond bullets, multi-coloured key terms, blue-bordered tables '
        '(summaries, lecture notes, revision sheets, school and university study material)',
    accent: '#B91C1C',
    accent2: '#1D4ED8',
    heading: AiHeadingLook.banner,
    cover: AiCoverLook.framed,
    box: AiBoxLook.outline,
    header: false,
    gridTable: true,
    sheet: true,
  );

  static const presets = [
    classic,
    modern,
    academic,
    bold,
    soft,
    ocean,
    forest,
    sunset,
    study,
  ];

  /// Themes chosen by chance when the model names none ([study] only when it
  /// is asked for).
  static final _auto = [
    for (final t in presets)
      if (t.id != 'study') t,
  ];

  /// The theme with [id], or [classic].
  static AiTheme byId(String? id) {
    for (final t in presets) {
      if (t.id == id) return t;
    }
    return classic;
  }

  /// [id] when it names a preset; otherwise one chosen from [seed] so that
  /// different documents get different looks.
  static AiTheme resolve(String? id, String seed) {
    for (final t in presets) {
      if (t.id == id) return t;
    }
    var hash = 7;
    for (final unit in seed.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return _auto[hash % _auto.length];
  }

  /// "id: description" lines for the writing prompt.
  static String get catalogue =>
      presets.map((t) => '${t.id} = ${t.title}').join('\n');
}

/// Colours of one callout kind.
class AiTone {
  const AiTone(this.main, this.soft);
  final String main;
  final String soft;
}

/// Colour helpers on `#RRGGBB` strings.
abstract final class AiColors {
  static const greyMain = '#475569';
  static const greySoft = '#F1F5F9';

  static (int, int, int) _rgb(String hex) {
    final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0x334155;
    return ((v >> 16) & 255, (v >> 8) & 255, v & 255);
  }

  static String _hex(int r, int g, int b) =>
      '#${r.toRadixString(16).padLeft(2, '0')}'
              '${g.toRadixString(16).padLeft(2, '0')}'
              '${b.toRadixString(16).padLeft(2, '0')}'
          .toUpperCase();

  /// [hex] mixed with white: 0 = [hex], 1 = white.
  static String tint(String hex, double amount) {
    final (r, g, b) = _rgb(hex);
    int mix(int c) => (c + (255 - c) * amount).round().clamp(0, 255);
    return _hex(mix(r), mix(g), mix(b));
  }

  /// [hex] mixed with black: 0 = [hex], 1 = black.
  static String shade(String hex, double amount) {
    final (r, g, b) = _rgb(hex);
    int mix(int c) => (c * (1 - amount)).round().clamp(0, 255);
    return _hex(mix(r), mix(g), mix(b));
  }

  /// Black or white, whichever reads better on [hex].
  static String onColor(String hex) {
    final (r, g, b) = _rgb(hex);
    final luminance = 0.299 * r + 0.587 * g + 0.114 * b;
    return luminance > 160 ? '#111827' : '#FFFFFF';
  }

  /// Distance between two colours (0..441), to avoid two near-equal accents.
  static double distance(String a, String b) {
    final (r1, g1, b1) = _rgb(a);
    final (r2, g2, b2) = _rgb(b);
    return math.sqrt(
      math.pow(r1 - r2, 2) + math.pow(g1 - g2, 2) + math.pow(b1 - b2, 2),
    );
  }

  /// The colours of a callout [kind] (`info`, `tip`, `warn`, `success`,
  /// `danger`, `quote`, `definition`, `example`). Without colours every kind is
  /// the same quiet grey.
  static AiTone tone(
    String kind, {
    required bool colors,
    required String accent,
    required String accent2,
    String? custom,
  }) {
    if (!colors) return const AiTone(greyMain, greySoft);
    if (custom != null) return AiTone(custom, tint(custom, 0.9));
    final main = switch (kind) {
      'tip' => '#0F766E',
      'warn' => '#B45309',
      'success' => '#15803D',
      'danger' => '#B91C1C',
      'quote' => accent2,
      'example' => accent2,
      _ => accent,
    };
    return AiTone(main, tint(main, 0.9));
  }
}
