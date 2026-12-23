
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/layout.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../core/telecom/call_info.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/letter_avatar.dart';
import 'call_backdrop.dart';
import 'call_controls.dart';
import 'call_gradients.dart';
import 'call_pictures.dart';
import 'in_call_screen.dart';

/// Whose call a [CallScene] shows.
@immutable
class SampleCaller {
  const SampleCaller({required this.name, this.number, this.place, this.photo});

  /// The made-up one, for what every call will look like.
  SampleCaller.madeUp(AppLocalizations l10n, this.photo)
    : name = l10n.sampleCallerName,
      number = '0300 1234567',
      place = l10n.sampleCallerPlace;

  final String name;
  final String? number, place;
  final Uint8List? photo;

  /// What tints Auto without a photo, as `backdropSeed` finds for a real call.
  String? get seed => LetterAvatar.initials(name).isEmpty ? null : name;
}

/// Above a made-up call: what the call screen's widgets otherwise read from the caller's contact
/// and the saved settings. Nothing under it may reach a real call (`test/call_background_screen_test.dart`).
class CallSample extends InheritedWidget {
  const CallSample({
    super.key,
    required this.photo,
    required this.answerStyle,
    this.framed,
    this.link,
    required super.child,
  });

  /// The caller's small photo, unless it fills the screen.
  final Uint8List? photo;

  /// `one` or `two` buttons, saved or not.
  final String answerStyle;

  /// While true, the editor's thin frame is around the caller's lines: decoration, it does nothing.
  final ValueListenable<bool>? framed;

  /// Follows the caller's lines, for what the editor puts under them.
  final LayerLink? link;

  static CallSample? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<CallSample>();

  @override
  bool updateShouldNotify(CallSample old) =>
      old.photo != photo || old.answerStyle != answerStyle || old.framed != framed || old.link != link;
}

/// The real call screen's background, caller and controls for a call that isn't one: it can't be
/// touched, and makes no sound.
class CallScene extends StatefulWidget {
  const CallScene({
    super.key,
    required this.look,
    required this.caller,
    required this.answerStyle,
    this.photoFills = false,
    this.onCall = false,
    this.still = false,
    this.framed,
    this.link,
    this.empty = const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF1B1B1D), Color(0xFF1D1D1F), Color(0xFF000000)],
        stops: [0, .35, .85],
      ),
    ),
  });

  /// Null draws [empty] instead: a plain dark screen, for no photo picked yet.
  final CallLook? look;
  final Decoration empty;
  final SampleCaller caller;
  final String answerStyle;

  /// The caller's own photo is the background, sharp.
  final bool photoFills;

  /// Answered, else ringing.
  final bool onCall;

  /// Nothing moves, for the small cards.
  final bool still;
  final ValueListenable<bool>? framed;
  final LayerLink? link;

  @override
  State<CallScene> createState() => _CallSceneState();
}

class _CallSceneState extends State<CallScene> {
  final _keypad = ValueNotifier<double>(0);
  DateTime? _since;

  @override
  void initState() {
    super.initState();
    if (widget.onCall) _since = DateTime.now();
  }

  @override
  void didUpdateWidget(CallScene old) {
    super.didUpdateWidget(old);
    if (old.onCall != widget.onCall) _since = widget.onCall ? DateTime.now() : null;
  }

  @override
  void dispose() {
    _keypad.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final caller = widget.caller;
    final call = CallInfo(
      id: 'sample',
      state: widget.onCall ? CallState.active : CallState.ringing,
      name: caller.name,
      number: caller.number,
      formattedNumber: caller.number,
      location: caller.place,
      connectTime: _since,
      canHold: true,
    );
    final session = SafeArea(
      child: CallSession(
        snapshot: CallSnapshot(calls: [call]),
        call: call,
        sims: const [],
        keypadBlur: _keypad,
      ),
    );
    final media = MediaQuery.of(context);
    return IgnorePointer(
      child: ExcludeFocus(
        child: ExcludeSemantics(
          child: MediaQuery(
            data: media.copyWith(disableAnimations: widget.still || media.disableAnimations),
            // The call screen is left to right in every language, and always dark.
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Theme(
                data: OneUITheme.darkTheme,
                child: Material(
                  type: MaterialType.transparency,
                  child: CallEffects(
                    child: CallSample(
                      photo: widget.photoFills ? null : caller.photo,
                      answerStyle: widget.answerStyle,
                      framed: widget.framed,
                      link: widget.link,
                      child: switch (widget.look) {
                        final look? => CallBackdrop(look: look, connected: widget.onCall, dim: _keypad, child: session),
                        null => DecoratedBox(decoration: widget.empty, child: session),
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [CallSample.framed]'s thin frame with an arc at its lower corner.
class CallerFrame extends CustomPainter {
  const CallerFrame(this.shown) : super(repaint: shown);
  final ValueListenable<bool> shown;

  @override
  void paint(Canvas canvas, Size size) {
    if (!shown.value) return;
    final frame = RRect.fromRectAndRadius(
      Rect.fromLTRB(-9, -12, size.width + 9, size.height + 12),
      const Radius.circular(26),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x99FFFFFF);
    canvas.drawRRect(frame, line);
    canvas.drawArc(
      Rect.fromCircle(center: Offset(frame.right - 26, frame.bottom - 26), radius: 31),
      .25,
      1.07,
      false,
      line
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(CallerFrame old) => old.shown != shown;
}

/// A whole call screen drawn small: [child] is laid out as on this phone held upright, then shrunk
/// to this widget, which has that screen's shape ([screenOf]).
class CallMiniature extends StatelessWidget {
  const CallMiniature({super.key, required this.child});

  final Widget child;

  /// The phone's own screen, upright, in design dp: a split window shows calls full screen all the same.
  static Size screenOf(BuildContext context) {
    final view = View.of(context);
    final (pixels, ratio) = view.display.size.isEmpty
        ? (view.physicalSize, view.devicePixelRatio)
        : (view.display.size, view.display.devicePixelRatio);
    final screen = Size(pixels.shortestSide, pixels.longestSide) / ratio;
    // No screen at all (a window still opening): the design's own.
    if (screen.isEmpty) return CallGradient.size;
    return screen / DesignWidth.scaleOf(screen, DialerPrefs.instance.displaySize.value);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final upright = media.size.height > media.size.width;
    final size = screenOf(context);
    final padding = EdgeInsets.only(top: upright ? media.padding.top : 32, bottom: upright ? media.padding.bottom : 16);
    return RepaintBoundary(
      child: FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery(
            data: media.copyWith(size: size, padding: padding, viewPadding: padding, viewInsets: EdgeInsets.zero),
            child: child,
          ),
        ),
      ),
    );
  }
}
