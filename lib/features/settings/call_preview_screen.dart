import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/layout.dart';
import '../../core/crash_reporting.dart';
import '../../core/haptics/haptics.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/call_glass.dart';
import '../../widgets/one_ui_floating_menu.dart';
import '../../widgets/one_ui_toast.dart';
import '../../widgets/pick_ring.dart';
import '../../widgets/rise_route.dart';
import '../../widgets/round_header_controls.dart';
import '../in_call/call_controls.dart';
import '../in_call/call_pictures.dart';
import '../in_call/call_sample.dart';
import 'call_settings_pages.dart' show effectsLabels;

/// The real call screen, full screen, with choices that aren't applied yet. A tap hides or shows
/// the buttons over it. It rings nothing and can't reach a call: see [CallScene].
class CallPreviewScreen extends StatefulWidget {
  const CallPreviewScreen({
    super.key,
    required this.look,
    required this.caller,
    required this.photoFills,
    required this.answerStyle,
    this.onTint,
  });

  final CallLook look;
  final SampleCaller caller;
  final bool photoFills;
  final String answerStyle;

  /// Takes the button colour picked here, over a photo; null where it can't be changed.
  final ValueChanged<ButtonTint>? onTint;

  /// Opens [preview] out of the [card] that shows it small, with corners of [corner].
  static Future<void> open(
    BuildContext context,
    CallPreviewScreen preview, {
    required Rect card,
    required double corner,
  }) {
    reportStep('call_preview');
    return Navigator.of(context).push(
      CardPageRoute<void>(
        settings: const RouteSettings(name: 'call_preview'),
        from: card,
        corner: corner,
        builder: (_) => preview,
      ),
    );
  }

  @override
  State<CallPreviewScreen> createState() => _CallPreviewScreenState();
}

class _CallPreviewScreenState extends State<CallPreviewScreen> {
  late CallLook _look = widget.look;
  bool _onCall = false, _controls = true;

  /// Fully open once: until then nothing moves on it, as on the card it grows from.
  bool _open = false;

  /// Whether its buttons blur what's behind them: not as the page moves, when that takes too long to draw.
  final _blur = ValueNotifier(false);

  /// While the page grows or shrinks the call is one picture of itself.
  final _picture = SnapshotController(allowSnapshotting: true);
  Animation<double>? _route;

