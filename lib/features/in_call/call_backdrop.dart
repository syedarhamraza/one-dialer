import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'call_controls.dart';
import 'call_gradients.dart';
import 'call_pictures.dart';

/// What fills the screen behind a call: its [look], still, under the fades white text needs.
/// Backgrounds are painted into pictures once ([CallPictures]), so a frame only draws those: no
/// blur, filter or gradient runs while a call shows.
class CallBackdrop extends StatefulWidget {
  const CallBackdrop({super.key, required this.look, this.connected = false, this.dim, required this.child});

  /// Null until there's a call to show it for: the window stays black.
  final CallLook? look;

  /// The call's controls show: a photo softens under them, a pale gradient darkens.
  final bool connected;

  /// The dial pad's open progress (0-1): an even dim behind it, and a photo blurs all over.
  final ValueListenable<double>? dim;
  final Widget child;

  @override
  State<CallBackdrop> createState() => _CallBackdropState();
}

/// The fades over a sharp photo while a call rings, for Move and scale's frame.
final photoFades = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [for (final alpha in _Fades._photo) Color.fromRGBO(0, 0, 0, alpha)],
  stops: _Fades._stops,
);

class _CallBackdropState extends State<CallBackdrop> {
  /// What's drawn: [CallBackdrop.look], or the one before while its photo is made ready.
  CallLook? _shown;

  @override
  void initState() {
    super.initState();
    CallPictures.instance.addListener(_update);
    _update(rebuild: false);
  }

  @override
  void didUpdateWidget(CallBackdrop old) {
    super.didUpdateWidget(old);
    if (old.look != widget.look) _update(rebuild: false);
  }

  @override
  void dispose() {
    CallPictures.instance.removeListener(_update);
    super.dispose();
  }

  void _update({bool rebuild = true}) {
    final pictures = CallPictures.instance;
    final look = widget.look;
    final waiting = look?.photo != null && pictures.photo(look!) == null && !pictures.failed(look);
    if (waiting) pictures.load(look);
    // Another blur or style of the photo already showing: no gradient in between.
    if (!waiting || _shown?.photo != look.photo) _shown = look;
    if (rebuild && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final look = _shown;
    final still = MediaQuery.disableAnimationsOf(context);
    final photo = look == null ? null : CallPictures.instance.photo(look);
    final flat = callFlat(context);
    // Full call screen effects: the lower fades darken toward the wallpaper's own deep colour, as
    // on ColorOS, instead of black.
    final shade = look == null || flat ? null : photo?.mood.shades[look.tint] ?? callShade(look.gradient.palette.main);
    final dense = MediaQuery.sizeOf(context).aspectRatio > .68 || MediaQuery.textScalerOf(context).scale(10) > 13;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF000000)),
        // A new caller's background fades in over the last one.
        AnimatedSwitcher(
          key: ValueKey(CallPictures.instance.round),
          duration: still ? Duration.zero : const Duration(milliseconds: 400),
          layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
          child: look == null
              ? const SizedBox.expand(key: ValueKey('black'))
              : _Picture(
                  key: ValueKey((look, photo != null)),
                  look: look,
                  connected: widget.connected,
                  dim: widget.dim,
                  shade: shade,
                  dense: dense,
                ),
        ),
        CallTone(
          colour: shade,
          label: look == null || (photo == null ? !look.gradient.pale : photo.mood.low == 0)
              ? CallTone.dim
              : CallTone.bright,
          child: widget.child,
        ),
      ],
    );
  }
}

/// One look, drawn from its pictures.
class _Picture extends StatefulWidget {
  const _Picture({
    super.key,
    required this.look,
    required this.connected,
    required this.dim,
    required this.shade,
    required this.dense,
  });
  final CallLook look;
  final bool connected;
  final ValueListenable<double>? dim;
  final Color? shade;
  final bool dense;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> with SingleTickerProviderStateMixin {
  late final _call = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
    value: widget.connected ? 1 : 0,
  );

  @override
  void initState() {
    super.initState();
    CallPictures.instance.hold(widget.look);
  }

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    // Another look is another picture: it's in the key.
    if (old.connected == widget.connected) return;
    final target = widget.connected ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _call.value = target;
    } else {
      _call.animateTo(target, curve: Curves.easeOut);
    }
  }

  @override
  void dispose() {
    CallPictures.instance.release(widget.look);
    _call.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.infinite,
      painter: _PicturePainter(
        look: widget.look,
        call: _call,
        dim: widget.dim,
        shade: widget.shade,
        dense: widget.dense,
      ),
    ),
  );
}

