import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/layout.dart';
import '../theme/one_ui_scroll.dart';
import '../theme/one_ui_theme.dart';
import 'call_glass.dart';
import 'round_header_controls.dart';

/// A full-screen editor's controls (Call background, Move and scale) over whatever it edits:
/// Cancel, the title and the main action at the top, round tools at the bottom, or down the right
/// side when the window is short.
class EditorChrome extends StatelessWidget {
  const EditorChrome({
    super.key,
    required this.title,
    required this.cancel,
    required this.onCancel,
    required this.done,
    required this.onDone,
    required this.tools,
  });

  final Widget title;
  final String cancel, done;
  final VoidCallback? onCancel, onDone;
  final List<EditorTool> tools;

  static const _toolWidth = 100.0;

  /// A tool with its name on two lines, as the longest languages need.
  static double _toolsHeight(BuildContext context) =>
      64 + MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxText).scale(EditorTool._text) * 1.2 * 2;

  /// Large text grows the controls this far, so the title and Apply still fit side by side.
  static const _maxText = 1.3;

  static bool _short(Size size) => size.height < 520 || size.width > size.height * 1.15;

  static double _below(BuildContext context) => MediaQuery.paddingOf(context).top + 8 + 48 * headerScale(context);

  /// What the controls leave free of a page of [size].
  static Rect room(BuildContext context, Size size) {
    final padding = MediaQuery.paddingOf(context);
    final short = _short(size);
    final top = _below(context) + (short ? 8 : 16);
    final bottom = size.height - padding.bottom - (short ? 8 : _toolsHeight(context) + 14);
    return Rect.fromLTRB(
      padding.left,
      top,
      size.width - padding.right - (short ? _toolWidth : 0),
      bottom < top + 60 ? top + 60 : bottom,
    );
  }

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: _maxText,
    child: LayoutBuilder(
      builder: (context, box) {
        final padding = MediaQuery.paddingOf(context);
        return Stack(
          children: [
            Positioned(
              left: padding.left + 16,
              right: padding.right + 16,
              top: padding.top + 8,
              child: HeaderScaled(
                child: Row(
                  children: [
                    HeaderTextPill(label: cancel, onTap: onCancel),
                    Expanded(
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: title),
                    ),
                    HeaderTextPill(label: done, onTap: onDone, lit: true),
                  ],
                ),
              ),
            ),
            if (_short(box.biggest))
              Positioned(
                right: padding.right,
                top: _below(context) + 8,
                bottom: padding.bottom,
                width: _toolWidth,
                child: SingleChildScrollView(
                  physics: const HoldStillScrollPhysics(),
                  child: Column(
                    children: [
                      for (final tool in tools)
                        if (tool.shown) Padding(padding: const EdgeInsets.only(bottom: 10), child: tool),
                    ],
                  ),
                ),
              )
            else
              Positioned(
                left: padding.left,
                right: padding.right,
                bottom: padding.bottom,
                height: _toolsHeight(context),
                child: _row(context, box.maxWidth - padding.horizontal),
              ),
          ],
        );
      },
    ),
  );

  /// The [tools] in the middle of [width], a little closer to each other than to the sides. As one
  /// comes or goes, the others move over.
  Widget _row(BuildContext context, double width) {
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 380);
    // With none, the next one comes in the middle.
    final count = math.max(1, tools.where((tool) => tool.shown).length);
    final gap = math.min((width - EditorTool.size * count) / (count + 1) * .75, 44.0);
    // Each has half a gap on both sides, for its name.
    var start = (width - (EditorTool.size + gap) * count) / 2;
    final children = <Widget>[];
    for (final tool in tools) {
      children.add(
        AnimatedPositionedDirectional(
          duration: time,
          curve: Curves.easeOutCubic,
          start: start,
          top: 0,
          bottom: 0,
          width: EditorTool.size + gap,
          child: IgnorePointer(
            ignoring: !tool.shown,
            child: AnimatedSwitcher(
              duration: time,
              // Gone before the others slide over it.
              reverseDuration: time * .4,
              switchInCurve: Curves.easeOutBack,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, shown) => FadeTransition(
                opacity: shown.drive(_visible),
                child: ScaleTransition(scale: shown.drive(_grown), alignment: Alignment.topCenter, child: child),
              ),
              layoutBuilder: (child, leaving) => Stack(fit: StackFit.passthrough, children: [...leaving, ?child]),
              child: tool.shown ? tool : const SizedBox.shrink(),
            ),
          ),
        ),
      );
      if (tool.shown) start += EditorTool.size + gap;
    }
    return Stack(clipBehavior: Clip.none, children: children);
  }

  /// The curve overshoots 1, which an opacity can't.
  static final _visible = Animatable<double>.fromCallback((t) => t.clamp(0, 1));
  static final _grown = Tween(begin: .6, end: 1.0);
}

