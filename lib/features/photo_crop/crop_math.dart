import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Where the photo sits under the crop frame. Lengths on screen are in frame heights (the frame is
/// `aspect` wide and 1 high), measured from the frame's centre, so nothing depends on its size.
@immutable
class CropView {
  const CropView({required this.centre, required this.scale, this.turns = 0});

  /// The photo point, in photo pixels, under the frame's centre.
  final Offset centre;

  /// Frame heights per photo pixel.
  final double scale;

  /// Clockwise quarter turns; between whole ones only while it animates.
  final double turns;

  static CropView lerp(CropView a, CropView b, double t) => CropView(
    centre: Offset.lerp(a.centre, b.centre, t)!,
    scale: lerpDouble(a.scale, b.scale, t)!,
    turns: lerpDouble(a.turns, b.turns, t)!,
  );
}

/// A [CropView] that can be saved: it means the same on any copy of the photo, whatever its size.
@immutable
class CropFraming {
  const CropFraming(this.x, this.y, this.zoom, this.turns);

  /// The photo point under the frame's centre, as shares of its width and height.
  final double x, y;

  /// How far zoomed in: 1 when the photo just covers the frame.
  final double zoom;

  /// Clockwise quarter turns, 0 to 3.
  final int turns;

  String get stored => [
    for (final v in [x, y, zoom]) v.toStringAsFixed(5),
    '$turns',
  ].join(',');

  /// Reads [stored]'s parts; null when any is missing or makes no sense.
  static CropFraming? parse(Iterable<String> parts) {
    final v = [for (final part in parts) double.tryParse(part)];
    if (v.length < 4 || v.any((v) => v == null || !v.isFinite)) return null;
    return CropFraming(v[0]!.clamp(0, 1), v[1]!.clamp(0, 1), math.max(1, v[2]!), v[3]!.round() % 4);
  }
}

/// The crop's geometry: a [photo] (pixels) under a frame of [aspect] (width / height), saved at most
/// [max] px on its long side.
class CropGeometry {
  CropGeometry({required this.photo, required double aspect, required this.max}) : frame = Size(aspect, 1);

  final Size photo;
  final Size frame;
  final int max;

  /// How far past the bounds a finger can pull, as a share of its movement.
  static const _give = .35;

  /// The frame's bounding box on the photo, in photo pixels at scale 1.
  Size _span(double turns) {
    final c = math.cos(turns * math.pi / 2).abs(), s = math.sin(turns * math.pi / 2).abs();
    return Size(frame.width * c + frame.height * s, frame.width * s + frame.height * c);
  }

  /// The photo just covers the frame.
  double minScale(double turns) {
    final span = _span(turns);
    return math.max(span.width / photo.width, span.height / photo.height);
  }

  /// At most 2 saved pixels per photo pixel, past which it looks blurry. A photo too small for that
  /// even unzoomed doesn't zoom.
  double maxScale(double turns) => math.max(minScale(turns), frame.longestSide * 2 / max);

  /// The whole frame filled with as much of the photo as fits, centred.
  CropView get start => CropView(centre: photo.center(Offset.zero), scale: minScale(0));

  /// [view], at a whole turn, as it can be saved.
  CropFraming framing(CropView view) {
    final turns = view.turns.round() % 4;
    return CropFraming(
      view.centre.dx / photo.width,
      view.centre.dy / photo.height,
      view.scale / minScale(turns.toDouble()),
      turns,
    );
  }

  /// Where a saved [framing] puts this photo.
  CropView view(CropFraming framing) => clamp(
    CropView(
      centre: Offset(framing.x * photo.width, framing.y * photo.height),
      scale: framing.zoom * minScale(framing.turns.toDouble()),
      turns: framing.turns.toDouble(),
    ),
  );

  /// The nearest view with the frame filled and the zoom within its limits, at any angle.
  CropView clamp(CropView view) {
    final scale = view.scale.clamp(minScale(view.turns), maxScale(view.turns));
    final half = _span(view.turns) / scale / 2;
    // At the minimum scale the two ends meet, and rounding can cross them.
    double within(double v, double half, double side) => half * 2 >= side ? side / 2 : v.clamp(half, side - half);
    return CropView(
      centre: Offset(
        within(view.centre.dx, half.width, photo.width),
        within(view.centre.dy, half.height, photo.height),
      ),
      scale: scale,
      turns: view.turns,
    );
  }

  /// [view] with only part of what's out of bounds, so a finger pulls against it.
  CropView stretch(CropView view) => _pull(view, _give);

  /// The view [stretch] was given to show [view]: picks a photo up mid-spring without a jump.
  CropView unstretch(CropView view) => _pull(view, 1 / _give);

  CropView _pull(CropView view, double by) {
    final bound = clamp(view);
    return CropView(
      centre: bound.centre + (view.centre - bound.centre) * by,
      scale: bound.scale * math.pow(view.scale / bound.scale, by),
      turns: view.turns,
    );
  }

  /// The photo pixel under [point] on the screen.
  Offset toPhoto(CropView view, Offset point) => view.centre + _rotate(point, -view.turns) / view.scale;

  /// Where a photo [pixel] shows on the screen.
  Offset toScreen(CropView view, Offset pixel) => _rotate((pixel - view.centre) * view.scale, view.turns);

  /// [view] scaled by [zoom], with the photo pixel that was under [from] now under [to].
  CropView moved(CropView view, {required Offset from, required Offset to, double zoom = 1}) {
    final held = toPhoto(view, from);
    final scale = view.scale * zoom;
    return CropView(centre: held - _rotate(to, -view.turns) / scale, scale: scale, turns: view.turns);
  }

  /// [view] a quarter turn clockwise, as far zoomed in as before.
  CropView rotated(CropView view) {
    final turns = view.turns.roundToDouble() + 1;
    return clamp(
      CropView(centre: view.centre, scale: view.scale / minScale(view.turns) * minScale(turns), turns: turns),
    );
  }

  /// The framed part of the photo, in photo pixels, before turning. [view] must be clamped, at a whole turn.
  Rect crop(CropView view) => Rect.fromCenter(
    center: view.centre,
    width: _span(view.turns).width / view.scale,
    height: _span(view.turns).height / view.scale,
  ).intersect(Offset.zero & photo);

  /// The saved size: the framed part's own pixels, [max] at most on the long side, exactly the frame's shape.
  ({int width, int height}) output(CropView view) {
    final long = math.min(max.toDouble(), frame.longestSide / view.scale);
    final size = frame * (long / frame.longestSide);
    return (width: math.max(1, size.width.round()), height: math.max(1, size.height.round()));
  }

  static Offset _rotate(Offset p, double turns) {
    final c = math.cos(turns * math.pi / 2), s = math.sin(turns * math.pi / 2);
    return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
  }
}
