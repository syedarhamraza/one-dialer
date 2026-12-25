import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show Matrix4;

import '../../l10n/l10n.dart';

/// How a gradient background's colours are laid out.
enum GradientPattern {
  aurora,
  bloom,
  haze;

  String label(AppLocalizations l10n) => switch (this) {
    aurora => l10n.callBackgroundAurora,
    bloom => l10n.callBackgroundBloom,
    haze => l10n.callBackgroundHaze,
  };
}

/// A hand-placed Aurora: its base (top, middle, bottom), glows (x and y as shares of the screen,
/// radius in design px) and the ribbon across it.
typedef AuroraLayout = ({List<Color> base, List<(Color, double, double, double)> glows, Color ribbon});

/// One gradient's colours, from near black at the top to [foot] at the bottom of Haze.
@immutable
class CallPalette {
  const CallPalette(this.top, this.deep, this.main, this.second, this.soft, this.foot, {this.layout});
  final Color top, deep, main, second, soft, foot;

  /// Aurora's own layout; null derives one from the colours.
  final AuroraLayout? layout;

  static Color _hsl(double h, double s, double l) =>
      HSLColor.fromAHSL(1, h % 360, s.clamp(0.0, 1.0), l.clamp(0.0, 1.0)).toColor();

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  /// A whole palette from [colours]: one (an avatar's, a saved swatch's) or a photo's main ones,
  /// the strongest first. Only hue and saturation count, so white text reads on any of them.
  factory CallPalette.from(List<Color> colours) {
    final tones = [for (final c in colours.take(4)) HSLColor.fromColor(c)];
    final first = tones.first;
    final h = first.hue;
    // A grey photo stays grey: its colours fade out together below a quarter saturation.
    final k = (first.saturation / .25).clamp(0.0, 1.0);
    Color foot(double hue) =>
        _mix(_hsl(hue, .2 * k, .45), Color.lerp(const Color(0xFF72757A), const Color(0xFF6B7381), k)!, .7);
    if (tones.length == 1) {
      return CallPalette(
        _hsl(h, .55 * k, .05),
        _hsl(h - 14, .62 * k, .18),
        _hsl(h, .58 * k, .43),
        _hsl(h + 22, .74 * k, .62),
        _hsl(h + 10, .32 * k, .70),
        foot(h),
      );
    }
    // Several: each gets its own part of the picture, the strongest the widest.
    final second = tones[1].hue;
    final third = tones.length > 2 ? tones[2].hue : h - 40;
    final fourth = tones.length > 3 ? tones[3].hue : h - 60;
    return CallPalette(
      _hsl(h - 20, .5, .06),
      _hsl(h - 14, .5, .2),
      _hsl(h, .5, .5),
      _hsl(second, .72, .64),
      _hsl(h + 10, .32, .72),
      foot(third),
      layout: (
        base: [_hsl(h - 30, .4, .22), _hsl(h - 36, .44, .13), _hsl(h - 36, .5, .04)],
        glows: [
          (_hsl(second, .74, .64), .18, .08, 330),
          (_hsl(h, .5, .54), .94, .36, 360),
          (_hsl(third, .66, .36), .20, .72, 390),
          (_hsl(fourth, .6, .52), .90, .90, 300),
        ],
        ribbon: _hsl(second, .8, .78),
      ),
    );
  }

