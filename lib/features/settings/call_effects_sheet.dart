import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../app/layout.dart';
import '../../core/haptics/haptics.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_scroll.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/pick_ring.dart';
import '../../widgets/rise_route.dart';
import '../../widgets/round_header_controls.dart';
import '../../widgets/step_slider.dart';
import '../in_call/call_background.dart';
import '../in_call/call_gradients.dart';
import '../in_call/call_pictures.dart';

/// Effects for [background]: a gradient's pattern and colour, or a photo's blur and style. Every
/// change goes to [onChanged] at once, so the card behind follows. Light in dark mode too, set
/// apart from the dark page as ColorOS's editor sheets are.
Future<void> showCallEffects(
  BuildContext context, {
  required CallBackground background,
  required CallLook Function(CallBackground background) lookOf,
  required ValueChanged<CallBackground> onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  // The card stays as bright as it is while its effects change.
  barrierColor: Colors.transparent,
  constraints: const BoxConstraints(maxWidth: 520),
  // Up quickly, then slowing until it's open.
  sheetAnimationStyle: AnimationStyle(
    curve: kGrow,
    duration: const Duration(milliseconds: 600),
    reverseCurve: kSheetDrop.flipped,
    reverseDuration: const Duration(milliseconds: 260),
  ),
  builder: (sheet) => SettingsDirection.wrap(
    sheet,
    ModalRoute.of(sheet),
    Theme(
      data: OneUITheme.lightTheme,
      child: _EffectsSheet(background: background, lookOf: lookOf, onChanged: onChanged),
    ),
  ),
);

class _EffectsSheet extends StatefulWidget {
  const _EffectsSheet({required this.background, required this.lookOf, required this.onChanged});

  final CallBackground background;
  final CallLook Function(CallBackground) lookOf;
  final ValueChanged<CallBackground> onChanged;

  @override
  State<_EffectsSheet> createState() => _EffectsSheetState();
}

class _EffectsSheetState extends State<_EffectsSheet> {
  late CallBackground _now = widget.background;

  /// The colour in use when the sheet opens, scrolled into view.
  final _picked = GlobalKey();

  /// The photo in each style; null while it loads.
  final _styles = <PhotoStyle, ui.Image>{};

  /// The photo's button colours: the last ones while another blur or style of it loads.
  Map<ButtonTint, Color> _shades = const {};

  void _readShades() {
    final shades = CallPictures.instance.photo(widget.lookOf(_now))?.mood.shades;
    if (shades != null && !identical(shades, _shades)) setState(() => _shades = shades);
  }

  @override
  void initState() {
    super.initState();
    if (_now.kind == BackgroundKind.gradient) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_picked.currentContext case final chosen?) Scrollable.ensureVisible(chosen, alignment: .5);
      });
      return;
    }
    CallPictures.instance.addListener(_readShades);
    _readShades();
    for (final style in PhotoStyle.values) {
      CallPictures.thumbnail(widget.lookOf(_now.copyWith(blur: 0, style: style)), width: 340).then((image) {
        if (image == null) return;
        if (!mounted) return image.dispose();
        setState(() => _styles[style] = image);
      });
    }
  }

  @override
  void dispose() {
    CallPictures.instance.removeListener(_readShades);
    for (final image in _styles.values) {
      image.dispose();
    }
    super.dispose();
  }

  void _set(CallBackground next) {
    if (next == _now) return;
    setState(() => _now = next);
    widget.onChanged(next);
    if (next.kind != BackgroundKind.gradient) _readShades();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, palette = context.palette;
    return DecoratedBox(
      decoration: const ShapeDecoration(
        color: Color(0xFFECEAF1),
        shape: SquircleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(36))),
      ),
      child: ConstrainedBox(
        // Short windows and large text scroll it; the card stays in view above.
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 40,
                  height: 5,
                  decoration: ShapeDecoration(color: palette.controls, shape: const StadiumBorder()),
                ),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(
                  l10n.callBackgroundEffects,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: palette.textPrimary),
                ),
              ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  // Holds still where it all fits, so a pull anywhere takes the sheet down.
                  physics: const HoldStillScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _now.kind == BackgroundKind.gradient ? _gradient(context) : _photo(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _side = EdgeInsets.symmetric(horizontal: 24);

  /// Around a row of choices, whose rings reach out of their pictures: those line up with [_side].
  static const _row = EdgeInsets.symmetric(horizontal: 24 - _Choice.around / 2);

  /// A colour's picture.
  static const _tile = Size(58, 72);

  /// A row of [count] choices all the way across, given their pictures' size.
  Widget _across(int count, List<Widget> Function(Size size) choices) => Padding(
    padding: _row,
    child: LayoutBuilder(
      builder: (context, box) => Row(
        // A long name is drawn smaller: the pictures stay level.
        crossAxisAlignment: CrossAxisAlignment.start,
        children: choices(Size(box.maxWidth / count - _Choice.around, _tile.height)),
      ),
    ),
  );

  Widget _heading(BuildContext context, String text) => Padding(
    padding: _side,
    child: Text(text, style: TextStyle(fontSize: 14, color: context.palette.sectionHeader)),
  );

  List<Widget> _gradient(BuildContext context) {
    final l10n = context.l10n;
    final colours = [
      (CallBackground.auto, l10n.callBackgroundAuto),
      // One picked before the named ones existed stays a choice.
      if (widget.background.colour.startsWith('#')) (widget.background.colour, l10n.colourYours),
      for (final name in CallPalette.named.keys) (name, CallPalette.label(l10n, name)),
    ];
    return [
      Padding(
        padding: _side,
        child: LayoutBuilder(
          builder: (context, box) => DecoratedBox(
            decoration: const ShapeDecoration(color: Color(0xFFD8D5DF), shape: StadiumBorder()),
            child: FilterTabs(
              bare: true,
              labels: [for (final pattern in GradientPattern.values) pattern.label(l10n)],
              index: _now.pattern.index,
              tabWidth: (box.maxWidth - 8) / GradientPattern.values.length,
              thumb: Colors.white,
              onChanged: (i) => _set(_now.copyWith(pattern: GradientPattern.values[i])),
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      _heading(context, l10n.callBackgroundColour),
      const SizedBox(height: 10),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: _row,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (colour, label) in colours)
              _Choice(
                key: colour == widget.background.colour ? _picked : null,
                label: label,
                size: _tile,
                selected: _now.colour == colour,
                onTap: () => _set(_now.copyWith(colour: colour)),
                child: CustomPaint(
                  painter: _GradientThumb(widget.lookOf(_now.copyWith(colour: colour)).gradient),
                  child: colour == CallBackground.auto
                      ? const Center(child: Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 22))
                      : null,
                ),
              ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _photo(BuildContext context) {
    final l10n = context.l10n;
    return [
      _heading(context, l10n.callBackgroundBlur),
      Padding(
        padding: _side,
        child: Semantics(
          label: l10n.callBackgroundBlur,
          child: StepSlider(
            value: _now.blur,
            labels: [for (var step = 0; step < CallPhoto.sigma.length; step++) '$step'],
            target: 48,
            onChanged: (step) => _set(_now.copyWith(blur: step)),
            onChangeEnd: (_) {},
          ),
        ),
      ),
      const SizedBox(height: 12),
      _across(
        PhotoStyle.values.length,
        (size) => [
          for (final (style, label) in [
            (PhotoStyle.original, l10n.photoStyleOriginal),
            (PhotoStyle.glow, l10n.photoStyleGlow),
            (PhotoStyle.mono, l10n.photoStyleMono),
          ])
            _Choice(
              label: label,
              size: size,
              selected: _now.style == style,
              onTap: () => _set(_now.copyWith(style: style)),
              // A little above the middle, where faces are.
              child: RawImage(image: _styles[style], fit: BoxFit.cover, alignment: const Alignment(0, -.2)),
            ),
        ],
      ),
      // Below full call screen effects the buttons are flat and take no colour.
      if (DialerPrefs.instance.callEffects.value == 'full') ...[
        const SizedBox(height: 14),
        _heading(context, l10n.callBackgroundButtonColour),
        const SizedBox(height: 6),
        _across(
          ButtonTint.values.length,
          (size) => [
            for (final tint in ButtonTint.values)
              _Choice(
                label: tint.label(l10n),
                size: size,
                selected: _now.tint == tint,
                onTap: () => _set(_now.copyWith(tint: tint)),
                // As the gradients' colours are.
                child: CustomPaint(
                  painter: _GradientThumb(
                    CallGradient.from(GradientPattern.aurora, [_shades[tint] ?? const Color(0xFF808080)]),
                  ),
                ),
              ),
          ],
        ),
      ],
    ];
  }
}

/// One thumbnail of a strip with its name under it, ringed while [selected].
class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.label,
    required this.size,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  /// How much wider it is than its picture.
  static const around = 2 * PickRing.room + 1;

  final String label;

  /// Its picture's.
  final Size size;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    void tap() {
      Haptics.select();
      onTap();
    }

    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: .5),
          child: Column(
            children: [
              SizedBox.fromSize(
                size: size + const Offset(PickRing.room * 2, PickRing.room * 2),
                child: PickRing.around(
                  selected: selected,
                  radius: 25.5,
                  color: palette.accent,
                  child: ColoredBox(color: const Color(0xFFD8D5DF), child: child),
                ),
              ),
              const SizedBox(height: 2),
              ConstrainedBox(
                // No wider than the ring, or a row of them wouldn't fit.
                constraints: BoxConstraints(maxWidth: size.width + PickRing.room * 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                      color: selected ? palette.textPrimary : palette.sectionHeader,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GradientThumb extends CustomPainter {
  const _GradientThumb(this.gradient);
  final CallGradient gradient;

  @override
  void paint(Canvas canvas, Size size) =>
      paintCover(canvas, CallPictures.instance.gradient(gradient, small: true), Offset.zero & size);

  @override
  bool shouldRepaint(_GradientThumb old) => old.gradient != gradient;
}
