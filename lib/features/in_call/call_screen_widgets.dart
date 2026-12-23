import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/contacts/contacts_repository.dart';
import '../../core/contacts/shown_number.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../../core/telecom/call_info.dart';
import '../../core/telecom/telecom_bridge.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/letter_avatar.dart';
import '../../widgets/sim_badge.dart';
import 'call_controls.dart';
import '../../l10n/l10n.dart';
import '../../widgets/call_glyph.dart';
import '../../widgets/call_marks.dart';
import 'call_background.dart';
import 'call_sample.dart';

/// Started by `inCallMain`, long before the call screen first draws (only once its activity
/// shows): loads contacts and fetches each caller's photo as calls arrive, so [CallHeader] lays
/// out the name and photo together.
abstract final class CallerLookup {
  /// The latest call state, for the screen to start from: it subscribes later, and the broadcast
  /// stream doesn't replay what this listener already got.
  static CallSnapshot? latest;

  /// The phone had no calls left: the next call forgets the last callers first.
  static bool _idle = false;

  static void start() {
    // Read now, not when the first call shows: the engine starts as a call arrives.
    CallBackgrounds.instance.load('all');
    TelecomBridge.instance.callState.listen(onCallState, onError: (Object _) {});
    ContactsRepository.instance.contacts.addListener(_prefetch);
  }

  // Only the callers, never the whole contact list: reading it (seconds on big lists) competed
  // with the ringing screen. A failed lookup just shows the number.
  static void _prefetch() {
    final repo = ContactsRepository.instance;
    final backgrounds = CallBackgrounds.instance;
    for (final call in latest?.calls ?? const <CallInfo>[]) {
      backgrounds.prepare(call, backdropSeed(call));
      if (call.isPrivate || call.isConference) continue;
      repo.lookUp(call.number ?? ''); // once per number; its answer calls prefetch again
      if (repo.contactFor(call.number ?? '') case final contact?) {
        // A contact Android found only after the call was asked for ([CallBackgrounds.prepare]).
        repo.thumbnail(contact.id);
        // The header loads the full photo anyway; the backdrop shares it.
        backgrounds.load(contact.id);
        backgrounds.loadPhoto(contact.id);
        backgrounds.loadTones(contact.id);
      }
    }
  }

  /// With no call left and the call screen out of sight, this engine waits for the next one without
  /// its pictures.
  static void rest() {
    final binding = WidgetsBinding.instance;
    final seen = switch (binding.lifecycleState) {
      AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    if (seen || (latest?.calls.isNotEmpty ?? false)) return;
    CallBackgrounds.instance.forget();
    PaintingBinding.instance.imageCache.clear();
    // Hidden, no frame would come by itself, and the last one drawn holds on to them.
    binding.scheduleForcedFrame();
  }

  @visibleForTesting
  static void onCallState(CallSnapshot s) {
    latest = s;
    if (s.calls.isEmpty) {
      // Not yet: "Call ended" still shows this caller until the screen closes, and forgetting them
      // here dropped their photo and centred the name for its last moment.
      _idle = true;
      rest(); // the call was left in the background, or never shown
    } else if (_idle) {
      _idle = false;
      ContactsRepository.instance
        ..forgetCallers()
        ..forgetPhotos();
      // Read afresh, so a background changed in the app shows on this very call.
      CallBackgrounds.instance.newCall();
    }
    _prefetch();
  }
}

String callerName(AppLocalizations l10n, CallInfo call) {
  if (call.isConference) return l10n.conferenceCall;
  if (call.isPrivate) return l10n.privateNumber;
  final number = call.number ?? '';
  return ContactsRepository.instance.nameFor(number) ??
      ((call.name?.trim().isNotEmpty ?? false)
          ? call.name!.trim()
          : (number.isEmpty ? l10n.unknown : shownNumber(number, call.formattedNumber)));
}

/// The caller's name when there is one worth tinting by; null for private, conference and bare numbers.
String? backdropSeed(CallInfo call) {
  if (call.isPrivate || call.isConference) return null;
  final name = callerName(
    lookupAppLocalizations(const Locale('en')),
    call,
  ); // English: the tint stays the same in every language
  return LetterAvatar.initials(name).isEmpty ? null : name;
}

/// The caller header's soft shadow, so its lines read over a picture background.
const callTextShadows = [Shadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 1))];

class CallHeader extends StatelessWidget {
  const CallHeader({
    super.key,
    required this.call,
    required this.sims,
    required this.compact,
    this.keypadOpen = false,
    this.recording = false,
  });
  final CallInfo call;

  /// The companion recorder is recording this call: a red dot by the timer.
  final bool recording;
  final List<SimCard> sims;
  final bool compact;

