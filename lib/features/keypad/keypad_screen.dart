import 'dart:async';
import 'dart:math' show exp, max, min;
import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../app/layout.dart';
import '../../core/crash_reporting.dart';
import '../../core/diagnostics/lag_diagnostics.dart';
import '../../core/contacts/contacts_repository.dart';
import '../../core/contacts/shown_number.dart';
import '../../core/telecom/call_info.dart';
import '../../widgets/cos_dialog.dart';
import '../../core/telecom/telecom_bridge.dart';
import '../../theme/one_ui_theme.dart';
import '../../theme/one_ui_scroll.dart';
import '../../core/prefs/dialer_prefs.dart';
import '../contacts/editor/add_to_contacts.dart';
import '../contacts/editor/contact_editor_screen.dart';
import '../contacts/contact_details_screen.dart';
import '../recents/call_details_screen.dart';
import '../recents/call_log.dart';
import '../recents/call_log_repository.dart';
import '../recents/recents_screen.dart' show callTypeLabel;
import 'special_codes.dart';
import 'speed_dial_screen.dart';
import '../../widgets/call_glass.dart';
import '../../widgets/call_glyph.dart';
import '../../widgets/letter_avatar.dart';
import '../../widgets/liquid_body.dart';
import '../../widgets/one_ui_toast.dart';
import '../../widgets/place_call.dart';
import '../../widgets/press_glow.dart';
import '../../widgets/rise_route.dart';
import 't9.dart';
import '../in_call/call_controls.dart';
import '../../l10n/l10n.dart';

/// Samsung-style dial pad as a sheet over Calls: T9 contact search above while
/// typing, then the typed number, pill keys and one call button. Hidden, the shell
/// shows a green dialpad button beside the nav bar.
class KeypadScreen extends StatefulWidget {
  const KeypadScreen({super.key, required this.input, required this.open, this.isActive = true});
  final bool isActive;

  /// The typed number; the shell also writes `tel:` links into it.
  final ValueNotifier<String> input;

  /// Whether the sheet is up; the shell opens it for `tel:` links.
  final ValueNotifier<bool> open;

  @override
  State<KeypadScreen> createState() => _KeypadScreenState();
}

const double _gap = 10;
// ColorOS 17's dialpad margin: narrower keys than edge to edge.
const double _sideMargin = 28;
// How much closer the letters sit under the digit than the text's own line boxes put them.
const double _letterPull = 5;

/// The typed number's band at the top of the screen, where the Calls header was.
const double _numberHeight = 112;

/// The Paste chip, and its gap above the sheet.
const double _chipHeight = 52;
const double _chipGap = 24;

/// How long after the last Delete the Paste key waits to take its place.
const _deleteSettle = Duration(milliseconds: 600);

final _groupable = RegExp(r'^\+?[0-9]+$');
final _dialable = RegExp(r'[0-9+*#,;]');

/// The dialable characters of [text], dropping the grouping spaces and anything pasted.
@visibleForTesting
String dialableOf(String text) => _dialable.allMatches(_westernDigits(text)).map((m) => m[0]).join();

/// How many dialable characters of [text] come before [offset].
@visibleForTesting
int rawIndex(String text, int offset) => dialableOf(text.substring(0, offset.clamp(0, text.length))).length;

/// The offset in [text] just after its [raw]th dialable character.
@visibleForTesting
int fieldOffset(String text, int raw) {
  if (raw <= 0) return 0;
  var seen = 0;
  for (var i = 0; i < text.length; i++) {
    if (_dialable.hasMatch(text[i]) && ++seen == raw) return i + 1;
  }
  return text.length;
}

/// Whether the keypad shows one Call button per SIM ([sims] from `getSims`): Settings › Keypad ›
/// Two Call buttons, or, until that's chosen, only where calls would ask which SIM.
bool keypadTwoCallButtons(List<SimCard> sims) {
  if (sims.length < 2) return false;
  final prefs = DialerPrefs.instance;
  final rule = prefs.simChoice.value;
  return prefs.keypadSimButtons.value ?? (rule == 'menu' || (rule == 'phone' && !sims.any((s) => s.isDefault)));
}

