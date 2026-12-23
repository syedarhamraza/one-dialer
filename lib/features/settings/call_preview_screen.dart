import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/layout.dart';
import '../../core/crash_reporting.dart';
import '../../core/haptics/haptics.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_scroll.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/editor_chrome.dart';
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
  });

  final CallLook look;
  final SampleCaller caller;
  final bool photoFills;
  final String answerStyle;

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
  bool _onCall = false, _controls = true;

  /// Fully open once: until then nothing moves on it, as on the card it grows from.
  bool _open = false;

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
      curve: const Interval(.4, .8, curve: Curves.easeOut),
      reverseCurve: const Interval(.8, 1),
    );
    _moved(route.status);
  }

  void _moved(AnimationStatus status) {
    // Offstage for its first frame, a route says it's open already.
    final open = status == AnimationStatus.completed && !(ModalRoute.of(context)?.offstage ?? false);
    _picture.allowSnapshotting = !open;
    if (open && !_open) setState(() => _open = true);
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_moved);
    _buttons?.dispose();
    _picture.dispose();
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

  /// ✕ and the preview's other buttons, dark over any background.
  static const _glass = Color(0xB3161618);

  Widget _round(Widget icon, String label, VoidCallback onTap) => IconButton(
    tooltip: label,
    onPressed: onTap,
    style: IconButton.styleFrom(
      backgroundColor: _glass,
      foregroundColor: Colors.white,
      fixedSize: const Size.square(48),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: icon,
  );

  Future<void> _chooseEffects() {
    final top = MediaQuery.paddingOf(context).top + 64, right = MediaQuery.paddingOf(context).right + 12;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: context.l10n.dismiss,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          alignment: Alignment.topRight,
          scale: Tween(begin: .85, end: 1.0).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
      pageBuilder: (_, _, _) => Theme(
        data: OneUITheme.darkTheme,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, top, right, 12),
            child: const Align(alignment: Alignment.topRight, child: _EffectsMenu()),
          ),
        ),
      ),
    );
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
          look: widget.look,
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
                    top: media.padding.top + 8,
                    left: media.padding.left + 12,
                    right: media.padding.right + 12,
                    child: IgnorePointer(
                      ignoring: !_controls,
                      child: AnimatedOpacity(
                        opacity: _controls ? 1 : 0,
                        duration: media.disableAnimations ? Duration.zero : const Duration(milliseconds: 220),
                        child: FadeTransition(
                          opacity: _buttons ?? kAlwaysCompleteAnimation,
                          child: HeaderScaled(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _round(
                                  const Icon(Icons.close_rounded, size: 26),
                                  l10n.previewClose,
                                  () => Navigator.of(context).maybePop(),
                                ),
                                Flexible(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: DecoratedBox(
                                        decoration: const ShapeDecoration(color: _glass, shape: StadiumBorder()),
                                        child: FilterTabs(
                                          bare: true,
                                          labels: [l10n.logIncoming, l10n.previewOnCall],
                                          index: _onCall ? 1 : 0,
                                          tabWidth: 108,
                                          thumb: const Color(0xFFF2F2F4),
                                          onThumb: Colors.black,
                                          onChanged: (i) => setState(() => _onCall = i == 1),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                _round(const EffectsGlyph(), l10n.callScreenEffects, _chooseEffects),
                              ],
                            ),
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

/// Call screen effects, saved as soon as one is picked: it's the setting for every call.
class _EffectsMenu extends StatelessWidget {
  const _EffectsMenu();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, palette = context.palette;
    final notes = {'full': l10n.effectsFullNote, 'reduced': l10n.effectsReducedNote, 'off': l10n.effectsOffNote};
    Widget lines(String title, String note) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: palette.textPrimary),
        ),
        const SizedBox(height: 2),
        Text(note, style: TextStyle(fontSize: 13, color: palette.sectionHeader)),
      ],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 264),
      child: Material(
        color: const Color(0xF51F1E22),
        shape: const SquircleBorder(borderRadius: BorderRadius.all(Radius.circular(28))),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          physics: const HoldStillScrollPhysics(),
          padding: const EdgeInsets.all(8),
          child: ValueListenableBuilder(
            valueListenable: DialerPrefs.instance.callEffects,
            builder: (context, level, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  child: lines(l10n.callScreenEffects, l10n.callEffectsSavedNow),
                ),
                for (final MapEntry(key: value, value: label) in effectsLabels(l10n).entries)
                  Semantics(
                    inMutuallyExclusiveGroup: true,
                    selected: value == level,
                    child: InkWell(
                      customBorder: const SquircleBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
                      onTap: () {
                        Haptics.select();
                        DialerPrefs.instance.setCallEffects(value);
                      },
                      child: Ink(
                        decoration: ShapeDecoration(
                          color: value == level ? const Color(0x24FFFFFF) : Colors.transparent,
                          shape: const SquircleBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(
                          children: [
                            Expanded(child: lines(label, notes[value]!)),
                            Icon(
                              Icons.check_rounded,
                              size: 20,
                              color: value == level ? const Color(0xFF6EA0FF) : Colors.transparent,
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
    );
  }
}