  /// The colour choices, by the name they're saved under.
  static const named = <String, CallPalette>{
    'lagoon': CallPalette(
      Color(0xFF03161C),
      Color(0xFF0B4A5A),
      Color(0xFF12A7A0),
      Color(0xFF1E7BFF),
      Color(0xFF9FD8CF),
      Color(0xFF5F7687), //
      layout: (
        base: [Color(0xFF053740), Color(0xFF041B26), Color(0xFF01070B)],
        glows: [
          (Color(0xFF12D6C0), .10, .10, 340),
          (Color(0xFF1E7BFF), .98, .40, 380),
          (Color(0xFF0A9E9A), .28, .74, 360),
          (Color(0xFF6CF2CF), .76, .14, 200),
        ],
        ribbon: Color(0xFF8BFFE3),
      ),
    ),
    'dusk': CallPalette(
      Color(0xFF0F0720),
      Color(0xFF3A1C66),
      Color(0xFFB0488A),
      Color(0xFFFF8A5C),
      Color(0xFFD9A9B8),
      Color(0xFF6A678C), //
      layout: (
        base: [Color(0xFF33175C), Color(0xFF1C0B33), Color(0xFF08030F)],
        glows: [
          (Color(0xFFFF8A5C), .88, .12, 330),
          (Color(0xFFE0468C), .06, .38, 380),
          (Color(0xFF6C3BFF), .78, .70, 400),
          (Color(0xFFFFB27A), .44, .02, 210),
        ],
        ribbon: Color(0xFFFF9FC2),
      ),
    ),
    'ember': CallPalette(
      Color(0xFF140502),
      Color(0xFF5A170A),
      Color(0xFFC93A1B),
      Color(0xFFFFA02A),
      Color(0xFFC79A80),
      Color(0xFF7A6A66), //
      layout: (
        base: [Color(0xFF4A1208), Color(0xFF200805), Color(0xFF080202)],
        glows: [
          (Color(0xFFFF5A1F), .14, .14, 350),
          (Color(0xFFFFB020), .96, .28, 280),
          (Color(0xFFC2123F), .34, .60, 400),
          (Color(0xFF8A1234), .92, .84, 340),
        ],
        ribbon: Color(0xFFFFC45C),
      ),
    ),
    'orchid': CallPalette(
      Color(0xFF0D0314),
      Color(0xFF3F1166),
      Color(0xFF8E35D6),
      Color(0xFFFF5FD2),
      Color(0xFFC9A6DE),
      Color(0xFF6B6488), //
      layout: (
        base: [Color(0xFF2E0C44), Color(0xFF160524), Color(0xFF06020C)],
        glows: [
          (Color(0xFFB23CFD), .88, .16, 350),
          (Color(0xFFFF5FD2), .10, .32, 290),
          (Color(0xFF3B1FD1), .24, .72, 420),
          (Color(0xFF8A2BE2), .96, .78, 300),
        ],
        ribbon: Color(0xFFF2A6FF),
      ),
    ),
    'forest': CallPalette(
      Color(0xFF02100A),
      Color(0xFF0C3D26),
      Color(0xFF1F8A52),
      Color(0xFF9EE05A),
      Color(0xFFA9C7A4),
      Color(0xFF5C6F68), //
      layout: (
        base: [Color(0xFF07361F), Color(0xFF041C12), Color(0xFF010805)],
        glows: [
          (Color(0xFF22C76A), .86, .12, 310),
          (Color(0xFF0E8F7A), .06, .42, 400),
          (Color(0xFF9EE05A), .26, .04, 220),
          (Color(0xFF0B6B45), .80, .72, 380),
        ],
        ribbon: Color(0xFFC9FF9A),
      ),
    ),
    'midnight': CallPalette(
      Color(0xFF02040F),
      Color(0xFF101E5C),
      Color(0xFF3D5BFF),
      Color(0xFF7A4DFF),
      Color(0xFF9AA6D8),
      Color(0xFF545C78), //
      layout: (
        base: [Color(0xFF0E1A4D), Color(0xFF080E2A), Color(0xFF02040B)],
        glows: [
          (Color(0xFF3D5BFF), .14, .18, 360),
          (Color(0xFF7A4DFF), .96, .46, 330),
          (Color(0xFF16B8F3), .62, .06, 230),
          (Color(0xFF2431A8), .40, .80, 400),
        ],
        ribbon: Color(0xFF9DB4FF),
      ),
    ),
    'rose': CallPalette(
      Color(0xFF14040C),
      Color(0xFF5A1734),
      Color(0xFFD14B72),
      Color(0xFFFFA58C),
      Color(0xFFE0B4BC),
      Color(0xFF80697A), //
      layout: (
        base: [Color(0xFF45122A), Color(0xFF210815), Color(0xFF0A0306)],
        glows: [
          (Color(0xFFFF6B8B), .82, .14, 340),
          (Color(0xFFFFA58C), .10, .06, 250),
          (Color(0xFFB5179E), .08, .58, 400),
          (Color(0xFFE63963), .92, .76, 300),
        ],
        ribbon: Color(0xFFFFC2D1),
      ),
    ),
    'graphite': CallPalette(
      Color(0xFF08090B),
      Color(0xFF24272D),
      Color(0xFF555E6D),
      Color(0xFF8D97A8),
      Color(0xFFA7ACB5),
      Color(0xFF6A707A), //
      layout: (
        base: [Color(0xFF2A2D33), Color(0xFF141519), Color(0xFF050506)],
        glows: [
          (Color(0xFF6B7484), .18, .12, 340),
          (Color(0xFF8D97A8), .94, .30, 240),
          (Color(0xFF3F4754), .40, .70, 420),
          (Color(0xFF4B5565), .90, .86, 300),
        ],
        ribbon: Color(0xFFC9CED8),
      ),
    ),
    'garnet': CallPalette(
      Color(0xFF1E0704),
      Color(0xFF4A1509),
      Color(0xFF8E3532),
      Color(0xFFB07A76),
      Color(0xFFB9959A),
      Color(0xFF6B7381), //
    ),
    'prism': CallPalette(
      Color(0xFF0D0D18),
      Color(0xFF6E2C44),
      Color(0xFF5560B0),
      Color(0xFFD6AD7C),
      Color(0xFFC6B2C2),
      Color(0xFF8E8AA4), //
    ),
    'ocean': CallPalette(
      Color(0xFF020B18),
      Color(0xFF06335C),
      Color(0xFF0E74B8),
      Color(0xFF2FD3E0),
      Color(0xFF97C4D6),
      Color(0xFF4F6C80), //
    ),
    'sunset': CallPalette(
      Color(0xFF140818),
      Color(0xFF4E1C4F),
      Color(0xFFD0533F),
      Color(0xFFFFC04D),
      Color(0xFFD9AC92),
      Color(0xFF76657E), //
    ),
    'mint': CallPalette(
      Color(0xFF04120F),
      Color(0xFF0F4A42),
      Color(0xFF2FAE8B),
      Color(0xFFB8F2C9),
      Color(0xFFB5D9CC),
      Color(0xFF64807C), //
    ),
    'sand': CallPalette(
      Color(0xFF120C07),
      Color(0xFF4A3424),
      Color(0xFF9A7350),
      Color(0xFFE0BE8A),
      Color(0xFFCDB89C),
      Color(0xFF77706A), //
    ),
    'cherry': CallPalette(
      Color(0xFF150308),
      Color(0xFF5C0A22),
      Color(0xFFC01444),
      Color(0xFFFF4F7B),
      Color(0xFFD4929F),
      Color(0xFF7D5F6C), //
    ),
    'glacier': CallPalette(
      Color(0xFF070D14),
      Color(0xFF23394F),
      Color(0xFF5B8DB8),
      Color(0xFFCDE6F5),
      Color(0xFFAFC3D4),
      Color(0xFF687888), //
    ),
    'iris': CallPalette(
      Color(0xFF0B0820),
      Color(0xFF2A1F6B),
      Color(0xFF6A58D6),
      Color(0xFFB9A4FF),
      Color(0xFFB8B3E0),
      Color(0xFF646284), //
    ),
  };

