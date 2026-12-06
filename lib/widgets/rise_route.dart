import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../features/in_call/call_controls.dart';
import '../theme/one_ui_theme.dart';
import 'call_glyph.dart';

/// The keypad sheet's motion, shared by pages that rise like it: up on a soft spring that
/// settles without a bounce, down quickly, speeding up as it goes (Material's emphasized
/// accelerate).
final kSheetRise = GlassSpringCurve(
  SpringDescription.withDampingRatio(mass: 1, stiffness: 300, ratio: .85),
  const Duration(milliseconds: 450),
);
const kSheetDrop = Cubic(0.3, 0, 0.8, 0.15);

/// A page that slides up from the bottom like the keypad sheet, and back down when closed.
class RisePageRoute<T> extends PageRoute<T> {
  RisePageRoute({required this.builder});

  final WidgetBuilder builder;

  /// Android's Remove animations: no slide at all.
  bool get _still => navigator != null && MediaQuery.maybeDisableAnimationsOf(navigator!.context) == true;

  @override
  Duration get transitionDuration => _still ? Duration.zero : const Duration(milliseconds: 450);

  @override
  Duration get reverseTransitionDuration => _still ? Duration.zero : const Duration(milliseconds: 240);

  // See-through, so the page below shows above it while it slides. Kept see-through once
  // open too: an opaque page stops the page below painting, and bringing it back cost a
  // ~200 ms frame as the page started down.
  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      // Its glass pills share one backdrop read, like pages on the theme's slide.
      BackdropGroup(child: GlassBackdropGroup(child: builder(context)));

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    child = _BackGesture(route: this, child: child);
    if (MediaQuery.disableAnimationsOf(context)) return FadeTransition(opacity: animation, child: child);
    return SlideTransition(
      // Linear during Android's back swipe, so the page follows the finger down.
      position:
          (popGestureInProgress
                  ? animation
                  : CurvedAnimation(parent: animation, curve: kSheetRise, reverseCurve: kSheetDrop.flipped))
              .drive(Tween(begin: const Offset(0, 1), end: Offset.zero)),
      child: child,
    );
  }
}

/// Hands Android's predictive back swipe to [route], as the theme's page transition does
/// for Material pages; without it the page only drops once the swipe is released.
class _BackGesture extends StatefulWidget {
  const _BackGesture({required this.route, required this.child});
  final PageRoute<dynamic> route;
  final Widget child;

  @override
  State<_BackGesture> createState() => _BackGestureState();
}

class _BackGestureState extends State<_BackGesture> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final route = widget.route;
    if (backEvent.isButtonEvent || !route.isCurrent || !route.popGestureEnabled) return false;
    route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      widget.route.handleUpdateBackGestureProgress(progress: 1 - backEvent.progress);

  @override
  void handleCancelBackGesture() => widget.route.handleCancelBackGesture();

  @override
  void handleCommitBackGesture() => widget.route.handleCommitBackGesture();

  @override
  Widget build(BuildContext context) => widget.child;
}

/// ColorOS 17's Contacts + opening (measured from a recording): the button's green circle
/// grows into the page on a fast spring, about 80% of the way 90 ms in and settled by
/// ~350 ms. The green fades out as the page shows through and the + fades first. Behind it
/// the tab blurs (dims below full visual effects). It closes the same way back into the
/// button, the page turning green as it lands, and follows Android's back swipe.
final kGrow = GlassSpringCurve(
  SpringDescription.withDampingRatio(mass: 1, stiffness: 900, ratio: 1),
  const Duration(milliseconds: 450),
);

/// A page that grows out of [from] (in the navigator's coordinates), a [color] circle such
/// as the Contacts tab's green +, and shrinks back into it when closed.
class GrowPageRoute<T> extends PageRoute<T> {
  GrowPageRoute({required this.builder, required this.from, required this.color, required this.icon});

  final WidgetBuilder builder;
  final Rect from;
  final Color color;
  final IconData icon;