class _PicturePainter extends CustomPainter {
  _PicturePainter({required this.look, required this.call, required this.dim, required this.shade, required this.dense})
    : super(repaint: Listenable.merge([call, ?dim]));
  final CallLook look;
  final Animation<double> call;
  final ValueListenable<double>? dim;
  final Color? shade;
  final bool dense;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final pictures = CallPictures.instance;
    final photo = pictures.photo(look);
    final keypad = (dim?.value ?? 0).clamp(0.0, 1.0);
    if (photo?.base case final base?) {
      paintCover(canvas, base, rect);
      if (photo!.frosts) {
        if (call.value > 0) {
          if (photo.frost(size, tint: shade != null) case final frost?) {
            paintCover(canvas, frost, rect, opacity: call.value);
          }
        }
        // Made only once the dial pad opens: most calls never do.
        if (keypad > 0) {
          if (photo.soft(size) case final soft?) paintCover(canvas, soft, rect, opacity: keypad);
        }
      }
    } else {
      // Stretched to the screen, so the dark parts stay under the text.
      final image = pictures.gradient(look.gradient);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width + .0, image.height + .0),
        rect,
        Paint()..filterQuality = FilterQuality.low,
      );
    }
    _Fades.paint(canvas, size, photo, look.gradient, shade: shade, dense: dense, call: call.value, keypad: keypad);
  }

  @override
  bool shouldRepaint(_PicturePainter old) =>
      old.look != look || old.shade != shade || old.dense != dense || old.dim != dim;
}

/// The dark fades over a background: one strip of colours down the screen, a single plain draw with
/// no gradient or picture to make, since the dial pad's morph changes it every frame.
abstract final class _Fades {
  /// Down the screen: the caller's lines end by the third, the call's controls start at the fifth.
  static const _stops = [0.0, .22, .42, .5, .56, .78, 1.0];

  /// [_stops] on a screen [height] tall (design px): the lines take the same room on any of them, so
  /// on a tall one a photo is dark no further down than they reach.
  static List<double> _stopsAt(double height) => [
    ..._stops.take(2),
    (320 / height).clamp(.34, _stops[2]),
    ..._stops.skip(3),
  ];

  /// How dark each stop is over a photo: ColorOS's fades at the top and bottom.
  static const _photo = [.6, .2, .16, .14, .25, .65, .95];

  /// An even dim behind the dial pad.
  static const _keypad = [.6, .45, .48, .5, .51, .55, .7];

  /// Over a pale gradient once the controls show (Bloom and Haze).
  static const _pale = [.0, .0, .085, .25, .38, .63, .76];

  static void paint(
    Canvas canvas,
    Size size,
    CallPhoto? photo,
    CallGradient gradient, {
    required Color? shade,
    required bool dense,
    required double call,
    required double keypad,
  }) {
    final alphas = [
      for (var i = 0; i < _stops.length; i++) _alpha(i, photo, gradient, dense, call, keypad, shade != null),
    ];
    if (alphas.every((a) => a == 0)) return;
    const black = Color(0xFF000000);
    final strip = ui.Vertices(
      VertexMode.triangleStrip,
      [
        for (final stop in _stopsAt(size.height)) ...[
          Offset(0, stop * size.height),
          Offset(size.width, stop * size.height),
        ],
      ],
      colors: [
        for (final (i, a) in alphas.indexed) ...List.filled(2, (i > 2 ? shade ?? black : black).withValues(alpha: a)),
      ],
    );
    canvas.drawVertices(strip, BlendMode.dst, Paint());
    strip.dispose();
  }

  static double _alpha(
    int i,
    CallPhoto? photo,
    CallGradient gradient,
    bool dense,
    double call,
    double keypad,
    bool tint,
  ) {
    final double rest, connected, pad;
    if (photo == null) {
      // Aurora's lights lie behind the caller's lines; sideways or with large text, the lines reach
      // where any gradient is bright.
      final needed = switch ((dense, gradient.pale)) {
        (true, final pale) => pale ? .5 : .3,
        (false, false) => i <= 2 ? .1 : 0.0,
        (false, true) => 0.0,
      };
      rest = needed;
      connected = math.max(needed, gradient.pale ? _pale[i] : 0);
      pad = math.max(needed, _keypad[i]);
    } else {
      final mood = photo.mood;
      final dimmed = 1 - (1 - _photo[i]) * (1 - CallPhoto.dim[photo.blur]);
      final needed = dense
          ? mood.any
          : i <= 2
          ? mood.top
          : 0.0;
      rest = math.max(dimmed, needed);
      // Tinted, the frost has already darkened the photo there; without it, the deep colour needs
      // a little more than black would.
      connected = i >= 3 && !(tint && photo.frosts) ? math.max(rest, math.min(1, mood.low * (tint ? 1.09 : 1))) : rest;
      pad = math.max(_keypad[i], mood.any);
    }
    return ui.lerpDouble(ui.lerpDouble(rest, connected, call), pad, keypad)!;
  }
}
