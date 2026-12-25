import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'squircle.dart';

/// ColorOS 17's mark on a picked picture: [child] fills the shape, then draws in from its edge as a
/// white ring forms there. [picked] is how far along that is, from 0 to 1.
class PickRing extends StatelessWidget {
  const PickRing(this.picked, {super.key, this.radius, required this.child});

  final double picked;

  /// Of the corners; null is a circle.
  final double? radius;
  final Widget child;

  static const _ring = 3.4, _gap = 3.1;

  @override
  Widget build(BuildContext context) {
    final inset = (_ring + _gap) * picked;
    final side = picked == 0
        ? BorderSide.none
        : BorderSide(
            color: Colors.white.withValues(alpha: picked),
            width: _ring * picked,
          );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(
        shape: switch (radius) {
          final radius? => SquircleBorder(side: side, borderRadius: BorderRadius.circular(radius)),
          null => CircleBorder(side: side),
        },
      ),
      child: Padding(
        padding: EdgeInsets.all(inset),
        child: switch (radius) {
          final radius? => ClipRSuperellipse(
            borderRadius: BorderRadius.circular(math.max(0, radius - inset)),
            child: child,
          ),
          null => ClipOval(child: child),
        },
      ),
    );
  }
}