  bool get _still => navigator != null && MediaQuery.maybeDisableAnimationsOf(navigator!.context) == true;

  @override
  Duration get transitionDuration => _still ? Duration.zero : const Duration(milliseconds: 450);

  @override
  Duration get reverseTransitionDuration => _still ? Duration.zero : const Duration(milliseconds: 400);

  // See-through, as RisePageRoute is: the tab shows (blurred) around the growing card.
  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      BackdropGroup(child: GlassBackdropGroup(child: builder(context)));

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    child = _BackGesture(route: this, child: child);
    if (MediaQuery.disableAnimationsOf(context)) return FadeTransition(opacity: animation, child: child);
    return _Grow(
      // Linear during Android's back swipe, so the card follows the finger.
      animation: popGestureInProgress
          ? animation
          : CurvedAnimation(parent: animation, curve: kGrow, reverseCurve: kGrow.flipped),
      from: from,
      color: color,
      icon: icon,
      child: child,
    );
  }
}

class _Grow extends StatefulWidget {
  const _Grow({
    required this.animation,
    required this.from,
    required this.color,
    required this.icon,
    required this.child,
  });
  final Animation<double> animation;
  final Rect from;
  final Color color;
  final IconData icon;
  final Widget child;

  @override
  State<_Grow> createState() => _GrowState();
}

class _GrowState extends State<_Grow> {
  // While it grows the page is drawn from a snapshot: its glass pills would otherwise read the
  // backdrop through the scale, which costs tens of ms a frame on Adreno.
  final _snapshot = SnapshotController();

  @override
  void dispose() {
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fx = OneUIEffectsController.instance;
    // The page stays one child throughout (identity at rest), so it keeps its state.
    final page = SnapshotWidget(controller: _snapshot, mode: SnapshotMode.permissive, child: widget.child);
    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, page) {
        final p = widget.animation.value;
        final moving = !widget.animation.isCompleted;
        _snapshot.allowSnapshotting = moving;
        final size = MediaQuery.sizeOf(context);
        final card = Rect.lerp(widget.from, Offset.zero & size, p)!;
        // The page scales with the card's width, its top in the card's top, cut off below.
        final scale = card.width / size.width;
        final radius = Radius.circular(lerpDouble(widget.from.shortestSide / 2, 40, p)!);
        // The green covers the page at first and is gone by 70% of the way.
        final green = 1 - ((p - .15) / .55).clamp(0.0, 1.0);
        final plus = 1 - (p / .35).clamp(0.0, 1.0);
        return Stack(
          children: [
            Positioned.fill(
              child: !moving
                  ? const SizedBox.shrink()
                  : IgnorePointer(
                      child: fx.isFull
                          ? BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 16 * p, sigmaY: 16 * p),
                              child: ColoredBox(color: Colors.black.withValues(alpha: .3 * p)),
                            )
                          : ColoredBox(color: Colors.black.withValues(alpha: .5 * p)),
                    ),
            ),
            Positioned.fill(
              child: ClipRRect(
                clipper: _CardClip(moving ? RRect.fromRectAndRadius(card, radius) : null),
                clipBehavior: moving ? Clip.antiAlias : Clip.none,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Transform(
                      transform: Matrix4.translationValues(card.left, card.top, 0)..scaleByDouble(scale, scale, 1, 1),
                      child: page,
                    ),
                    if (green > 0)
                      Positioned.fromRect(
                        key: const ValueKey('grow-cover'),
                        rect: card,
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: widget.color.withValues(alpha: green),
                            child: plus > 0
                                ? Opacity(
                                    opacity: plus,
                                    child: Center(child: CallGlyph(widget.icon, size: 42)),
                                  )
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
      child: page,
    );
  }
}

class _CardClip extends CustomClipper<RRect> {
  const _CardClip(this.card);
  final RRect? card;

  @override
  RRect getClip(Size size) => card ?? RRect.fromRectAndRadius(Offset.zero & size, Radius.zero);

  @override
  bool shouldReclip(_CardClip old) => old.card != card;
}
