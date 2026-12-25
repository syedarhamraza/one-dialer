import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'squircle.dart';

/// ColorOS 17's mark on a picked picture: a ring that forms as [child] draws in from the
/// shape's edge, or [still], around it. [picked] is how far along that is, from 0 to 1.
class PickRing extends StatelessWidget {
  const PickRing(
    this.picked, {
    super.key,
    this.radius,
    this.color = Colors.white,
    this.still = false,
    required this.child,
  });

  final double picked;

  /// Of the corners; null is a circle.
  final double? radius;

  /// The ring's.
  final Color color;

  /// [child] always keeps [room] for the ring, which grows out into it from its edge.
  final bool still;
  final Widget child;

  static const _ring = 3.4, _gap = 3.1, room = _ring + _gap;

  /// As fast as on ColorOS.
  static const duration = Duration(milliseconds: 150);
  static const curve = Curves.fastOutSlowIn;

  /// [child] in its place, the ring growing around it as it's [selected] and going as it's not.
  static Widget around({required bool selected, double? radius, Color color = Colors.white, required Widget child}) =>
      Builder(
        builder: (context) => TweenAnimationBuilder<double>(
          tween: Tween(end: selected ? 1 : 0),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration,
          curve: curve,
          builder: (context, picked, child) =>
              PickRing(picked, radius: radius, color: color, still: true, child: child!),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final inset = room * picked, around = still ? room - inset : 0.0;
    final radius = this.radius == null ? null : this.radius! - around;
    final side = picked == 0
        ? BorderSide.none
        : BorderSide(
            color: color.withValues(alpha: picked),
            width: _ring * picked,
          );
    return Padding(
      padding: EdgeInsets.all(around),
      child: DecoratedBox(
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
      ),
    );
  }
}
