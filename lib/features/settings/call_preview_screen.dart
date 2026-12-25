import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/layout.dart';
import '../../core/crash_reporting.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/one_ui_floating_menu.dart';
import '../../widgets/one_ui_toast.dart';
import '../../widgets/rise_route.dart';
import '../../widgets/round_header_controls.dart';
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

  final _effectsKey = GlobalKey(), _tintKey = GlobalKey();

  /// A menu out of the button with [key]: one of [labels], [now] being the one in use.
  Future<void> _choose<T>(GlobalKey key, Map<T, String> labels, T now, ValueChanged<T> onPicked) =>
      OneUIFloatingMenu.show(
        // The button's, for the dark theme around it.
        context: key.currentContext!,
        anchorKey: key,
        width: 250,
        items: [
          for (final MapEntry(key: value, value: label) in labels.entries)
            OneUIFloatingMenuItem(
              label: label,
              icon: value == now ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
              onTap: () => onPicked(value),
            ),
        ],
      );

  /// Saved as soon as one is picked: it's the setting for every call, not part of this background.
  void _chooseEffects() =>
      _choose(_effectsKey, effectsLabels(context.l10n), DialerPrefs.instance.callEffects.value, (level) {
        DialerPrefs.instance.setCallEffects(level);
        OneUIToast.show(context, context.l10n.callEffectsSavedNow);
      });

  /// Whether another button colour would show: not on a gradient, in black and white, or flat.
  bool get _tints =>
      widget.onTint != null &&
      _look.photo != null &&
      _look.style != PhotoStyle.mono &&
      DialerPrefs.instance.callEffects.value == 'full';

  void _chooseTint() {
    // The buttons it colours are only there on a call.
    setState(() => _onCall = true);
    _choose(_tintKey, {for (final tint in ButtonTint.values) tint: tint.label(context.l10n)}, _look.tint, (tint) {
      setState(() => _look = _look.withTint(tint));
      widget.onTint!(tint);
    });
  }

  Widget _call(BuildContext context) {
    final media = MediaQuery.of(context);
    // Where the call screen has no gap above the caller, the buttons need one.
    final low = media.size.height - media.padding.vertical < 700 || media.size.width > media.size.height;
    final lowered = media.padding.copyWith(top: media.padding.top + (low ? 52 : 0));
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
                                  child: ListenableBuilder(
                                    listenable: Listenable.merge([_blur, DialerPrefs.instance.callEffects]),
                                    builder: (context, _) => Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        RoundIconButton(
                                          icon: Icons.close_rounded,
                                          blur: _blur.value,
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
                                                blur: _blur.value,
                                                onChanged: (i) => setState(() => _onCall = i == 1),
                                              ),
                                            ),
                                          ),
                                        ),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          spacing: 8,
                                          children: [
                                            if (_tints)
                                              KeyedSubtree(
                                                key: _tintKey,
                                                child: RoundIconButton(
                                                  icon: Icons.palette_rounded,
                                                  blur: _blur.value,
                                                  tooltip: l10n.callBackgroundButtonColour,
                                                  onTap: _chooseTint,
                                                ),
                                              ),
                                            KeyedSubtree(
                                              key: _effectsKey,
                                              child: RoundIconButton(
                                                icon: Icons.blur_on_rounded,
                                                blur: _blur.value,
                                                tooltip: l10n.callScreenEffects,
                                                onTap: _chooseEffects,
                                              ),
                                            ),
                                          ],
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
