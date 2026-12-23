import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../core/haptics/haptics.dart';
import '../theme/one_ui_theme.dart';
import 'round_header_controls.dart' show FilterTabs;

/// ColorOS 17's stepped slider: a thick bar filled in green up to a white knob, with a dot at
/// every other step. It swells while held; the knob follows the finger, ticks at each step it
/// reaches, and moves between steps like the All | Missed thumb ([FilterTabs.thumbAt]). One step
/// per [labels] entry; [labels] also name the steps for screen readers.
class StepSlider extends StatefulWidget {
  const StepSlider({
    super.key,
    required this.value,
    required this.labels,
    required this.onChanged,
    required this.onChangeEnd,
    this.accent,
    this.target = _StepSliderState._held,
  });

  /// The filled part, instead of the theme's accent.
  final Color? accent;

  /// How tall the touch area is around the bar.
  final double target;

  final int value;
  final List<String> labels;

  /// Each step the knob reaches, as it reaches it.
  final ValueChanged<int> onChanged;

  /// The step it lands on, once the finger lifts.
  final ValueChanged<int> onChangeEnd;

  @override
  State<StepSlider> createState() => _StepSliderState();
}

class _StepSliderState extends State<StepSlider> with TickerProviderStateMixin {
  static const double _rest = 24, _held = 30, _inset = 3;

  int get _last => widget.labels.length - 1;