class _KeypadScreenState extends State<KeypadScreen> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  /// The sheet's place: 0 hidden, 1 up, a little past 1 in its swell.
  late final _sheet = AnimationController.unbounded(vsync: this, value: widget.open.value ? 1 : 0);

  final _telecom = TelecomBridge.instance;
  final _callKey = GlobalKey();
  bool _calling = false;

  /// Both SIMs on a dual SIM phone; empty with one.
  // shortcut: read once per launch; re-read on resume if SIM hot-swap matters.
  List<SimCard> _sims = const [];

  /// One Call button per SIM, as Settings › Keypad › Two Call buttons says.
  List<SimCard> get _askSims => keypadTwoCallButtons(_sims) ? _sims : const [];

  /// The number as shown ("0333 333"), editable with a cursor and the system's selection
  /// toolbar; [KeypadScreen.input] keeps the raw digits.
  final _field = TextEditingController();
  final _fieldFocus = FocusNode();

  /// The text this state last put in [_field]; anything else there came from the toolbar.
  String _shownText = '';

  /// The selection as raw-digit indexes; the keys type over it once the number was tapped.
  (int, int) _sel = (0, 0);

  /// Where the cursor goes after the next change to the input; the end when null.
  int? _pendingCursor;

  @override
  void initState() {
    super.initState();
    _telecom.getSims().then((sims) {
      if (mounted && sims.length > 1) setState(() => _sims = sims);
    });
    widget.input.addListener(_syncField);
    widget.input.addListener(_findChatApps);
    widget.input.addListener(_hideLater);
    _field.addListener(_onFieldChanged);
    _syncField();
    _findChatApps();
    WidgetsBinding.instance.addObserver(this);
    widget.open.addListener(_moveSheet);
    widget.open.addListener(_checkClipboard);
    DialerPrefs.instance.keypadPaste.addListener(_checkClipboard);
    _checkClipboard();
  }

  /// Up on a spring, down speeding up as it goes; turned back halfway, from the place and speed it has.
  void _moveSheet() {
    final open = widget.open.value;
    LagDiagnostics.instance.action(open ? DiagnosticAction.keypadOpen : DiagnosticAction.keypadHide);
    final from = _sheet.isAnimating ? ', turned back at ${(_sheet.value * 100).round()}%' : '';
    reportStep('keypad ${open ? 'opens' : 'hides'}$from');
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheet.value = open ? 1 : 0;
    } else {
      _sheet.animateWith(
        open
            ? SpringSimulation(_sheetSpring, _sheet.value, 1, _sheet.velocity, snapToEnd: true)
            : _Drop(_sheet.value, _sheet.velocity, seconds: .24, curve: kSheetDrop),
      );
    }
  }

  @override
  void didUpdateWidget(KeypadScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) _checkClipboard();
  }

  /// No page or menu is over the keypad's.
  bool _onTop = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final was = _onTop;
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    // A number may have been copied on the page just closed. Auto-paste still waits for the keypad to
    // open: digits typing themselves on the way back would surprise.
    if (_onTop && !was && DialerPrefs.instance.keypadPaste.value != 'auto') _checkClipboard();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android lets an app read the clipboard only while it has focus, which resumed means here.
    if (state == AppLifecycleState.resumed) _checkClipboard();
  }

  /// A copied number the chip or Paste key offers: when it was copied, and the number itself only
  /// if it had to be read to know it's one (see [_findOffer]).
  ({int at, String? number})? _offer;

  /// [DialerPrefs.pasteHide] ran out: the offer stays hidden until the keypad next looks.
  bool _hidden = false;
  Timer? _hiding;

  /// Starts the offer's time over; it doesn't run while digits hide the offer anyway.
  void _hideLater() {
    _hiding?.cancel();
    final seconds = int.tryParse(DialerPrefs.instance.pasteHide.value);
    if (seconds == null || _offer == null || _hidden || widget.input.value.isNotEmpty) return;
    // Finding it with a screen reader can take longer than any of the times.
    if (WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.accessibleNavigation) return;
    _hiding = Timer(Duration(seconds: seconds), () {
      reportStep('paste: hidden after $seconds s');
      setState(() => _hidden = true);
    });
  }

  /// The last look for an offer; looks run one after another, since a read is only answered once.
  Future<void> _looking = Future.value();

  /// Running since the last Delete, so tapping it fast to empty doesn't run on into Paste.
  Timer? _settling;

  void _checkClipboard() {
    if (!widget.isActive || !widget.open.value) return;
    switch (DialerPrefs.instance.keypadPaste.value) {
      case 'auto':
        _fillFromClipboard();
      case 'chip' || 'key':
        _looking = _looking.then((_) => _findOffer());
    }
  }

  /// Whether the last layout had room for the chip (see [build]).
  bool _chipFits = true;

  /// What [result] gives, or null when Android refuses, which nothing else would show us.
  Future<T?> _reading<T>(String step, Future<T?> result) async {
    try {
      return await result;
    } catch (error, stack) {
      reportOnce(step, error, stack);
      return null;
    }
  }

  /// Fills the keypad, or says that [text], pasted [from] somewhere, held no number.
  void _fill(String? number, String? text, {required String from}) {
    if (number != null) {
      reportStep('paste: filled from $from');
      widget.input.value = number;
      return;
    }
    // Holding Delete pastes whatever is there; the chip and Paste key promised a number.
    final failed = PasteFailed(from, text);
    if (from == 'hold Delete') {
      reportStep('$failed');
    } else {
      reportOnce('paste_failed', failed, StackTrace.current);
    }
    OneUIToast.show(context, context.l10n.noCopiedNumber);
  }

  /// Offers what's on the clipboard if Android says it holds a phone number: nothing is read, so
  /// no "pasted" toast shows until it's pasted. Where Android can't say, each copy is read once.
  Future<void> _findOffer() async {
    final clip = await _reading('clipboard_peek', _telecom.peekClipboard());
    if (!mounted) return;
    ({int at, String? number})? offer;
    if (clip != null) {
      if (_offer case final held? when held.at == clip.at && held.number != null) {
        offer = held;
      } else if (!clip.used && clip.phone == true) {
        offer = (at: clip.at, number: null);
      } else if (!clip.used && clip.phone == null) {
        final text = await _reading('clipboard_read', _telecom.newClipboardText());
        if (!mounted) return;
        if (copiedNumber(text ?? '') case final number?) offer = (at: clip.at, number: number);
      }
    }
    reportStep(
      offer != null
          ? 'paste: offered${_chipFits ? '' : ', no room for the chip'}'
          : 'paste: not offered, ${clip == null
                ? 'nothing new to use'
                : clip.used
                ? 'already used'
                : 'no number in it'}',
    );
    if (offer != _offer || _hidden) {
      setState(() {
        _offer = offer;
        _hidden = false;
      });
    }
    _hideLater();
  }

  /// The chip or Paste key: fills the keypad, unless digits were typed meanwhile. A copy is offered until used.
  Future<void> _paste({required String from}) async {
    final offer = _offer;
    if (offer == null) return;
    LagDiagnostics.instance.action(DiagnosticAction.paste);
    HapticFeedback.lightImpact();
    setState(() => _offer = null);
    var number = offer.number;
    String? text;
    if (number == null) {
      text = await _reading('clipboard_read', _telecom.newClipboardText());
      number = copiedNumber(text ?? '', inside: true);
    }
    if (!mounted || widget.input.value.isNotEmpty) return;
    _fill(number, text, from: from);
  }

  /// Holding Delete on the empty keypad: pastes any copied number, also one the chip and Paste key
  /// leave out (short, older than an hour, or used before).
  Future<void> _pasteAny() async {
    LagDiagnostics.instance.action(DiagnosticAction.paste);
    HapticFeedback.lightImpact();
    if (_offer != null) setState(() => _offer = null);
    // The first read of a copy counts as using it; after that only the clipboard itself has it.
    final text =
        await _reading('clipboard_read', _telecom.newClipboardText()) ??
        (await _reading('clipboard_read_again', Clipboard.getData(Clipboard.kTextPlain)))?.text ??
        '';
    if (!mounted || widget.input.value.isNotEmpty) return;
    final number = phoneNumberIn(text) ?? copiedNumber(text, inside: true);
    _fill(number, text, from: 'hold Delete');
  }

  void _settleDelete() {
    if (_offer == null) return;
    _settling?.cancel();
    _settling = Timer(_deleteSettle, () => setState(() => _settling = null));
  }

  /// A phone number copied since the keypad last looked fills the empty keypad, as ColorOS's
  /// and Samsung's dialers do; each copy is read once (Android 12+ shows a toast for every read).
  Future<void> _fillFromClipboard() async {
    if (widget.input.value.isNotEmpty) return;
    final text = await _reading('clipboard_read', _telecom.newClipboardText());
    if (!mounted || widget.input.value.isNotEmpty) return;
    if (phoneNumberIn(text ?? '') case final number?) _fill(number, text, from: 'Auto-paste');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.open.removeListener(_moveSheet);
    widget.open.removeListener(_checkClipboard);
    _sheet.dispose();
    DialerPrefs.instance.keypadPaste.removeListener(_checkClipboard);
    _settling?.cancel();
    widget.input.removeListener(_syncField);
    widget.input.removeListener(_findChatApps);
    widget.input.removeListener(_hideLater);
    _hiding?.cancel();
    _chatApps.dispose();
    _field.dispose();
    _fieldFocus.dispose();
    super.dispose();
  }

  /// Shows the input in the field, grouped as Android's own dialer groups it.
  void _syncField() {
    final raw = widget.input.value;
    final cursor = (_pendingCursor ?? raw.length).clamp(0, raw.length);
    _pendingCursor = null;
    _sel = (cursor, cursor);
    if (raw.isEmpty) _fieldFocus.unfocus();
    if (!_groupable.hasMatch(raw)) return _setField(raw, cursor);
    // Waits for the grouping rather than showing the bare digits first, which would jump.
    _telecom
        .formatAsYouType(raw)
        .then(
          (text) {
            if (mounted && widget.input.value == raw) _setField(dialableOf(text) == raw ? text : raw, cursor);
          },
          onError: (Object _) {
            if (mounted && widget.input.value == raw) _setField(raw, cursor);
          },
        );
  }

  void _setField(String text, int cursor) {
    _shownText = text;
    _field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: fieldOffset(text, cursor)),
    );
  }

  void _onFieldChanged() {
    final value = _field.value;
    final sel = value.selection;
    if (value.text != _shownText) {
      // The toolbar's cut or paste: keep its dialable characters, cursor where it left it.
      _shownText = value.text;
      _pendingCursor = rawIndex(value.text, sel.isValid ? sel.end : value.text.length);
      widget.input.value = dialableOf(value.text);
    } else if (sel.isValid) {
      _sel = (rawIndex(value.text, sel.start), rawIndex(value.text, sel.end));
    }
  }

  /// Types [text] over the selection, or deletes it (or the digit before the cursor) when
  /// empty. Until the number is tapped the cursor stays at the end.
  void _replace(String text) {
    final raw = widget.input.value;
    var (start, end) = _fieldFocus.hasFocus ? _sel : (raw.length, raw.length);
    start = start.clamp(0, raw.length);
    end = end.clamp(start, raw.length);
    if (text.isEmpty && start == end) {
      if (start == 0) return;
      start--;
    }
    _pendingCursor = start + text.length;
    widget.input.value = raw.replaceRange(start, end, text);
  }

  /// The chat apps (WhatsApp, Telegram...) that can message the typed number, with the number they're for.
  final _chatApps = ValueNotifier<(String, List<Map<Object?, Object?>>)>(('', const []));

  /// Asks which chat apps can message the typed number; a late answer for an older number is dropped.
  Future<void> _findChatApps() async {
    final number = widget.input.value;
    // Too short to be a whole number: no app could place it, so don't ask.
    if (number.replaceAll(RegExp(r'\D'), '').length < 6) {
      if (_chatApps.value.$2.isNotEmpty) _chatApps.value = (number, const []);
      return;
    }
    final apps = await _telecom.getChatAppsForNumber(number).catchError((Object _) => <Map<Object?, Object?>>[]);
    if (mounted && widget.input.value == number) _chatApps.value = (number, apps);
  }

  /// The last search, so showing/hiding the sheet or opening a menu doesn't search again.
  (String, List<DialerContact>, List<CallLogEntry>, List<T9Match>)? _search;

  /// Contacts first, then the unsaved numbers from Recents (as the phone's own dialers do).
  List<T9Match> _matches(String number, List<DialerContact> contacts, List<CallLogEntry> calls) {
    if (_search case (final n, final c, final l, final m)
        when n == number && identical(c, contacts) && identical(l, calls)) {
      return m;
    }
    final matches = keypadMatches(number, contacts, calls);
    _search = (number, contacts, calls, matches);
    return matches;
  }

  /// The keys don't depend on the number; one instance per key height lets each digit skip rebuilding them.
  _Keypad? _keys;

  void _show() => widget.open.value = true;

  void _hide() => widget.open.value = false;

  /// Scrolling the results drops the keys so the whole list shows.
  void _collapse() {
    if (widget.input.value.isNotEmpty && mounted) _hide();
  }

  void _type(String key) {
    LagDiagnostics.instance.screen('keypad');
    LagDiagnostics.instance.action(DiagnosticAction.keypad);
    HapticFeedback.lightImpact();
    _telecom.playTone(key);
    _replace(key);
    final number = widget.input.value;
    if (specialCode(number) case final code?) _special(code, number);
  }

  /// `*#06#` and the like act as soon as they're typed (and on Call). True when something took it;
  /// only an untaken [ShortCode] is then dialled, as a network code.
  Future<bool> _special(SpecialCode code, String number) async {
    final handled = await _telecom.handleSpecialCode(number);
    if (!mounted || widget.input.value != number) return true;
    if (handled) {
      widget.input.value = '';
    } else if (code case DeviceCode(isImei: true)) {
      // Android doesn't let apps read the IMEI; the phone's own About page shows it.
      widget.input.value = '';
      final l10n = context.l10n;
      if (await showCosConfirm(
        context,
        title: l10n.imeiTitle,
        message: l10n.imeiUnavailable,
        confirmLabel: l10n.aboutPhone,
      )) {
        await _telecom.openSystemSettings('deviceInfo');
      }
      return true;
    }
    return handled;
  }

  /// Long-press (the key already typed its digit on press): 0 becomes "+", * a pause (","),
  /// # a wait (";"); 1 alone calls voicemail; 2–9 alone call their speed dial (or offer to assign one).
  Future<void> _longPress(String digit) async {
    if (const {'0': '+', '*': ',', '#': ';'}[digit] case final char?) {
      HapticFeedback.mediumImpact();
      _replace('');
      _replace(char);
      return;
    }
    if (digit == '1' && widget.input.value == '1') {
      HapticFeedback.mediumImpact();
      widget.input.value = '';
      await placeCall(context, '', voicemail: true);
      return;
    }
    if (!DialerPrefs.speedDialDigits.contains(digit) || widget.input.value != digit) return;
    HapticFeedback.mediumImpact();
    widget.input.value = '';
    final entry = await DialerPrefs.instance.speedDial(digit);
    if (entry != null) {
      if (mounted) await placeCall(context, entry.$2);
      return;
    }
    if (!mounted) return;
    final assign = await showCosConfirm(
      context,
      title: context.l10n.speedDialNoNumber,
      message: context.l10n.speedDialAssignPrompt(digit),
      confirmLabel: context.l10n.assign,
    );
    if (assign && mounted) _openSpeedDial();
  }

  void _openSpeedDial() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SpeedDialScreen()));

  void _backspace() {
    LagDiagnostics.instance.action(DiagnosticAction.backspace);
    _settleDelete();
    _replace('');
  }

  void _clear() {
    _settleDelete();
    widget.input.value = '';
  }

  Future<void> _call([String? simId]) async {
    if (_calling) return;
    final number = widget.input.value;
    if (number.isEmpty) {
      // Like Samsung: an empty call button fills in the last dialled number.
      widget.input.value = CallLogRepository.instance.lastDialled ?? '';
      return;
    }
    if (specialCode(number) case final code?) {
      if (await _special(code, number) || code is! ShortCode || !mounted) return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _calling = true);
    try {
      final called = await placeCall(context, number, simId: simId, anchorKey: _callKey);
      if (called && widget.input.value == number) widget.input.value = '';
    } finally {
      if (mounted) setState(() => _calling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.input,
        widget.open,
        DialerPrefs.instance.simChoice,
        DialerPrefs.instance.keypadSimButtons,
        DialerPrefs.instance.keypadPaste,
      ]),
      builder: (context, _) {
        final number = widget.input.value;
        final open = widget.open.value;
        return PopScope(
          canPop: !open || !widget.isActive,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop && open && widget.isActive) _hide();
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final clearance = navBarClearance(context);
              final keyHeight = ((constraints.maxHeight - clearance) * 0.08).clamp(44.0, 60.0);
              // Handle, five rows of keys and their gaps, then the nav bar.
              final sheetHeight = _sideMargin + keyHeight * 5 + _gap * 4 + 12 + clearance;
              // Concentric with the corner keys' round ends: their radius plus the margin around them.
              final sheetCorners = BorderRadius.vertical(top: Radius.circular(keyHeight / 2 + _sideMargin));
              final top = MediaQuery.paddingOf(context).top;
              final paste = DialerPrefs.instance.keypadPaste.value;
              final offered = _offer != null && !_hidden && number.isEmpty && (paste == 'chip' || paste == 'key');
              // Where the sheet leaves no space for the chip under the Calls header (landscape),
              // the Paste key stands in for it.
              final chipFits = _chipFits =
                  constraints.maxHeight - sheetHeight >= top + headerBarHeight(context) + _chipHeight + _chipGap * 2;
              final chip = offered && paste == 'chip' && chipFits;
              final pasteKey = offered && !chip && _settling == null;
              return Stack(
                children: [
                  // Nothing typed: no backdrop, so Calls shows and takes taps. While typing the
                  // Calls header steps aside for the number (ColorOS), with the results under it.
                  // They fade in on the first digit and out when the number is cleared; the
                  // outgoing one keeps its last number while it fades.
                  if (number.isNotEmpty)
                    Positioned(
                      top: top,
                      left: 0,
                      right: 0,
                      height: _numberHeight,
                      child: _NumberDisplay(controller: _field, focusNode: _fieldFocus),
                    ),
                  Positioned(
                    top: top + _numberHeight,
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 220),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      layoutBuilder: (current, previous) =>
                          Stack(fit: StackFit.expand, children: [...previous, ?current]),
                      child: number.isNotEmpty
                          // Clear backdrop: Calls fades its list out underneath, and the header's
                          // press can stretch down over this space without being covered.
                          ? KeyedSubtree(
                              key: const ValueKey('results'),
                              child: ValueListenableBuilder<List<DialerContact>>(
                                valueListenable: ContactsRepository.instance.contacts,
                                builder: (context, contacts, _) => ValueListenableBuilder<List<CallLogEntry>>(
                                  valueListenable: CallLogRepository.instance.calls,
                                  builder: (context, calls, _) => ValueListenableBuilder(
                                    valueListenable: _chatApps,
                                    builder: (context, chats, _) => _Results(
                                      number: number,
                                      matches: _matches(number, contacts, calls),
                                      chatApps: chats.$1 == number ? chats.$2 : const [],
                                      expanded: !open,
                                      bottomPadding: open ? sheetHeight : clearance,
                                      onScroll: _collapse,
                                      onPick: (m) {
                                        widget.input.value = m.number;
                                        _show();
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  // Under the sheet, so it comes out from behind its edge.
                  _PasteChip(
                    key: const ValueKey('paste-chip'),
                    shown: chip && open,
                    sheetOpen: open,
                    sheetHeight: sheetHeight,
                    sheet: _sheet,
                    onTap: () => _paste(from: 'the chip'),
                  ),
                  Positioned(
                    // Keyed so the results appearing above it on the first digit don't rebuild the
                    // sheet, which would cut off the tapped key's press.
                    key: const ValueKey('keypad-sheet'),
                    left: 0,
                    right: 0,
                    bottom: 0,
                    // Rises on a spring and ends in the floating menu's swell, and drops away
                    // quickly, speeding up as it goes. Past its place the spring grows the sheet
                    // from the bottom instead of lifting it, so no gap opens under it.
                    child: AnimatedBuilder(
                      animation: _sheet,
                      builder: (context, child) =>
                          FractionalTranslation(translation: Offset(0, 1 - _sheet.value.clamp(0.0, 1.0)), child: child),
                      child: IgnorePointer(
                        ignoring: !open,
                        child: ExcludeSemantics(
                          excluding: !open,
                          // Its own layer, so the slide and the results changing while typing
                          // don't repaint the keys.
                          child: RepaintBoundary(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxHeight: constraints.maxHeight),
                              // Frosted like the nav bar: Calls shows blurred behind the keys. Costs a
                              // blur only on frames where something animates.
                              child: ClipRSuperellipse(
                                borderRadius: sheetCorners,
                                child: _Frosted(
                                  builder: (blur) => DecoratedBox(
                                    key: const ValueKey('keypad-panel'),
                                    decoration: BoxDecoration(
                                      color: _sheetColor(context).withValues(alpha: blur ? .75 : 1),
                                      borderRadius: sheetCorners,
                                    ),
                                    child: _Swell(
                                      sheet: _sheet,
                                      // Scrolls only when a small or landscape screen can't fit it.
                                      child: SingleChildScrollView(
                                        physics: const HoldStillScrollPhysics(),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _Handle(onHide: _hide),
                                            _keys = _keys?.keyHeight == keyHeight
                                                ? _keys!
                                                : _Keypad(onKey: _type, onLongPress: _longPress, keyHeight: keyHeight),
                                            const SizedBox(height: _gap),
                                            _CallRow(
                                              keyHeight: keyHeight,
                                              callKey: _callKey,
                                              sims: _askSims,
                                              onHide: _hide,
                                              onCall: _calling ? null : _call,
                                              onBackspace: _backspace,
                                              onClear: number.isEmpty ? null : _clear,
                                              onPasteAny: _pasteAny,
                                              onPaste: pasteKey ? () => _paste(from: 'the Paste key') : null,
                                            ),
                                            SizedBox(height: 12 + clearance),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({
    required this.number,
    required this.matches,
    required this.chatApps,
    required this.onPick,
    required this.onScroll,
    required this.expanded,
    required this.bottomPadding,
  });

  final String number;
  final List<T9Match> matches;

  /// Chat apps that can message [number] (label, pkg, icon), each a "Message on …" row.
  final List<Map<Object?, Object?>> chatApps;
  final ValueChanged<T9Match> onPick;
  final VoidCallback onScroll;
  final bool expanded;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    // Nothing saved matches (no results, or only unsaved numbers from Recents): offer to save
    // the number first, as ColorOS does.
    final unsaved = matches.every((m) => m.entry is RecentNumber);
    final topRows = <Widget>[
      if (unsaved) ...[
        _SaveRow(
          icon: Icons.person_add_alt_1_rounded, // the details pages' Add glyph
          label: context.l10n.newContact,
          onTap: () => openContactEditor(context, number: number),
        ),
        _SaveRow(
          icon: Icons.contacts_rounded,
          label: context.l10n.addToExistingContact,
          onTap: () => addToExistingContact(context, number),
        ),
      ],
      // One row for every way to message it: the row is SMS, the round buttons each chat app
      // that can reach a whole number (saved or not).
      if (unsaved || chatApps.isNotEmpty)
        _SaveRow(
          icon: Icons.chat_rounded, // the contact page's Message icon
          label: context.l10n.sendMessage,
          onTap: () => openOrToast(context, () => TelecomBridge.instance.sendSms(number)),
          trailing: chatApps.isEmpty
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [for (final app in chatApps) _ChatAppButton(number: number, app: app)],
                ),
        ),
      // The unsaved number's own calls follow under a heading, so they read as a separate list.
      if (unsaved && matches.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(76, 18, 20, 4),
          child: Text(context.l10n.callLogs, style: TextStyle(fontSize: 14, color: context.palette.textSecondary)),
        ),
    ];
    return NotificationListener<ScrollStartNotification>(
      onNotification: (notification) {
        if (notification.dragDetails != null && !expanded) {
          WidgetsBinding.instance.addPostFrameCallback((_) => onScroll());
        }
        return false;
      },
      child: ListView.builder(
        key: ValueKey(expanded),
        padding: EdgeInsets.only(top: 4, bottom: bottomPadding),
        itemCount: topRows.length + matches.length,
        itemBuilder: (context, i) {
          if (i < topRows.length) return topRows[i];
          final m = i - topRows.length;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (m > 0) Divider(height: 1, indent: 76, color: context.palette.divider),
              _ResultTile(match: matches[m], onTap: () => onPick(matches[m])),
            ],
          );
        },
      ),
    );
  }
}

/// A ColorOS list row: outlined icon, label, chevron, and a divider under the label.
class _SaveRow extends StatelessWidget {
  const _SaveRow({required this.icon, required this.label, required this.onTap, this.trailing});

  final IconData icon;

  /// In the chevron's place (the chat apps' buttons).
  final Widget? trailing;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    splashColor: context.palette.textPrimary.withValues(alpha: 0.06),
    highlightColor: context.palette.textPrimary.withValues(alpha: 0.03),
    child: Padding(
      padding: const EdgeInsets.only(left: 20),
      child: Row(
        children: [
          // As wide as a result's avatar, so labels start where the results' names do.
          SizedBox(
            width: LetterAvatar.defaultSize,
            // CallGlyph: our own artwork where the details pages use it (Message), else the icon.
            child: CallGlyph(icon, size: 26, color: context.palette.textPrimary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Container(
              height: 60,
              padding: const EdgeInsets.only(right: 20),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: context.palette.divider, width: 1)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500, letterSpacing: -0.2),
                    ),
                  ),
                  trailing ?? Icon(Icons.chevron_right_rounded, color: context.palette.textSecondary),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// A T9 match laid out like a Calls row: avatar, name, and the number below, with the
/// matched part in blue.
/// A chat app (WhatsApp, Telegram...) as a round button that opens its chat with [number].
class _ChatAppButton extends StatelessWidget {
  const _ChatAppButton({required this.number, required this.app});

  final String number;
  final Map<Object?, Object?> app;

  @override
  Widget build(BuildContext context) {
    final icon = app['icon'];
    return IconButton(
      tooltip: app['label']! as String,
      onPressed: () async {
        final opened = await TelecomBridge.instance
            .openChatByNumber(number, app['pkg']! as String)
            .catchError((Object _) => false, test: (e) => e is PlatformException);
        if (!opened && context.mounted) OneUIToast.show(context, context.l10n.couldNotOpenApp);
      },
      icon: icon is Uint8List
          ? ClipOval(child: Image.memory(icon, width: 30, height: 30))
          : Icon(CupertinoIcons.chat_bubble, size: 26, color: context.palette.textPrimary),
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({required this.match, required this.onTap});

  final T9Match match;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = match.entry.name;
    final highlight = context.palette.accentText;
    final nameStyle = TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.2,
      color: context.palette.textPrimary,
    );
    return InkWell(
      onTap: onTap,
      splashColor: context.palette.textPrimary.withValues(alpha: 0.06),
      highlightColor: context.palette.textPrimary.withValues(alpha: 0.03),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
        child: Row(
          children: [
            switch (match.entry) {
              DialerContact(:final id) => ContactAvatar(id: id, name: name),
              _ => LetterAvatar(name: name),
            },
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Unsaved numbers (from Recents) are named by their number; show it once, with
                  // their latest call under it, so it's clear why the number is listed.
                  if (match.entry case RecentNumber(:final call)) ...[
                    // The range is the number's: a name from the call log (caller ID) has none.
                    _highlighted(name, name == match.shown ? match.numberRange : null, nameStyle, highlight),
                    const SizedBox(height: 2),
                    Text(
                      '${callTypeLabel(context.l10n, call.type)} · '
                      '${dayLabel(context.l10n, call.date, DateTime.now())}, ${timeLabel(context.l10n, call.date)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: context.palette.textSecondary),
                    ),
                  ] else if (name == match.shown)
                    _highlighted(name, match.nameRange ?? match.numberRange, nameStyle, highlight)
                  else ...[
                    _highlighted(name, match.nameRange, nameStyle, highlight),
                    const SizedBox(height: 2),
                    _highlighted(
                      match.shown,
                      match.numberRange,
                      TextStyle(fontSize: 14, color: context.palette.textSecondary),
                      highlight,
                    ),
                  ],
                ],
              ),
            ),
            // Details, as on a Calls row: the contact's page, or this number's.
            IconButton(
              tooltip: context.l10n.callDetails,
              onPressed: () => _details(context),
              icon: Icon(CupertinoIcons.info, size: 24, color: context.palette.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  void _details(BuildContext context) => switch (match.entry) {
    RecentNumber(:final call) => openCallDetails(context, call),
    DialerContact(:final id) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ContactDetailsScreen(contactId: id))),
    _ => null,
  };

  static Widget _highlighted(String text, (int, int)? range, TextStyle style, Color highlight) {
    if (range == null) return Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    final (start, end) = range;
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: text.substring(0, start)),
          TextSpan(
            text: text.substring(start, end),
            style: TextStyle(color: highlight, fontWeight: FontWeight.w700),
          ),
          TextSpan(text: text.substring(end)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// The typed number, big and centred at the top. Tap it for a cursor the keys type at;
/// hold it for the system's selection toolbar (cut, copy, paste). The phone's keyboard
/// never opens.
class _NumberDisplay extends StatelessWidget {
  const _NumberDisplay({required this.controller, required this.focusNode});

  final TextEditingController controller;
  final FocusNode focusNode;

  static const double _fontSize = 40;
  static const double _minFontSize = 24;

  /// The last measurement: moving the cursor or the selection rebuilds the field without changing it.
  static ({String text, TextScaler scaler, double width})? _measured;

  static double _widthOf(String text, TextStyle style, TextScaler scaler) {
    if (_measured case final m? when m.text == text && m.scaler == scaler) return m.width;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    _measured = (text: text, scaler: scaler, width: painter.width);
    painter.dispose();
    return _measured!.width;
  }

  @override
  Widget build(BuildContext context) {
    // The theme's font, so the number is measured in the font it's drawn in.
    final style = TextStyle(
      fontFamily: DefaultTextStyle.of(context).style.fontFamily,
      fontFamilyFallback: DefaultTextStyle.of(context).style.fontFamilyFallback,
      fontSize: _fontSize,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.5,
      color: context.palette.textPrimary,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            // Shrinks to fit a long number, then scrolls.
            final width = _widthOf(controller.text, style, MediaQuery.textScalerOf(context));
            final fit = width > box.maxWidth ? _fontSize * box.maxWidth / width : _fontSize;
            return Center(
              child: TextSelectionTheme(
                data: TextSelectionThemeData(
                  cursorColor: context.palette.green,
                  selectionColor: context.palette.green.withValues(alpha: .35),
                  selectionHandleColor: context.palette.green,
                ),
                // Named for screen readers without a visible label; merged so the name sits on the field.
                child: MergeSemantics(
                  child: Semantics(
                    label: context.l10n.phoneNumber,
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      keyboardType: TextInputType.none,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: style.copyWith(fontSize: fit.clamp(_minFontSize, _fontSize)),
                      cursorWidth: 2,
                      // Pasted text keeps only what can be dialled; spaces are the grouping.
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+*#,; ]'))],
                      // Keys tapped below keep the cursor where it is.
                      onTapOutside: (_) {},
                      decoration: const InputDecoration.collapsed(hintText: null),
                    ),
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

/// The sheet's grab handle: tap or drag down to hide the keys.
class _Handle extends StatelessWidget {
  const _Handle({required this.onHide});
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // The dialpad pill is the accessible way to hide the keys.
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onHide();
      },
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) <= 0) return;
        HapticFeedback.lightImpact();
        onHide();
      },
      child: SizedBox(
        height: _sideMargin, // as deep as the side margin, so the sheet corners stay concentric
        width: double.infinity,
        child: Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: context.palette.textSecondary.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey, required this.onLongPress, required this.keyHeight});
  final double keyHeight;

  final ValueChanged<String> onKey;
  final ValueChanged<String> onLongPress;

  static const _keys = [
    ('1', 'VM'),
    ('2', 'ABC'),
    ('3', 'DEF'),
    ('4', 'GHI'),
    ('5', 'JKL'),
    ('6', 'MNO'),
    ('7', 'PQRS'),
    ('8', 'TUV'),
    ('9', 'WXYZ'),
    ('*', ','),
    ('0', '+'),
    ('#', ';'),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _sideMargin),
      child: Column(
        spacing: _gap,
        children: [
          for (var row = 0; row < 4; row++)
            Row(
              spacing: _gap,
              children: [
                for (final (digit, letters) in _keys.sublist(row * 3, row * 3 + 3))
                  Expanded(
                    child: _Pill(
                      height: keyHeight,
                      label: switch (digit) {
                        '0' => context.l10n.keypadZeroHint,
                        '1' => context.l10n.keypadVoicemailHint,
                        '2' || '3' || '4' || '5' || '6' || '7' || '8' || '9' => context.l10n.keypadDigitHint(digit),
                        _ => digit,
                      },
                      onTap: null,
                      onDown: () => onKey(digit),
                      onLongPress: () => onLongPress(digit),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // ColorOS keeps the letters snug under the digit: each moves half the
                          // way, painted only, so the key's layout and centring don't change.
                          Transform.translate(
                            offset: Offset(0, letters.isEmpty ? 0 : _letterPull / 2),
                            child: Text(
                              digit,
                              style: TextStyle(
                                fontSize: digit == '*' ? 34 : 30,
                                height: 1.1,
                                fontWeight: FontWeight.w500,
                                color: context.palette.textPrimary,
                              ),
                            ),
                          ),
                          if (letters == 'VM')
                            Transform.translate(
                              offset: const Offset(0, -_letterPull / 2),
                              child: Icon(Icons.voicemail_rounded, size: 16, color: context.palette.textSecondary),
                            )
                          else if (letters.isNotEmpty)
                            Transform.translate(
                              offset: const Offset(0, -_letterPull / 2),
                              child: ValueListenableBuilder(
                                valueListenable: DialerPrefs.instance.keypadLatin,
                                builder: (context, showLatin, _) => Text(
                                  keyLetters(digit, letters, context.l10n.localeName, showLatin: showLatin),
                                  maxLines: 1,
                                  style: TextStyle(fontSize: 12.5, color: context.palette.textSecondary),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// One flat stadium key; the digits and the dialpad, call and delete buttons all use it.
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.height,
    required this.label,
    required this.onTap,
    required this.child,
    this.onDown,
    this.onLongPress,
    this.color = OneUITheme.surfacePill,
    this.lit = false,
  });

  final double height;
  final String label;
  final VoidCallback? onTap;

  /// Fires on touch-down instead of [onTap] (digit keys): a tap only counts on release, after
  /// winning the gesture arena, so quick or rolling presses dropped digits.
  final VoidCallback? onDown;
  final VoidCallback? onLongPress;
  final Color color;

  /// Lit like the call screen's solid buttons: shaded body, coloured glow, light from below.
  final bool lit;
  final Widget child;

  static final _look = Listenable.merge([OneUIEffectsController.instance, DialerPrefs.instance.simpleKeypad]);

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    enabled: onTap != null || onDown != null,
    excludeSemantics: true,
    // Screen readers activate without a touch-down.
    onTap: onDown,
    child: Listener(
      onPointerDown: onDown == null ? null : (_) => onDown!(),
      child: ListenableBuilder(
        listenable: _look,
        builder: (context, _) {
          final fx = OneUIEffectsController.instance;
          if (lit) return LitButton(color: color, shape: const StadiumBorder(), child: _ink());
          // White glass keys in light mode press dark.
          final light = context.palette.isLight;
          // Simple keypad: no body, only the press highlight.
          if (DialerPrefs.instance.simpleKeypad.value) return _ink(light: light);
          return PressGlow(
            // Below full visual effects light mode is flat One UI: no shadows.
            shadows: context.palette.isLight && fx.isFull ? OneUIPalette.lightGlassShadow : null,
            child: fx.isFull
                // The nav bar's call glass without its backdrop blur (a save layer per key), rasterized
                // once so presses and the sheet's slide only draw an image.
                ? CallBodyArtwork(
                    radius: height / 2,
                    glow: kMainGlassGlow,
                    opacity: mainGlass(context, classicOpacity: .75).opacity,
                    edges: mainGlass(context).edges,
                    child: _ink(light: light),
                  )
                // Below full: a flat One UI key, translucent over the sheet when reduced, solid when off.
                : _ink(
                    fill: fx.oneUIFill(light: light),
                    light: light,
                  ),
          );
        },
      ),
    ),
  );

  Widget _ink({Color fill = Colors.transparent, bool light = false}) => Material(
    color: fill,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      splashColor: light ? Colors.black.withValues(alpha: 0.05) : Colors.white.withValues(alpha: 0.08),
      highlightColor: light ? Colors.black.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.15),
      child: SizedBox(
        height: height,
        child: Center(
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        ),
      ),
    ),
  );
}

class _CallRow extends StatelessWidget {
  const _CallRow({
    required this.keyHeight,
    required this.callKey,
    required this.sims,
    required this.onHide,
    required this.onCall,
    required this.onBackspace,
    required this.onClear,
    required this.onPasteAny,
    required this.onPaste,
  });

  final double keyHeight;
  final GlobalKey callKey;

  /// One Call key per SIM (the `buttons` SIM choice); empty for a single Call key.
  final List<SimCard> sims;
  final VoidCallback onHide;
  final void Function([String? simId])? onCall;
  final VoidCallback onBackspace;

  /// Holding Delete; null while the keypad is empty, when it does [onPasteAny] instead.
  final VoidCallback? onClear;
  final VoidCallback onPasteAny;

  /// Makes Delete the Paste key, while the keypad is empty and a number was copied.
  final VoidCallback? onPaste;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _sideMargin),
      child: Row(
        spacing: _gap,
        children: [
          Expanded(
            child: _Pill(
              height: keyHeight,
              label: context.l10n.hideKeypad,
              onTap: onHide,
              child: Icon(Icons.dialpad_rounded, color: context.palette.textPrimary, size: 30),
            ),
          ),
          if (sims.isEmpty)
            Expanded(
              child: _Pill(
                key: callKey,
                height: keyHeight,
                label: context.l10n.call,
                color: context.palette.green,
                lit: true,
                onTap: onCall,
                child: const ImageIcon(AssetImage('assets/icons/handset.png'), color: Colors.white, size: 34),
              ),
            )
          else
            // Samsung's dual-SIM keys, numbered by slot: twice the Call key's room, so the
            // bottom row is four equal pills instead of two squeezed into one.
            Expanded(
              flex: 2,
              child: Row(
                spacing: _gap,
                children: [
                  for (final (i, sim) in sims.take(2).indexed)
                    Expanded(
                      child: _Pill(
                        height: keyHeight,
                        label: context.l10n.callWithSim('${i + 1}', sim.label),
                        color: context.palette.green,
                        lit: true,
                        onTap: onCall == null ? null : () => onCall!(sim.id),
                        // The SIM number sits where the return-to-call glyph's waves do, in the
                        // handset's empty top-right corner, so the handset stays centred.
                        child: SizedBox.square(
                          dimension: 30,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              const ImageIcon(AssetImage('assets/icons/handset.png'), color: Colors.white, size: 30),
                              Positioned(
                                top: -5,
                                right: -3,
                                child: Text(
                                  '${i + 1}',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    height: 1,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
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
          Expanded(
            child: _Pill(
              height: keyHeight,
              label: onPaste != null
                  ? context.l10n.pasteCopiedNumber
                  : onClear == null
                  ? context.l10n.keypadPasteHint
                  : context.l10n.keypadDeleteHint,
              onTap: onPaste ?? onBackspace,
              onLongPress: onPaste == null ? onClear ?? onPasteAny : null,
              child: _DeletePasteGlyph(paste: onPaste != null, height: keyHeight),
            ),
          ),
        ],
      ),
    );
  }
}

final _numberLike = RegExp(r'^(tel:)?\+?[0-9\s().\-/]+$', caseSensitive: false);

/// The number in [text] (its digits, and a leading +) when the whole text is a phone number,
/// as "+92 300 123-4567" or "(0300) 1234567" are; null for anything else, so words never paste.
@visibleForTesting
String? phoneNumberIn(String text) {
  final trimmed = _plain(text).trim();
  if (!_numberLike.hasMatch(trimmed)) return null;
  final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
  // 3 covers short numbers (112); 15 is the longest E.164 number.
  if (digits.length < 3 || digits.length > 15) return null;
  return (trimmed.replaceFirst(RegExp('^tel:', caseSensitive: false), '').startsWith('+') ? '+' : '') + digits;
}

/// A phone number within a longer text, on one line.
final _numberInside = RegExp(r'\+?\(?[0-9][0-9 \u00a0().\-/]{5,}[0-9]');

final _arabicDigit = RegExp('[\u0660-\u0669\u06f0-\u06f9]');

/// Arabic, Persian and Urdu digits as 0 to 9, one for one, so places in the text stay the same.
String _westernDigits(String text) => text.replaceAllMapped(_arabicDigit, (m) => '${m[0]!.codeUnitAt(0) & 0xf}');

/// Copied text as [phoneNumberIn] reads it: other scripts' digits and typographic dashes as the plain
/// ones (a number broken at a long dash would paste only its end), without direction marks.
String _plain(String text) =>
    _westernDigits(text).replaceAll(_directionMarks, '').replaceAll(RegExp('[\u2010-\u2015\u2212]'), '-');

/// The chip or Paste key was tapped and no number came of it, although Android had found one. Says how
/// the text was made up, never what it said: how many characters and digits, digits our matching
/// doesn't know (Hindi ones, say), and which punctuation stood between them.
class PasteFailed implements Exception {
  PasteFailed(this.from, this.text);
  final String from;
  final String? text;

  static final _mark = RegExp(r'[\p{P}\p{Z}\p{C}\p{Sm}]', unicode: true);
  static final _otherDigit = RegExp(r'(?![0-9])\p{Nd}', unicode: true);

  @override
  String toString() {
    if (text == null) return 'PasteFailed from $from: Android gave no text';
    final plain = _westernDigits(text!);
    final marks = {for (final m in _mark.allMatches(plain)) m[0]!.runes.first}.take(8);
    return 'PasteFailed from $from: ${plain.length} characters, '
        '${RegExp('[0-9]').allMatches(plain).length} digits, ${_otherDigit.allMatches(plain).length} other digits, '
        'marks ${marks.map((m) => 'U+${m.toRadixString(16).padLeft(4, '0').toUpperCase()}').join(' ')}';
  }
}

/// Direction marks some apps copy around a number; they'd hide it from [phoneNumberIn].
final _directionMarks = RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]');

/// The number the chip and Paste key take from [text]: at least 7 digits, so a copied login code
/// isn't one. [inside] also finds it within a message, for text Android says holds one.
@visibleForTesting
String? copiedNumber(String text, {bool inside = false}) {
  final clean = _plain(text);
  for (final part in [clean, if (inside) ..._numberInside.allMatches(clean).map((m) => m[0]!)]) {
    if (phoneNumberIn(part) case final number? when number.replaceFirst('+', '').length >= 7) return number;
  }
  return null;
}

/// The sheet's frosted backing: Calls blurred behind the keys, and a solid backing with
/// visual effects off. Switches live.
/// The sheet behind the keys: the page grey in light mode, the card grey in dark mode, or (with the
/// soft and bold dark glass) that grey halfway to black, so the half-strength keys still stand out.
Color _sheetColor(BuildContext context) {
  final palette = context.palette;
  if (palette.isLight) return palette.page;
  final fx = OneUIEffectsController.instance;
  if (!fx.isFull || fx.glassStyle == 'classic') return palette.card;
  return Color.lerp(palette.card, Colors.black, .5)!;
}

/// The keypad sheet's rise: the floating menu's height spring (~2% past its size, then back; the sheet swells half that).
const _sheetSwellDuration = Duration(milliseconds: 600);
final _sheetSpring = SpringDescription.withDampingRatio(mass: 1, stiffness: 370, ratio: .77);
final _sheetSwell = GlassSpringCurve(_sheetSpring, _sheetSwellDuration);

/// How far a sheet at [v] has swollen past its place, as a share of its height.
double _swellAt(double v) => v > 1 ? (v - 1) / 2 : 0;

/// From where something is down to 0 on [curve], the speed it had fading into the fall, so turning
/// back halfway neither jumps nor stops dead.
class _Drop extends Simulation {
  _Drop(this.from, this.velocity, {required this.seconds, required this.curve, this.hold = 0});

  final double from, velocity, seconds;
  final Curve curve;

  /// Runs at least this long, even once it's down.
  final double hold;

  /// How quickly the old speed fades, in seconds: a third of it is left after this long.
  static const _fade = .025;

  @override
  double x(double time) =>
      (from + velocity * _fade * (1 - exp(-time / _fade))) * (1 - curve.transform(min(1, time / seconds)));

  @override
  double dx(double time) => (x(time + .001) - x(time)) / .001;

  @override
  bool isDone(double time) => time >= max(hold, seconds);
}

/// [simulation], begun [delay] seconds late.
class _Late extends Simulation {
  _Late(this.simulation, this.delay);

  final Simulation simulation;
  final double delay;

  @override
  double x(double time) => simulation.x(max(0, time - delay));

  @override
  double dx(double time) => time < delay ? 0 : simulation.dx(time - delay);

  @override
  bool isDone(double time) => time >= delay && simulation.isDone(time - delay);
}

/// The Delete key's glyph, rolling up out of the key as Paste rolls in under it, on the sheet's spring.
/// The two pass each other, so the key is never empty, even as a tap on Paste brings Delete back.
class _DeletePasteGlyph extends StatelessWidget {
  const _DeletePasteGlyph({required this.paste, required this.height});

  final bool paste;
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final delete = Icon(Icons.backspace_rounded, color: palette.textPrimary, size: 30);
    final clipboard = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.content_paste_rounded, color: palette.green, size: 24),
        Text(
          context.l10n.paste,
          maxLines: 1,
          style: TextStyle(fontSize: 12.5, height: 1.2, color: palette.textSecondary),
        ),
      ],
    );
    // [away] from the middle: 1 is gone above the key, -1 not yet in from below. The key clips both.
    Widget roll(double away, Widget glyph) => Transform.translate(
      offset: Offset(0, -away * height * .7),
      child: Transform.scale(
        scale: 1 - .25 * away.abs(),
        child: Opacity(
          opacity: 1 - away * away,
          child: FittedBox(fit: BoxFit.scaleDown, child: glyph),
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(end: paste ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : _sheetSwellDuration,
      curve: _sheetSwell,
      // One size for both, so neither glyph is scaled to fit the other.
      builder: (context, t, _) => SizedBox(
        width: 72,
        height: height,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [if (t.abs() < 1) roll(t, delete), if ((t - 1).abs() < 1) roll(t - 1, clipboard)],
        ),
      ),
    );
  }
}

/// Settings › Keypad › Copied numbers › Chip: offers the copied number over the Calls list. It
/// springs out from behind the sheet's top edge as the sheet lands, and tucks back behind it before
/// the sheet drops: moving with it would make it look like part of the dialpad.
class _PasteChip extends StatefulWidget {
  const _PasteChip({
    super.key,
    required this.shown,
    required this.sheetOpen,
    required this.sheetHeight,
    required this.sheet,
    required this.onTap,
  });

  final bool shown;
  final bool sheetOpen;
  final double sheetHeight;

  /// [_KeypadScreenState._sheet].
  final AnimationController sheet;
  final VoidCallback onTap;

  @override
  State<_PasteChip> createState() => _PasteChipState();
}

class _PasteChipState extends State<_PasteChip> with SingleTickerProviderStateMixin {
  static final _spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 420, ratio: .7);

  /// How long after the sheet it starts out, in seconds: the sheet is about three quarters up.
  static const _after = .11;

  /// 0 behind the sheet's edge, 1 out, a little past it on the spring.
  late final _out = AnimationController.unbounded(vsync: this);

  /// Out, or on the way; false while it tucks back.
  bool _up = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _go();
  }

  @override
  void didUpdateWidget(_PasteChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _go();
  }

  void _go() {
    if (widget.shown == _up) return;
    _up = widget.shown;
    if (MediaQuery.disableAnimationsOf(context)) {
      _out.value = _up ? 1 : 0;
    } else if (_up) {
      final sheet = widget.sheet;
      final risen = (sheet.lastElapsedDuration ?? Duration.zero).inMilliseconds / 1000;
      _out.animateWith(
        _Late(
          SpringSimulation(_spring, _out.value, 1, _out.velocity, snapToEnd: true),
          sheet.isAnimating && _out.value <= 0 ? max(0, _after - risen) : 0,
        ),
      );
    } else {
      _out.animateWith(
        _Drop(_out.value, _out.velocity, seconds: widget.sheetOpen ? .22 : .13, curve: Curves.easeIn, hold: .4),
      );
    }
  }

  @override
  void dispose() {
    _out.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: AnimatedBuilder(
      animation: Listenable.merge([widget.sheet, _out]),
      builder: (context, _) {
        final sheet = widget.sheet.value;
        final edge = widget.sheetHeight * (min(1, sheet) + _swellAt(sheet));
        return Stack(
          clipBehavior: Clip.none,
          children: [
            // While it leaves and a moment after, its place still takes taps: one meant for the chip as
            // its time runs out must not land on the call under it, which could dial.
            if (!_up && _out.isAnimating)
              Positioned(
                left: _sideMargin,
                right: _sideMargin,
                bottom: widget.sheetHeight + _chipGap,
                height: _chipHeight,
                child: const AbsorbPointer(),
              ),
            // Hidden: no glass, so no blur to pay for.
            if (_out.value > 0)
              Positioned(
                left: _sideMargin,
                right: _sideMargin,
                bottom: edge + lerpDouble(-_chipHeight - _chipGap, _chipGap, _out.value)!,
                height: _chipHeight,
                child: Center(
                  child: AbsorbPointer(
                    absorbing: !_up,
                    child: ExcludeSemantics(excluding: !_up, child: _chip(context)),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _chip(BuildContext context) => Semantics(
    button: true,
    liveRegion: true,
    label: context.l10n.pasteCopiedNumber,
    excludeSemantics: true,
    onTap: widget.onTap,
    child: _ChipGlass(
      child: Material(
        type: MaterialType.transparency,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: Container(
            height: _chipHeight,
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [
                Icon(Icons.content_paste_rounded, size: 22, color: context.palette.green),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      context.l10n.pasteCopiedNumber,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -.2,
                        color: context.palette.textPrimary,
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

/// The floating menu's glass as a pill: denser than the header buttons', so the words read over a call.
class _ChipGlass extends StatelessWidget {
  const _ChipGlass({required this.child});

  static const double _radius = _chipHeight / 2;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OneUIEffectsController.instance,
    builder: (context, _) {
      final fx = OneUIEffectsController.instance;
      final light = context.palette.isLight;
      Widget body = ColoredBox(
        color: !fx.isFull
            ? fx.oneUIFill(light: light)
            : light
            ? const Color(0x4DFFFFFF)
            : const Color(0xE6000000),
        child: fx.isFull
            ? CallBodyArtwork(
                radius: _radius,
                glow: kMainGlassGlow,
                opacity: mainGlass(context).opacity,
                edges: mainGlass(context).edges,
                child: const SizedBox.expand(),
              )
            : const SizedBox.expand(),
      );
      if (!fx.isOff) {
        body = BackdropFilter.grouped(
          filter: ImageFilter.blur(sigmaX: fx.blurSigma, sigmaY: fx.blurSigma),
          child: body,
        );
      }
      return PressGlow(
        shadows: light && fx.isFull && !fx.liquidControls ? OneUIPalette.lightMenuShadow : null,
        child: Stack(
          children: [
            Positioned.fill(
              child: fx.liquidControls
                  ? liquidBody(context, radius: _radius)
                  : ClipRSuperellipse(borderRadius: BorderRadius.circular(_radius), child: body),
            ),
            child,
          ],
        ),
      );
    },
  );
}

/// The end of the sheet's rise: while [_sheetSpring] runs past 1 the contents grow from the
/// bottom by that much and the sheet's top edge rises with them, so the sheet swells upwards
/// like the floating menu instead of lifting off the screen's bottom. Laid out at the swollen
/// height (the blur above isn't under the scale); the contents scale on their own layer.
class _Swell extends StatelessWidget {
  const _Swell({required this.sheet, required this.child});
  final Animation<double> sheet;
  final Widget child;

  // Always wrapped (identity at rest), so the contents keep their state as it starts and ends.
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: sheet,
    builder: (context, child) => _SwellLayout(swell: _swellAt(sheet.value), child: child!),
    child: RepaintBoundary(child: child),
  );
}

/// Lays [child] out at its own size, then grows its box upwards by [swell] of that height and
/// scales the child by 1 + [swell] about its bottom centre to fill it.
class _SwellLayout extends SingleChildRenderObjectWidget {
  const _SwellLayout({required this.swell, required super.child});
  final double swell;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSwell(swell);

  @override
  void updateRenderObject(BuildContext context, _RenderSwell renderObject) => renderObject.swell = swell;
}

class _RenderSwell extends RenderProxyBox {
  _RenderSwell(this._swell);
  double _swell;
  set swell(double value) {
    if (value == _swell) return;
    _swell = value;
    markNeedsLayout();
  }

  double get _scale => 1 + _swell;

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    final natural = child!.size;
    size = constraints.constrain(Size(natural.width, natural.height * _scale));
  }

  Matrix4 get _transform {
    final natural = child!.size;
    // Bottom centre stays put; everything above it grows.
    final pivot = Offset(natural.width / 2, size.height);
    return Matrix4.identity()
      ..translateByDouble(pivot.dx, pivot.dy, 0, 1)
      ..scaleByDouble(_scale, _scale, 1, 1)
      ..translateByDouble(-pivot.dx, -natural.height, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      super.paint,
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => result.addWithPaintTransform(
    transform: _transform,
    position: position,
    hitTest: (result, position) => super.hitTestChildren(result, position: position),
  );

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) => transform.multiply(_transform);
}

class _Frosted extends StatelessWidget {
  const _Frosted({required this.builder});
  final Widget Function(bool blur) builder;

  @override
  Widget build(BuildContext context) {
    final fx = OneUIEffectsController.instance;
    return ListenableBuilder(
      listenable: fx,
      builder: (context, _) {
        if (fx.isOff) return builder(false);
        return BackdropFilter.grouped(
          filter: ImageFilter.blur(sigmaX: fx.blurSigma, sigmaY: fx.blurSigma),
          child: builder(true),
        );
      },
    );
  }
}

/// An unsaved number from Recents, searchable on the keypad like a contact. Named as its Recents
/// row is: by the network's caller name when there's one, else by the number.
class RecentNumber extends T9Entry {
  RecentNumber(this.call)
    : super(name: callerText(call), numbers: [call.number], shownNumbers: [shownNumber(call.number, call.formatted)]);

  /// Its newest call, whose details page the (i) opens.
  final CallLogEntry call;
}

/// The keypad's results for [number]: contacts first, then the unsaved numbers from Recents.
/// Searched apart, since an unsaved number is named by its digits and would rank as a name match.
List<T9Match> keypadMatches(String number, List<DialerContact> contacts, List<CallLogEntry> calls) => [
  ...t9Search(number, contacts),
  ...t9Search(number, recentNumbers(calls)),
];

/// Recents' numbers that aren't saved, newest first, once each; hidden numbers and calls
/// through other apps left out.
@visibleForTesting
List<RecentNumber> recentNumbers(List<CallLogEntry> calls) {
  final seen = <String>{};
  return [
    for (final c in calls)
      if (!c.isPrivate && !c.isApp && c.number.isNotEmpty)
        if (numberKey(c.number) case final key when key.isNotEmpty && seen.add(key))
          if (ContactsRepository.instance.contactFor(c.number) == null) RecentNumber(c),
  ];
}