  static String label(AppLocalizations l10n, String name) => switch (name) {
    'lagoon' => l10n.colourLagoon,
    'dusk' => l10n.colourDusk,
    'ember' => l10n.colourEmber,
    'orchid' => l10n.colourOrchid,
    'forest' => l10n.colourForest,
    'midnight' => l10n.colourMidnight,
    'rose' => l10n.colourRose,
    'graphite' => l10n.colourGraphite,
    'garnet' => l10n.colourGarnet,
    'prism' => l10n.colourPrism,
    'ocean' => l10n.colourOcean,
    'sunset' => l10n.colourSunset,
    'mint' => l10n.colourMint,
    'sand' => l10n.colourSand,
    'cherry' => l10n.colourCherry,
    'glacier' => l10n.colourGlacier,
    _ => l10n.colourIris,
  };
}

/// What a light of colour [c] leaves of an inverted picture. Multiplied into one, lights add up as
/// `BlendMode.screen` would have them. That blend itself drew a thin line from corner to corner: Impeller
/// reads the picture back for it, and does so twice where a rectangle's two triangles meet.
Color unlit(Color c) => Color.from(alpha: 1, red: 1 - c.r * c.a, green: 1 - c.g * c.a, blue: 1 - c.b * c.a);

/// A finished gradient background: a still picture, painted once (see `CallPictures`).
@immutable
class CallGradient {
  /// In a chosen palette ([CallPalette.named]).
  const CallGradient.named(this.pattern, String this.name) : colours = const [];

  /// In a palette made from [colours] ([CallPalette.from]).
  const CallGradient.from(this.pattern, this.colours) : name = null;

  final GradientPattern pattern;
  final String? name;
  final List<Color> colours;

  CallPalette get palette => CallPalette.named[name] ?? CallPalette.from(colours);

  /// The screen the gradients were designed on; every other shape stretches the same picture, so
  /// the dark parts stay under the text.
  static const size = Size(420, 933);

  /// Pale toward the bottom: once the call's controls show, it darkens further there.
  bool get pale => pattern != GradientPattern.aurora;

  void paint(Canvas canvas) {
    final p = palette;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    switch (pattern) {
      case GradientPattern.aurora:
        _aurora(canvas, p);
      case GradientPattern.bloom:
        _bloom(canvas, p);
      case GradientPattern.haze:
        _haze(canvas, p);
    }
    canvas.restore();
  }