  /// As on ColorOS 17, the dial pad fades the caller out in place and a small centred timer in.
  final bool keypadOpen;

  @override
  Widget build(BuildContext context) {
    if (CallSample.of(context) case final sample?) {
      return _header(context, null, sample.photo);
    }
    final number = call.number ?? '';
    final contact = call.isPrivate || call.isConference ? null : ContactsRepository.instance.contactFor(number);
    if (contact == null) return _header(context, null, null);
    // Only the caller's photo, one row: reading every contact's photo froze the call screen.
    final repo = ContactsRepository.instance;
    return ListenableBuilder(
      listenable: CallBackgrounds.instance,
      // With the photo filling the screen, ColorOS drops the small one and centres the lines.
      builder: (context, _) => CallBackgrounds.instance.callerPhotoFills(contact.id)
          ? _header(context, contact, null)
          : FutureBuilder(
              future: repo.thumbnail(contact.id),
              initialData: repo.cachedThumbnail(contact.id),
              builder: (context, thumb) => _header(context, contact, thumb.data),
            ),
    );
  }

  Widget _header(BuildContext context, DialerContact? contact, Uint8List? photo) {
    final sample = CallSample.of(context);
    final name = sample != null ? call.name! : callerName(context.l10n, call);
    final number = call.number ?? '';
    final numberLine = shownNumber(number, call.formattedNumber);
    final sim = sims.where((s) => s.id == call.simId).firstOrNull;
    // Stacked (Settings › Caller photo): a big round photo, the name, then the status, all centred.
    final stacked = photo != null && DialerPrefs.instance.callerLayout.value == 'stacked';
    final side = photo != null && !stacked;
    // ColorOS 17: a contact with a photo gets name, number and status on the left and the photo in
    // a circle on the right; everyone else gets them centred with no circle.
    final line = AlignmentDirectional(side ? -1 : 0, -1);
    final textAlign = side ? TextAlign.start : TextAlign.center;
    // ColorOS puts the number and the city on lines of their own.
    final subtitles = [
      if (name != numberLine &&
          numberLine.isNotEmpty &&
          !call.isPrivate &&
          !call.isConference &&
          !(contact != null && DialerPrefs.instance.hideContactNumbers.value))
        numberLine,
      if (DialerPrefs.instance.callDetails.value) ?call.location,
    ];
    // All white, like the name: size alone steps them down.
    // The number a step above the city, its digit groups lined up.
    final numberStyle = TextStyle(
      fontSize: 17,
      letterSpacing: .2,
      color: Colors.white,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final locationStyle = TextStyle(fontSize: 15, letterSpacing: .2, color: Colors.white);
    final ended = call.state == CallState.disconnected || call.state == CallState.disconnecting;
    // Just the photo, as on ColorOS: no ring and no ripple.
    Widget avatar(double size) => contact == null
        ? LetterAvatar(name: name, photo: photo, size: size)
        : FutureBuilder(
            future: ContactsRepository.instance.fullPhoto(contact.id),
            builder: (context, full) => LetterAvatar(name: name, photo: full.data ?? photo, size: size),
          );
    final nameText = Align(
      alignment: line,
      child: Text(
        name,
        textAlign: textAlign,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: compact ? 28 : 36,
          height: 1.1,
          // Display type set tight, as big type should be (default tracking read blunt).
          letterSpacing: compact ? -.6 : -.8,
          // Semibold, not bold: vivo's system font draws 700 very heavy.
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
    final subtitleLines = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, subtitle) in subtitles.indexed) ...[
          SizedBox(height: i == 0 ? 6 : 2),
          Align(
            alignment: line,
            child: Text(
              subtitle,
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtitle == call.location ? locationStyle : numberStyle,
            ),
          ),
        ],
      ],
    );
    Widget statusAt(AlignmentGeometry alignment) => CallStatus(
      call: call,
      recording: recording,
      sim: sims.length > 1 ? sim : null,
      simSlot: sim == null ? 0 : sims.indexOf(sim) + 1,
      alignment: alignment,
    );
    final status = statusAt(line);
    final Widget body;
    if (stacked) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: compact ? 16 : 24),
            child: Center(child: avatar(compact ? 96 : 120)),
          ),
          nameText,
          subtitleLines,
          // Under the name, as in the side layout: the time reads with who it's with.
          SizedBox(height: compact ? 16 : 20),
          status,
        ],
      );
    } else {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                nameText,
                subtitleLines,
                SizedBox(height: compact ? 16 : 20),
                status,
              ],
            ),
          ),
          if (side)
            Padding(
              // Its top lines up with the top of the name's capitals.
              padding: const EdgeInsetsDirectional.only(start: 16, top: 8),
              child: avatar(compact ? 64 : 80),
            ),
        ],
      );
    }
    // Measured per frame off the 120 fps ColorOS 17 recording (`Images/call.mp4`), all fast-out
    // slow-in. Opening: the caller fades out over 180 ms; 215 ms in, the timer fades in over 210 ms.
    // Closing: the timer goes in a frame (so it's simply removed) as the caller fades back in
    // over 380 ms.
    final still = MediaQuery.disableAnimationsOf(context);
    Duration ms(int ms) => still ? Duration.zero : Duration(milliseconds: ms);
    return AnimatedOpacity(
      // On hold the caller stays bright; "On hold" blinks instead.
      opacity: ended ? .6 : 1,
      duration: const Duration(milliseconds: 250),
      // A soft shadow under every line: it lifts them off a picture background, where the
      // backdrop's top fade is thin, and doesn't show on the dark aurora.
      child: DefaultTextStyle.merge(
        style: const TextStyle(shadows: callTextShadows),
        child: Stack(
          children: [
            IgnorePointer(
              ignoring: keypadOpen,
              child: AnimatedOpacity(
                key: const ValueKey('caller-header'),
                opacity: keypadOpen ? 0 : 1,
                duration: ms(keypadOpen ? 180 : 380),
                curve: Curves.fastOutSlowIn,
                // ColorOS keeps the caller a little further from the edges than the controls.
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: sample?.link == null
                      ? body
                      : CompositedTransformTarget(
                          link: sample!.link!,
                          child: Stack(
                            fit: StackFit.passthrough,
                            clipBehavior: Clip.none,
                            children: [
                              body,
                              if (sample.framed case final framed?)
                                // On its own layer: it comes and goes without drawing the card again.
                                Positioned.fill(
                                  child: RepaintBoundary(child: CustomPaint(painter: CallerFrame(framed))),
                                ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
            if (keypadOpen)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: TweenAnimationBuilder<double>(
                  key: const ValueKey('keypad-timer'),
                  tween: Tween(begin: still ? 1 : 0, end: 1),
                  duration: ms(425),
                  curve: const Interval(215 / 425, 1, curve: Curves.fastOutSlowIn),
                  builder: (context, t, child) => Opacity(opacity: t, child: child),
                  child: statusAt(Alignment.center),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

bool _calling(CallState state) =>
    state == CallState.dialing || state == CallState.connecting || state == CallState.newCall;

class CallStatus extends StatefulWidget {
  const CallStatus({
    super.key,
    required this.call,
    this.sim,
    this.simSlot = 0,
    this.alignment = Alignment.center,
    this.recording = false,
  });
  final CallInfo call;
  final bool recording;

  /// Shown as a small numbered SIM mark; only passed on dual-SIM phones, as on ColorOS.
  final SimCard? sim;

  /// The SIM's slot number (1-based) printed in the mark.
  final int simSlot;
  final AlignmentGeometry alignment;
  @override
  State<CallStatus> createState() => _CallStatusState();
}

class _CallStatusState extends State<CallStatus> with SingleTickerProviderStateMixin {
  Timer? _ticker;
  DateTime? _endedAt;
  int _dots = 3;

  /// Blinks the "On hold" text, deep and quick enough to catch the eye.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    lowerBound: .2,
    value: 1,
  );

  bool get _ended => widget.call.state == CallState.disconnected || widget.call.state == CallState.disconnecting;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticker ?? _syncTicker();
    _syncPulse();
  }

  @override
  void didUpdateWidget(CallStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.call.state != widget.call.state || oldWidget.call.connectTime != widget.call.connectTime) {
      _syncTicker();
      _syncPulse();
    }
  }

  void _syncTicker() {
    _ticker?.cancel();
    // The duration freezes when the call ends rather than counting through the summary.
    if (_ended) _endedAt ??= DateTime.now();
    _dots = 3;
    if (widget.call.state == CallState.active && widget.call.connectTime != null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (_calling(widget.call.state) && !MediaQuery.disableAnimationsOf(context)) {
      _ticker = Timer.periodic(const Duration(milliseconds: 400), (_) {
        if (mounted) setState(() => _dots = (_dots + 1) % 4);
      });
    } else {
      _ticker = null;
    }
  }

  bool get _live => widget.call.state == CallState.active && widget.call.connectTime != null;

  void _syncPulse() {
    if (widget.call.state == CallState.holding && !MediaQuery.disableAnimationsOf(context)) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse
        ..stop()
        ..value = 1;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  String _endedText(CallInfo call) {
    final reason = switch (call.disconnectCode) {
      'busy' => context.l10n.lineBusy,
      'rejected' => context.l10n.callDeclined,
      'missed' => context.l10n.callTypeMissed,
      'canceled' => context.l10n.callCancelled,
      'error' when call.videoFailed => context.l10n.videoUnavailable,
      // Telephony's reasons in plain words; the carrier's own label otherwise.
      'error' => switch (call.disconnectReason) {
        'SERVER_UNREACHABLE' || 'TIMED_OUT' => context.l10n.networkUnreachable,
        'CONGESTION' || 'NETWORK_CONGESTION' => context.l10n.networkBusy,
        'OUT_OF_SERVICE' || 'OUT_OF_NETWORK' || 'POWER_OFF' => context.l10n.noService,
        _ => call.disconnectLabel ?? context.l10n.callFailed,
      },
      _ => context.l10n.callEnded,
    };
    final start = call.connectTime;
    return start == null ? reason : '$reason · ${_format((_endedAt ?? DateTime.now()).difference(start))}';
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    // Settings › Call details off: only the timer, and why a call ended.
    final details = DialerPrefs.instance.callDetails.value;
    final timing = call.state == CallState.active && call.connectTime != null;
    final ended = call.state == CallState.disconnecting || call.state == CallState.disconnected;
    final text = !details && !timing && !ended
        ? ''
        : switch (call.state) {
            CallState.active when call.connectTime != null => _format(DateTime.now().difference(call.connectTime!)),
            CallState.active => context.l10n.connected,
            CallState.dialing ||
            CallState.connecting ||
            CallState.newCall ||
            CallState.selectPhoneAccount => context.l10n.calling,
            CallState.ringing => call.isVideo ? context.l10n.incomingVideoCall : context.l10n.callTypeIncoming,
            CallState.holding => context.l10n.onHold,
            CallState.disconnecting || CallState.disconnected => _endedText(call),
            CallState.unknown => context.l10n.phoneCall,
          };
    // Quieter than the name, still the live line.
    final style = TextStyle(
      fontSize: 20,
      height: 1.2,
      fontWeight: FontWeight.w500,
      letterSpacing: .4,
      color: Colors.white,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final Widget label = text == context.l10n.calling
        // Dots fill in one by one; the hidden ones keep the width steady.
        ? Text.rich(
            TextSpan(
              text: context.l10n.calling,
              children: [
                for (var i = 0; i < 3; i++)
                  TextSpan(
                    text: '.',
                    style: TextStyle(color: i < _dots ? null : Colors.transparent),
                  ),
              ],
            ),
            style: style,
          )
        : Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    // ColorOS: small glyphs for the line (HD, Wi-Fi, which SIM), then the status as plain text.
    final glyphs = [
      if (widget.recording)
        Semantics(
          label: context.l10n.recordingNow,
          child: const ExcludeSemantics(
            child: SizedBox.square(
              dimension: 9,
              child: DecoratedBox(
                decoration: BoxDecoration(color: endRed, shape: BoxShape.circle),
              ),
            ),
          ),
        ),
      // The recording dot above stays with Call details off: it says the call is being recorded.
      if (details) ...[
        // The camera's glyph sits small in its box: drawn at the text's cap height, in the text's colour.
        if (call.isVideo)
          Icon(Icons.videocam_rounded, size: 28, color: style.color, semanticLabel: context.l10n.incomingVideo),
        if (call.isVonr || call.isVolte)
          Semantics(
            label: call.isVonr ? context.l10n.vonrCall : context.l10n.volteCall,
            child: VolteMark(color: Colors.white70, nr: call.isVonr, fontSize: 8),
          ),
        if (call.isHd) const _HdCallGlyph(),
        if (call.isWifi) const Icon(Icons.wifi_calling_rounded, size: 17, color: Colors.white70),
        if (widget.sim case final sim?)
          Semantics(
            label: sim.label,
            child: SimBadge(label: widget.simSlot > 0 ? '${widget.simSlot}' : '', color: Colors.white70, height: 18),
          ),
      ],
    ];
    return SizedBox(
      height: 30,
      child: Align(
        alignment: widget.alignment,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final glyph in glyphs) ...[glyph, const SizedBox(width: 6)],
            if (glyphs.isNotEmpty) const SizedBox(width: 2),
            Flexible(
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
                // Keyed by phase, not by text, so the timer ticks in place.
                child: KeyedSubtree(
                  key: ValueKey(_live ? 'timer' : call.state),
                  // "On hold" blinks; the timer stays still, since a call can last an hour.
                  child: _live ? label : FadeTransition(opacity: _pulse, child: label),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _format(Duration duration) {
    final seconds = duration.isNegative ? 0 : duration.inSeconds;
    final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return seconds >= 3600 ? '${seconds ~/ 3600}:$minutes:$rest' : '$minutes:$rest';
  }
}

/// ColorOS's HD call mark: a handset with a small "HD" beside its top.
class _HdCallGlyph extends StatelessWidget {
  const _HdCallGlyph();

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.l10n.hdCall,
    child: const ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CallGlyph(Icons.call_rounded, size: 16, color: Colors.white70),
          Text(
            'HD',
            style: TextStyle(fontSize: 8, height: 1, fontWeight: FontWeight.w800, color: Colors.white70),
          ),
        ],
      ),
    ),
  );
}

/// The other call, on hold, as a frosted card above the caller: its avatar, name and "On hold",
/// with a round glass Switch button and a red End button. Only those two act.
class HeldCallCard extends StatelessWidget {
  const HeldCallCard({super.key, required this.call, required this.onSwitch, required this.onEnd});
  final CallInfo call;
  final VoidCallback onSwitch;

  /// Hangs up the held call without switching to it first.
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final name = callerName(context.l10n, call);
    // Its own blur under the call glass: over a caller's photo the header area is sharp, and the
    // card read as see-through. Not with Call screen effects off, where the glass is solid grey.
    final blur = !callFlat(context) || OneUIEffectsController.instance.callLevel != 'off';
    // The whole card gives under the finger like the other glass, but only Switch and End act.
    final card = CallBody(
      radius: 28,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            // The saved contact's photo, sharp at this size: the full one, cached per call.
            CallerAvatar(number: call.number ?? '', name: name, isPrivate: call.isPrivate, size: 40, fullRes: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: Colors.white),
                  ),
                  const SizedBox(height: 2),
                  Text(context.l10n.onHold, style: const TextStyle(fontSize: 13, color: Colors.white60)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // A round call-glass button, the pair of the red End beside it.
            Semantics(
              button: true,
              label: context.l10n.switchToOnHold(name),
              excludeSemantics: true,
              onTap: onSwitch,
              // The tap inside the glass: [CallBody] only reads the press for its effect.
              child: CallBody(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onSwitch,
                  child: const SizedBox.square(dimension: 40, child: Center(child: SwapGlyph(size: 19))),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              button: true,
              label: context.l10n.endHeldCall(name),
              excludeSemantics: true,
              onTap: onEnd,
              // The incoming screen's Decline, small: its red, raised finish, drop glow and glyph,
              // with the End pill's press. The glow sits outside the press, whose clip would cut it.
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: const CircleBorder(),
                  shadows: solidBody(
                    declineRed,
                    const CircleBorder(),
                    glow: .15,
                    blur: 12,
                    flat: callFlat(context),
                  ).shadows,
                ),
                child: CallPress(
                  shape: const LiquidOval(),
                  child: DecoratedBox(
                    decoration: raisedBody(declineRed, const CircleBorder(), flat: callFlat(context)),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onEnd,
                      child: const SizedBox.square(
                        dimension: 40,
                        child: Center(
                          child: CallGlyph(Icons.call_end_rounded, color: Colors.white, size: 40 * .52),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (!blur) return card;
    return Stack(
      children: [
        // Behind the glass, not around it, so its press can still stretch past the edge.
        Positioned.fill(
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(28),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: const ColoredBox(color: Color(0x33000000)),
            ),
          ),
        ),
        card,
      ],
    );
  }
}

/// Switch calls: two bold arrows with round ends, up on the left and down on the right, drawn
/// rather than Material's thin swap icon.
class SwapGlyph extends StatelessWidget {
  const SwapGlyph({super.key, this.size = 24, this.color = Colors.white});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _SwapPainter(color));
}

class _SwapPainter extends CustomPainter {
  const _SwapPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * .11
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // A shaft from [from] to [to], with its head at [to].
    void arrow(Offset from, Offset to) {
      final head = (to.dy < from.dy ? 1 : -1) * s * .2;
      canvas.drawPath(
        Path()
          ..moveTo(from.dx, from.dy)
          ..lineTo(to.dx, to.dy)
          ..moveTo(to.dx - s * .17, to.dy + head)
          ..lineTo(to.dx, to.dy)
          ..lineTo(to.dx + s * .17, to.dy + head),
        paint,
      );
    }

    arrow(Offset(s * .3, s * .86), Offset(s * .3, s * .14));
    arrow(Offset(s * .7, s * .14), Offset(s * .7, s * .86));
  }

  @override
  bool shouldRepaint(_SwapPainter old) => old.color != color;
}