  /// The step the knob is heading to, and the one last reported through onChanged.
  late int _to = widget.value, _shown = widget.value;
  late final _move = AnimationController(vsync: this, duration: FilterTabs.thumbMove, value: 1);
  late final _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 120));

  /// Where the current move began: the knob as a thumb one step wide, its edges in steps.
  late double _fromLeft = _to.toDouble(), _fromRight = _to + 1.0;

  /// The knob's place in steps while a finger drags it.
  double? _dragged;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  /// The knob's edges in steps (one step wide at rest) and how much it's squashed.
  (double, double, double) get _knob {
    if (_dragged case final at?) return (at, at + 1, 0);
    return FilterTabs.thumbAt(_fromLeft, _fromRight, _to, _move.value);
  }

  void _moveTo(int step) {
    final (left, right, _) = _knob;
    _dragged = null;
    _fromLeft = left;
    _fromRight = right;
    _to = step;
    if (_still) {
      setState(() => _move.value = 1);
    } else {
      _move.forward(from: 0);
    }
  }

  void _hold(bool down) {
    if (_still) {
      _press.value = down ? 1 : 0;
    } else if (down) {
      _press.forward();
    } else {
      _press.reverse();
    }
  }

  void _report(int step) {
    if (step == _shown) return;
    _shown = step;
    Haptics.select();
    widget.onChanged(step);
  }

  /// The step under [x], unrounded, on a bar [width] wide.
  double _stepAt(double x, double width) {
    final knob = _rest - 2 * _inset;
    return ((x - _inset - knob / 2) / _spacing(width)).clamp(0.0, _last.toDouble());
  }

  double _spacing(double width) => (width - 2 * _inset - (_rest - 2 * _inset)) / _last;

  void _drag(double x, double width) {
    final at = _stepAt(x, width);
    _move.stop();
    setState(() => _dragged = at);
    _report(at.round());
  }

  void _land(int step) {
    _hold(false);
    _report(step);
    _moveTo(step);
    widget.onChangeEnd(step);
  }

  void _step(int by) {
    final step = (_to + by).clamp(0, _last);
    if (step == _to) return;
    _report(step);
    _moveTo(step);
    widget.onChangeEnd(step);
  }

  @override
  void didUpdateWidget(StepSlider old) {
    super.didUpdateWidget(old);
    if (_dragged == null && widget.value != _to) {
      _shown = widget.value;
      _moveTo(widget.value);
    }
  }

  @override
  void dispose() {
    _move.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    final palette = context.palette;
    return Semantics(
      slider: true,
      value: labels[_to],
      increasedValue: labels[(_to + 1).clamp(0, _last)],
      decreasedValue: labels[(_to - 1).clamp(0, _last)],
      onIncrease: _to < _last ? () => _step(1) : null,
      onDecrease: _to > 0 ? () => _step(-1) : null,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            // From the touch-down point, so the knob doesn't wait out the drag slop.
            dragStartBehavior: DragStartBehavior.down,
            onTapDown: (_) => _hold(true),
            onTapUp: (d) => _land(_stepAt(d.localPosition.dx, width).round()),
            onTapCancel: () => _hold(false),
            onHorizontalDragStart: (d) {
              _hold(true);
              _drag(d.localPosition.dx, width);
            },
            onHorizontalDragUpdate: (d) => _drag(d.localPosition.dx, width),
            onHorizontalDragEnd: (_) => _land(_dragged?.round() ?? _to),
            // Also called when a tap wins the touch: only a drag that had begun lands.
            onHorizontalDragCancel: () {
              if (_dragged case final at?) _land(at.round());
            },
            child: SizedBox(
              height: widget.target,
              child: AnimatedBuilder(
                animation: Listenable.merge([_move, _press]),
                builder: (context, _) => CustomPaint(
                  size: Size(width, widget.target),
                  painter: _StepSliderPainter(
                    knob: _knob,
                    steps: labels.length,
                    height: _rest + (_held - _rest) * Curves.easeOut.transform(_press.value),
                    track: palette.controls,
                    fill: widget.accent ?? palette.accent,
                    dot: palette.textSecondary.withValues(alpha: .5),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StepSliderPainter extends CustomPainter {
  _StepSliderPainter({
    required this.knob,
    required this.steps,
    required this.height,
    required this.track,
    required this.fill,
    required this.dot,
  });

  final (double, double, double) knob;
  final int steps;
  final double height;
  final Color track, fill, dot;

  static const double _inset = _StepSliderState._inset;

  @override
  void paint(Canvas canvas, Size size) {
    final top = (size.height - height) / 2;
    final bar = RRect.fromLTRBR(0, top, size.width, top + height, Radius.circular(height / 2));
    canvas.drawRRect(bar, Paint()..color = track);

    // The knob keeps the same inset from the bar's ends as the bar swells.
    final diameter = height - 2 * _inset;
    final spacing = (size.width - 2 * _inset - diameter) / (steps - 1);
    double xOf(double step) => _inset + diameter / 2 + step * spacing;

    final (left, right, squash) = knob;
    final centre = xOf((left + right - 1) / 2);
    final knobWidth = diameter + (right - left - 1) * spacing;
    final knobHeight = diameter * (1 - squash);
    final fillRight = (centre + knobWidth / 2 + _inset).clamp(height, size.width);

    canvas.save();
    canvas.clipRRect(bar);
    canvas.drawRRect(
      RRect.fromLTRBR(0, top, fillRight, top + height, Radius.circular(height / 2)),
      Paint()..color = fill,
    );
    for (var i = 0; i < steps; i++) {
      final x = xOf(i.toDouble());
      if ((x - centre).abs() < knobWidth / 2) continue;
      canvas.drawCircle(Offset(x, size.height / 2), 2, Paint()..color = x < fillRight ? const Color(0x99FFFFFF) : dot);
    }
    canvas.restore();

    final knobRect = RRect.fromLTRBR(
      centre - knobWidth / 2,
      size.height / 2 - knobHeight / 2,
      centre + knobWidth / 2,
      size.height / 2 + knobHeight / 2,
      Radius.circular(knobHeight / 2),
    );
    canvas.drawRRect(
      knobRect.shift(const Offset(0, 1)),
      Paint()
        ..color = const Color(0x33000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.25),
    );
    canvas.drawRRect(knobRect, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_StepSliderPainter old) =>
      old.knob != knob ||
      old.steps != steps ||
      old.height != height ||
      old.track != track ||
      old.fill != fill ||
      old.dot != dot;
}