  /// The buttons over the call come last and go first.
  CurvedAnimation? _buttons;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (route == null || route == _route) return;
    _route?.removeStatusListener(_moved);
    _buttons?.dispose();
    _route = route..addStatusListener(_moved);
    _buttons = CurvedAnimation(
      parent: route,
      curve: const Interval(.4, .8, curve: Curves.easeOutCubic),
      // At once: the page is half gone before they could slide away.
      reverseCurve: const Threshold(1),
    );
    _moved(route.status);
  }

  void _moved(AnimationStatus status) {
    // Offstage for its first frame, a route says it's open already.
    final open = status == AnimationStatus.completed && !(ModalRoute.of(context)?.offstage ?? false);
    _picture.allowSnapshotting = !open;
    _blur.value = open;
    if (open && !_open) setState(() => _open = true);
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_moved);
    _buttons?.dispose();
    _picture.dispose();
    _blur.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    CallPictures.instance.load(widget.look).then((_) {
      if (!CallPictures.instance.failed(widget.look)) return;
      reportFailure('call_preview', const FormatException('photo'), StackTrace.current);
    });
  }

  final _effectsKey = GlobalKey();

  /// Saved as soon as one is picked: it's the setting for every call, not part of this background.
  Future<void> _chooseEffects() => OneUIFloatingMenu.show(
    // The button's, for the dark theme around it.
    context: _effectsKey.currentContext!,
    anchorKey: _effectsKey,
    width: 250,
    items: [
      for (final MapEntry(key: level, value: label) in effectsLabels(context.l10n).entries)
        OneUIFloatingMenuItem(
          label: label,
          icon: level == DialerPrefs.instance.callEffects.value
              ? Icons.radio_button_checked_rounded
              : Icons.radio_button_unchecked_rounded,
          onTap: () {
            setState(() {
              DialerPrefs.instance.setCallEffects(level);
            });
            OneUIToast.show(context, context.l10n.callEffectsSavedNow);
          },
        ),
    ],
  );

  /// What a low window gives the buttons over the caller, and the colours under the call's own.
  static const _above = 52.0, _under = 36.0;

  /// Whether there's a button colour to pick: on a call, and not over a gradient, in black and white,
  /// with flat buttons, or where the room for it would turn an upright call sideways.
  bool _tints(MediaQueryData media) =>
      _onCall &&
      (media.size.width > media.size.height ||
          media.size.height - media.padding.vertical - _above - _under > media.size.width) &&
      widget.onTint != null &&
      _look.photo != null &&
      _look.style != PhotoStyle.mono &&
      DialerPrefs.instance.callEffects.value == 'full';

  /// One button colour: a ball of it, ringed while it's in use.
  Widget _tintDot(AppLocalizations l10n, ButtonTint tint) {
    final selected = tint == _look.tint;
    void pick() {
      if (selected) return;
      Haptics.select();
      setState(() => _look = _look.withTint(tint));
      widget.onTint!(tint);
    }

    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      label: '${l10n.callBackgroundButtonColour}, ${tint.label(l10n)}',
      onTap: pick,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: pick,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: SizedBox.square(
              dimension: 25 + 2 * PickRing.room,
              child: PickRing.around(
                selected: selected,
                child: TintBall(CallPictures.instance.photo(_look)?.mood.shades[tint]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _call(BuildContext context) {
    final media = MediaQuery.of(context);
    // Where the call screen has no gap above the caller, the buttons need one.
    final wide = media.size.width > media.size.height;
    final low = wide || media.size.height - media.padding.vertical < 700;
    final lowered = media.padding.copyWith(
      top: media.padding.top + (low ? _above : 0),
      // There the call's own buttons leave less under them than the button colours take.
      bottom: media.padding.bottom + (low && !wide && _tints(media) ? _under : 0),
    );
    return MediaQuery(
      data: media.copyWith(padding: lowered, viewPadding: lowered),
      child: ValueListenableBuilder(
        valueListenable: DialerPrefs.instance.callAnimations,
        builder: (context, moves, _) => CallScene(
          look: _look,
          caller: widget.caller,
          photoFills: widget.photoFills,
          answerStyle: widget.answerStyle,
          onCall: _onCall,
          still: !moves || !_open,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final media = MediaQuery.of(context);
    void toggle() => setState(() => _controls = !_controls);
    return Theme(
      data: OneUITheme.darkTheme,
      child: AnnotatedRegion(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          // The call covers all of it, and melts into its card.
          backgroundColor: Colors.transparent,
          // The call screen is left to right in every language; so are the buttons over it.
          body: Directionality(
            textDirection: TextDirection.ltr,
            child: Semantics(
              namesRoute: true,
              scopesRoute: true,
              explicitChildNodes: true,
              label: l10n.callBackgroundPreview,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Semantics(
                    image: true,
                    label: '${widget.caller.name}, ${_onCall ? l10n.previewOnCall : l10n.logIncoming}',
                    onTapHint: l10n.previewControls,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: toggle,
                      child: SnapshotWidget(
                        controller: _picture,
                        painter: (ModalRoute.of(context)! as CardPageRoute<void>).picture,
                        mode: SnapshotMode.permissive,
                        child: DesignWidth.asOnCall(context, Builder(builder: _call)),
                      ),
                    ),
                  ),
                  if (widget.onTint != null && _look.photo != null)
                    // Right under the buttons it colours; sideways, under the caller on the left.
                    Positioned(
                      left: media.padding.left,
                      right: media.size.width > media.size.height ? media.size.width / 2 : media.padding.right,
                      bottom: 0,
                      child: ExcludeSemantics(
                        excluding: !_controls || !_tints(media),
                        child: AnimatedSlide(
                          offset: Offset(0, _controls && _tints(media) ? 0 : 1),
                          duration: media.disableAnimations ? Duration.zero : const Duration(milliseconds: 260),
                          curve: Curves.easeOutCubic,
                          child: SlideTransition(
                            position: (_buttons ?? kAlwaysCompleteAnimation).drive(
                              Tween(begin: const Offset(0, 1), end: Offset.zero),
                            ),
                            child: Padding(
                              padding: EdgeInsets.only(bottom: media.padding.bottom + 8),
                              child: Center(
                                heightFactor: 1,
                                child: ValueListenableBuilder(
                                  valueListenable: _blur,
                                  builder: (context, blur, dots) => CallGlass(radius: 24, blur: blur, child: dots!),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [for (final tint in ButtonTint.values) _tintDot(l10n, tint)],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ExcludeSemantics(
                      excluding: !_controls,
                      // Off the top instead of faded: glass under an opacity can't see what's behind it.
                      child: AnimatedSlide(
                        offset: Offset(0, _controls ? 0 : -1),
                        duration: media.disableAnimations ? Duration.zero : const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        child: SlideTransition(
                          position: (_buttons ?? kAlwaysCompleteAnimation).drive(
                            Tween(begin: const Offset(0, -1), end: Offset.zero),
                          ),
                          child: Stack(
                            children: [
                              // The app's glass is made for a black header: this is as much of one as a bright photo needs.
                              const Positioned.fill(
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Color(0x80000000),
                                          Color(0x73000000),
                                          Color(0x33000000),
                                          Color(0x00000000),
                                        ],
                                        stops: [0, .5, .8, 1],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  media.padding.left + 12,
                                  media.padding.top + 8,
                                  media.padding.right + 12,
                                  28,
                                ),
                                child: HeaderScaled(
                                  child: ValueListenableBuilder(
                                    valueListenable: _blur,
                                    builder: (context, blur, _) => Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        RoundIconButton(
                                          icon: Icons.close_rounded,
                                          blur: blur,
                                          tooltip: l10n.previewClose,
                                          onTap: () => Navigator.of(context).maybePop(),
                                        ),
                                        Flexible(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 8),
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: FilterTabs(
                                                labels: [l10n.logIncoming, l10n.previewOnCall],
                                                index: _onCall ? 1 : 0,
                                                blur: blur,
                                                onChanged: (i) => setState(() => _onCall = i == 1),
                                              ),
                                            ),
                                          ),
                                        ),
                                        KeyedSubtree(
                                          key: _effectsKey,
                                          child: RoundIconButton(
                                            icon: Icons.blur_on_rounded,
                                            blur: blur,
                                            tooltip: l10n.callScreenEffects,
                                            onTap: _chooseEffects,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
