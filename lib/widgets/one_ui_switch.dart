import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../theme/one_ui_theme.dart';
import '../core/haptics/haptics.dart';
import 'round_header_controls.dart' show FilterTabs;

/// The app's toggle: a 40×23 pill with a 17 dp white thumb that moves like the All | Missed
/// thumb ([FilterTabs.thumbAt]): its leading edge sets off first, it stretches toward the end,
/// squashes a little and lands as its trailing edge catches up. Tap it (or its row) or drag the
/// thumb across to flip it.
class OneUISwitch extends StatefulWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final Color? activeTrackColor;

  /// Defaults to a dark slate on dark pages and ColorOS's light grey on light ones.
  final Color? inactiveTrackColor;

  const OneUISwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeTrackColor,
    this.inactiveTrackColor,
  });

  @override
  State<OneUISwitch> createState() => _OneUISwitchState();
}

class _OneUISwitchState extends State<OneUISwitch> with SingleTickerProviderStateMixin {
  static const double _width = 40, _height = 23, _inset = 3, _thumb = 17;

  /// The thumb's two places, off and on, are the two "tabs" it moves between, each a thumb wide.
  late int _to = widget.value ? 1 : 0;
  late final _move = AnimationController(vsync: this, duration: FilterTabs.thumbMove, value: 1);

  /// The thumb's edges, in thumb widths, where the current move began.
  late double _fromLeft = _to.toDouble(), _fromRight = _to + 1.0;

  /// Where the finger has dragged the thumb's left edge, while it does.
  double? _dragged;

  (double, double, double) get _edges {
    if (_dragged case final left?) return (left, left + 1, 0);
    return FilterTabs.thumbAt(_fromLeft, _fromRight, _to, _move.value);
  }

  /// Starts a move to [on] from wherever the thumb is now (mid-move or mid-drag too).
  void _moveTo(bool on) {
    final (left, right, _) = _edges;
    _dragged = null;
    _fromLeft = left;
    _fromRight = right;
    _to = on ? 1 : 0;
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() => _move.value = 1);
    } else {
      _move.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(OneUISwitch old) {
    super.didUpdateWidget(old);
    // shortcut: a parent that turns a drag down without rebuilding leaves the thumb at the wrong
    // end until its next rebuild; every caller today rebuilds on change.
    if ((widget.value ? 1 : 0) != _to) _moveTo(widget.value);
  }

  void _flip(bool on) {
    if (on == widget.value) return;
    Haptics.select();
    widget.onChanged(on);
  }

  void _dragUpdate(DragUpdateDetails d) {
    final (left, _, _) = _edges;
    _move.stop();
    setState(() => _dragged = (left + d.primaryDelta! / _thumb).clamp(0.0, 1.0));
  }

  void _dragEnd(DragEndDetails d) {
    final v = (d.primaryVelocity ?? 0) / _thumb;
    final left = _dragged ?? _to.toDouble();
    // A flick goes where it was thrown; otherwise to the nearer end.
    final on = v.abs() > 10 ? v > 0 : left > .5;
    _moveTo(on);
    _flip(on);
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final off = widget.inactiveTrackColor ?? context.palette.controls;
    final on = widget.activeTrackColor ?? context.palette.accent;
    // Its state joins the row it sits in, which flips it when tapped: screen readers then hear one
    // item, the row's title and "switch, on", not the title and an unnamed switch.
    return Semantics(
      toggled: widget.value,
      child: GestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        // From the touch-down point: the drag slop is as long as the thumb's whole travel.
        dragStartBehavior: DragStartBehavior.down,
        onTap: () => _flip(!widget.value),
        onHorizontalDragUpdate: _dragUpdate,
        onHorizontalDragEnd: _dragEnd,
        onHorizontalDragCancel: () => _moveTo(widget.value),
        child: AnimatedBuilder(
          animation: _move,
          builder: (context, _) {
            final (left, right, squash) = _edges;
            final inset = _thumb * squash / 2;
            return SizedBox(
              width: _width,
              height: _height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_height / 2),
                  color: Color.lerp(off, on, ((left + right - 1) / 2).clamp(0.0, 1.0)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(_inset),
                  child: Stack(
                    children: [
                      Positioned(
                        left: left * _thumb,
                        width: (right - left) * _thumb,
                        top: inset,
                        bottom: inset,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(_thumb / 2),
                            color: Colors.white,
                            boxShadow: const [
                              BoxShadow(color: Color(0x33000000), blurRadius: 2.5, offset: Offset(0, 1)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
