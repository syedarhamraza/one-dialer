import 'dart:math' as math;

import 'package:flutter/material.dart';

enum EditorIcon { photo, resize, twoButtons, oneButton, effects, preview, reset, rotate }

/// A photo editor's icon: solid white shapes over a dimmer layer, with a gap where they'd touch.
class EditorGlyph extends StatelessWidget {
  const EditorGlyph(this.icon, {super.key, this.size = 30});

  final EditorIcon icon;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _GlyphPainter(icon));
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.icon);
  final EditorIcon icon;

  /// Each icon's shapes on a 28 x 28 grid, made once.
  static final _made = <EditorIcon, List<(Path, Paint)>>{};

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 28);
    for (final (path, paint) in _made[icon] ??= _make(icon)) {
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.icon != icon;

  static const _white = Colors.white, _dim = Color(0x73FFFFFF);

  static List<(Path, Paint)> _make(EditorIcon icon) => switch (icon) {
    // A photo on the phone: the sun over two hills.
    EditorIcon.photo => [
      ..._body,
      (_disc(16.6, 9.3, 1.95), _fill(_white)),
      (
        Path.combine(
          PathOperation.intersect,
          _screen,
          Path()..addPolygon(const [
            Offset(6, 20.4), Offset(11.3, 13.6), Offset(14.9, 18.2), Offset(16.7, 16.2), Offset(22, 21.8), //
            Offset(22, 26), Offset(6, 26),
          ], true),
        ),
        _fill(_white),
      ),
    ],
    // The framed part, grown out of the corner of the whole photo.
    EditorIcon.resize => [
      (_without(_box(2, 2, 24, 24, 6.5), _box(.2, 10.8, 17, 17, 6)), _fill(_dim)),
      (_box(2, 12.6, 13.4, 13.4, 4.2), _fill(_white)),
      (
        Path()
          ..moveTo(16.4, 11.6)
          ..lineTo(21, 7)
          ..moveTo(15.8, 7)
          ..lineTo(21, 7)
          ..lineTo(21, 12.2),
        _stroke(_white, 2.4),
      ),
    ],
    EditorIcon.twoButtons => [
      ..._phone,
      (_disc(10.9, 20.2, 2.35), _fill(const Color(0xFFFF4D42))),
      (_disc(17.1, 20.2, 2.35), _fill(const Color(0xFF2FD04A))),
    ],
    EditorIcon.oneButton => [..._phone, (_box(9.4, 18.6, 9.2, 4.2, 2.1), _fill(_white))],
    // A disc coming apart into thinner, fainter slats.
    EditorIcon.effects => [
      for (final (left, width, alpha) in const [
        (14.0, 14.0, 1.0),
        (10.1, 2.7, .9),
        (6.7, 2.1, .68),
        (3.9, 1.5, .46),
        (1.7, 1.0, .3),
      ])
        (
          Path.combine(
            PathOperation.intersect,
            _disc(14, 14, 12.4),
            Path()..addRect(Rect.fromLTWH(left, 0, width, 28)),
          ),
          _fill(_white.withValues(alpha: alpha)),
        ),
    ],
    // The call, filling the screen.
    EditorIcon.preview => [
      (_box(8.6, 5.6, 10.8, 16.8, 3.2), _fill(_white)),
      (
        Path()
          ..moveTo(4, 8.6)
          ..lineTo(4, 6.4)
          ..arcToPoint(const Offset(8.2, 2.2), radius: const Radius.circular(4.2))
          ..lineTo(9.6, 2.2)
          ..moveTo(18.4, 2.2)
          ..lineTo(19.8, 2.2)
          ..arcToPoint(const Offset(24, 6.4), radius: const Radius.circular(4.2))
          ..lineTo(24, 8.6)
          ..moveTo(24, 19.4)
          ..lineTo(24, 21.6)
          ..arcToPoint(const Offset(19.8, 25.8), radius: const Radius.circular(4.2))
          ..lineTo(18.4, 25.8)
          ..moveTo(9.6, 25.8)
          ..lineTo(8.2, 25.8)
          ..arcToPoint(const Offset(4, 21.6), radius: const Radius.circular(4.2))
          ..lineTo(4, 19.4),
        // Brighter than the other dim layers: it's thin, and small on the card.
        _stroke(const Color(0xA6FFFFFF), 2.3),
      ),
    ],
    // Back around the photo.
    EditorIcon.reset => [
      (_box(9.1, 10.2, 9.8, 9.8, 2.9), _fill(_dim)),
      ..._arrow(const Offset(14, 15.1), 10.8, from: .93, turn: -1.52, head: 3.7),
    ],
    // The photo as it was, and turned.
    EditorIcon.rotate => [
      (_without(_box(2, 3.4, 12.4, 22.8, 3.8), _box(.2, 12, 27.6, 16, 5.4)), _fill(_dim)),
      (_box(2, 13.8, 24, 12.4, 3.8), _fill(_white)),
      ..._arrow(const Offset(15.6, 12.6), 7.6, from: -.46, turn: .3, head: 3.1),
    ],
  };

  static final _screen = _box(7.9, 4.1, 12.2, 19.8, 2.5);

  /// A phone, its screen dim.
  static final _body = [
    (_screen, _fill(const Color(0x40FFFFFF))),
    (_box(5.95, 2.15, 16.1, 23.7, 4.45), _stroke(_white, 2.3)),
  ];

  /// One showing a call: the caller's lines at the top.
  static final _phone = [
    ..._body,
    (_box(9.2, 6.4, 9.6, 2.4, 1.2), _fill(_white)),
    (_box(9.2, 10.3, 6, 2, 1), _fill(_dim)),
  ];

  /// An arrow around [centre], [turn] on from [from] (both in half turns, clockwise from the right).
  static List<(Path, Paint)> _arrow(
    Offset centre,
    double radius, {
    required double from,
    required double turn,
    required double head,
  }) {
    final end = (from + turn) * math.pi;
    final way = end + turn.sign * (math.pi / 2 + .12);
    Offset at(double along, double across) =>
        centre + Offset.fromDirection(end, radius) + Offset(along, across).rotated(way);
    final tip = Path()..addPolygon([at(head, 0), at(-head * .35, -head * .92), at(-head * .35, head * .92)], true);
    return [
      (
        Path()..addArc(Rect.fromCircle(center: centre, radius: radius), from * math.pi, turn * math.pi),
        _stroke(_white, 2.6),
      ),
      (tip, _fill(_white)),
      (tip, _stroke(_white, 1.4)), // rounds its corners
    ];
  }

  static Path _box(double left, double top, double width, double height, double radius) =>
      Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left, top, width, height), Radius.circular(radius)));

  static Path _disc(double x, double y, double radius) =>
      Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: radius));

  static Path _without(Path path, Path hole) => Path.combine(PathOperation.difference, path, hole);

  static Paint _fill(Color color) => Paint()..color = color;

  static Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
}

extension on Offset {
  Offset rotated(double angle) => Offset.fromDirection(direction + angle, distance);
}