  static Color _a(Color c, double alpha) => c.withValues(alpha: alpha);
  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  static void _fill(Canvas canvas, ui.Gradient shader, [BlendMode blend = BlendMode.srcOver]) => canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = shader
      ..blendMode = blend,
  );

  static ui.Gradient _down(List<Color> colors, List<double> stops) =>
      ui.Gradient.linear(Offset.zero, Offset(0, size.height), colors, stops);

  /// An ellipse of [rx] by [ry] around ([x], [y]), turned by [angle].
  static ui.Gradient _glow(
    double x,
    double y,
    double rx,
    double ry,
    List<Color> colors,
    List<double> stops, [
    double angle = 0,
  ]) => ui.Gradient.radial(
    Offset.zero,
    1,
    colors,
    stops,
    TileMode.clamp,
    (Matrix4.translationValues(x, y, 0)
          ..rotateZ(angle)
          ..scaleByDouble(rx, ry, 1, 1))
        .storage,
  );

  static void _cloud(Canvas canvas, double rx, double ry, double x, double y, Color c, [double alpha = .95]) => _fill(
    canvas,
    _glow(x * size.width, y * size.height, rx, ry, [_a(c, alpha), _a(c, alpha * .7), _a(c, 0)], const [0, .34, 1]),
  );

  static void _aurora(Canvas canvas, CallPalette p) {
    final layout =
        p.layout ??
        (
          base: [p.deep, _mix(p.deep, p.top, .55), p.top],
          glows: [
            (p.second, .88, .12, 320.0),
            (p.main, .06, .38, 380.0),
            (_mix(p.main, p.deep, .3), .78, .70, 400.0),
            (_mix(p.second, p.main, .45), .40, .0, 210.0),
          ],
          ribbon: _mix(p.main, const Color(0xFFFFFFFF), .25),
        );
    List<Color> light(Color c, List<double> alphas) => [for (final alpha in alphas) unlit(_a(c, alpha))];
    canvas.saveLayer(Offset.zero & size, Paint()..invertColors = true);
    _fill(canvas, _down([for (final c in layout.base) unlit(c)], const [0, .5, 1]));
    for (final (c, x, y, r) in layout.glows) {
      _fill(
        canvas,
        _glow(x * size.width, y * size.height, r, r, light(c, const [.85, .4, 0]), const [0, .48, 1]),
        BlendMode.modulate,
      );
    }
    _fill(
      canvas,
      _glow(210, 355, 360, 105, light(layout.ribbon, const [.3, 0]), const [0, 1], -24 * math.pi / 180),
      BlendMode.modulate,
    );
    canvas.restore();
    final low = layout.base.last;
    _fill(
      canvas,
      _down(
        [const Color(0x78000000), const Color(0x24000000), _a(low, 0), _a(low, .4), _a(low, .85)],
        const [0, .24, .52, .78, 1],
      ),
    );
  }

  static void _bloom(Canvas canvas, CallPalette p) {
    _fill(
      canvas,
      _down(
        [
          p.top, p.top, _mix(p.deep, p.top, .5), _mix(p.main, p.deep, .45), _mix(p.main, p.soft, .4), //
          _mix(p.soft, p.main, .22), p.soft,
        ],
        const [0, .14, .34, .54, .73, .88, 1],
      ),
    );
    _cloud(canvas, 380, 240, .96, 1.01, _mix(p.soft, p.second, .3), .92);
    _cloud(canvas, 300, 190, .50, .70, _mix(p.main, p.soft, .55), .8);
    _cloud(canvas, 250, 300, 1.04, .66, p.second);
    _cloud(canvas, 380, 330, .02, .55, p.main, .98);
    _cloud(canvas, 330, 270, .96, .44, p.deep, .96);
    _fill(canvas, _down([_a(p.top, .97), _a(p.top, .75), _a(p.top, 0)], const [0, .17, .45]));
  }

  static void _haze(Canvas canvas, CallPalette p) {
    // 170 degrees in CSS: down the screen, leaning a little to the right.
    const angle = 170 * math.pi / 180;
    final way = Offset(math.sin(angle), -math.cos(angle));
    final reach = way * ((size.width * way.dx.abs() + size.height * way.dy.abs()) / 2);
    final centre = size.center(Offset.zero);
    _fill(
      canvas,
      ui.Gradient.linear(
        centre - reach,
        centre + reach,
        [p.top, p.top, p.deep, p.main, _mix(p.main, p.foot, .55), p.foot],
        const [0, .09, .27, .51, .74, 1],
      ),
    );
    _cloud(canvas, 360, 290, -.10, .62, p.main, .8);
    _cloud(canvas, 440, 330, 1.04, 1.03, p.foot, .9);
    _cloud(canvas, 330, 340, 1.06, .49, _mix(p.second, p.soft, .35), .82);
    _fill(canvas, _down([_a(p.top, .85), _a(p.top, 0)], const [0, .3]));
  }

  @override
  bool operator ==(Object other) =>
      other is CallGradient && other.pattern == pattern && other.name == name && listEquals(other.colours, colours);

  @override
  int get hashCode => Object.hash(pattern, name, Object.hashAll(colours));
}