/// The title between an [EditorChrome]'s buttons: one line, shrunk to fit, and a grey one under it.
class EditorTitle extends StatelessWidget {
  const EditorTitle(this.title, {super.key, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            letterSpacing: -.2,
            color: context.palette.textPrimary,
          ),
        ),
        if (subtitle case final subtitle?)
          Text(subtitle, maxLines: 1, style: TextStyle(fontSize: 13, color: context.palette.textSecondary)),
      ],
    ),
  );
}

/// A call screen shown small (a card, the photo being framed): round corners and a fine edge, with
/// nothing outside them.
class EditorFrame extends StatelessWidget {
  const EditorFrame({super.key, required this.corner, required this.child});

  final double corner;
  final Widget child;

  /// The corners of one [width] wide, as round as an iPhone's screen.
  static double cornerOf(double width) => width * .15;

  @override
  Widget build(BuildContext context) {
    final shape = SquircleBorder(
      side: const BorderSide(color: Color(0x33FFFFFF)),
      borderRadius: BorderRadius.circular(corner),
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(shape: shape),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: child,
      ),
    );
  }
}

/// A round glass button with its name under it. One that's not always there stays in
/// [EditorChrome.tools] with [shown] false, so it comes and goes smoothly.
class EditorTool extends StatelessWidget {
  const EditorTool({super.key, required this.icon, required this.label, required this.onTap, this.shown = true});

  static const size = 56.0;
  static const _text = 12.0;

  final Widget icon;
  final String label;
  final VoidCallback onTap;
  final bool shown;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    excludeSemantics: true,
    // Again here: excluding the child's semantics drops its tap too.
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CallGlass(
            blur: false,
            // Again inside the glass, whose press would take the tap.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: SizedBox.square(
                dimension: size,
                child: IconTheme(
                  data: const IconThemeData(size: 24, color: Colors.white),
                  child: Center(child: icon),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          // Two lines of its own width, drawn smaller where the buttons are closer: no name is cut, and
          // none is laid out again as they move.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.textScalerOf(context).scale(100)),
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  textWidthBasis: TextWidthBasis.longestLine,
                  style: TextStyle(fontSize: _text, height: 1.2, color: context.palette.textPrimary),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Effects: a disc, half of it ruled lines.
class EffectsGlyph extends StatelessWidget {
  const EffectsGlyph({super.key});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(24), painter: _EffectsPainter(IconTheme.of(context).color ?? Colors.white));
}

class _EffectsPainter extends CustomPainter {
  const _EffectsPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final disc = Path()..addOval(Rect.fromCircle(center: centre, radius: 10.5));
    canvas
      ..save()
      ..clipPath(disc)
      ..drawRect(Rect.fromLTRB(centre.dx, 0, size.width, size.height), Paint()..color = color);
    for (var y = 5.4; y < 20; y += 4.4) {
      canvas.drawRect(Rect.fromLTWH(0, y, centre.dx, 2), Paint()..color = color);
    }
    canvas
      ..restore()
      ..drawCircle(
        centre,
        10,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = color,
      );
  }

  @override
  bool shouldRepaint(_EffectsPainter old) => old.color != color;
}

/// Buttons: a phone with the call's red and green buttons, or [one] white one.
class AnswerButtonsGlyph extends StatelessWidget {
  const AnswerButtonsGlyph({super.key, required this.one});
  final bool one;

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size(18, 26), painter: _AnswerButtonsPainter(one));
}

class _AnswerButtonsPainter extends CustomPainter {
  const _AnswerButtonsPainter(this.one);
  final bool one;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius((Offset.zero & size).deflate(1.2), const Radius.circular(4.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = Colors.white,
    );
    void dot(double x, Color color) => canvas.drawCircle(Offset(x, size.height - 6.6), 1.9, Paint()..color = color);
    if (one) {
      dot(size.width / 2, Colors.white);
    } else {
      dot(5.8, const Color(0xFFFF4D42));
      dot(size.width - 5.8, const Color(0xFF2FD04A));
    }
  }

  @override
  bool shouldRepaint(_AnswerButtonsPainter old) => old.one != one;
}
