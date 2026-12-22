import 'package:flutter/material.dart';

import '../../core/prefs/dialer_prefs.dart';
import '../../core/telecom/call_info.dart';
import '../../core/telecom/telecom_bridge.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/choice_row.dart';
import '../../widgets/cos_subpage.dart';
import '../../widgets/one_ui_group_card.dart';
import '../../widgets/showcase_picker.dart';
import '../keypad/keypad_screen.dart' show keypadTwoCallButtons;
import '../keypad/speed_dial_screen.dart';
import 'settings_screen.dart' show openSystemSetting;

/// Settings › Making calls › Quick calling: what a tap on a row in Calls or Contacts does, and the
/// quick-call options (call button, swipe).
class DialingSettingsScreen extends StatefulWidget {
  const DialingSettingsScreen({super.key});

  @override
  State<DialingSettingsScreen> createState() => _DialingSettingsScreenState();
}

class _DialingSettingsScreenState extends State<DialingSettingsScreen> {
  final _tapKey = GlobalKey();
  final _swipeKey = GlobalKey();
  final _buttonKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final prefs = DialerPrefs.instance;
    final l10n = context.l10n;
    return CosSubpage(
      title: l10n.quickCalling,
      children: [
        // What a row in Calls or Contacts does; the call options are off by default. An option a
        // tap that calls would only repeat is greyed, saying why ([DialerPrefs.tapCalls]).
        // Beta: each style picker shows while its option is on (docs/beta-only.md).
        ListenableBuilder(
          listenable: Listenable.merge([prefs.recentTap, prefs.rowCallButton, prefs.swipeToCall]),
          builder: (context, _) => Column(
            children: [
              OneUIGroupCard(
                items: [
                  choiceRow(
                    context,
                    title: l10n.tapRecentCall,
                    subtitle: l10n.tapRecentCallSubtitle,
                    anchor: _tapKey,
                    value: prefs.recentTap,
                    labels: {'details': l10n.openDetails, 'dial': l10n.writeInKeypad, 'call': l10n.call},
                    onPick: prefs.setRecentTap,
                  ),
                  switchRow(
                    l10n.rowCallButton,
                    prefs.rowCallButton,
                    prefs.setRowCallButton,
                    subtitle: prefs.tapCalls ? l10n.tapAlreadyCalls : l10n.rowCallButtonSubtitle,
                    enabled: !prefs.tapCalls,
                  ),
                  if (prefs.rowCallButton.value && !prefs.tapCalls)
                    choiceRow(
                      context,
                      title: l10n.callButtonStyle,
                      anchor: _buttonKey,
                      value: prefs.callButtonStyle,
                      labels: {'tint': l10n.callButtonTint, 'glyph': l10n.callButtonGlyph, 'lit': l10n.callButtonLit},
                      onPick: prefs.setCallButtonStyle,
                    ),
                ],
              ),
              OneUIGroupCard(
                items: [
                  switchRow(
                    l10n.swipeToCall,
                    prefs.swipeToCall,
                    prefs.setSwipeToCall,
                    subtitle: l10n.swipeToCallSubtitle,
                  ),
                  if (prefs.swipeToCall.value)
                    choiceRow(
                      context,
                      title: l10n.swipeStyle,
                      anchor: _swipeKey,
                      value: prefs.swipeStyle,
                      labels: {'pill': l10n.swipeStylePill, 'flat': l10n.swipeStyleFlat},
                      onPick: prefs.setSwipeStyle,
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Settings › Making calls › SIM cards: which SIM calls use on a dual SIM phone, over Android's
/// own default, and whether the keypad offers one Call button per SIM when calls ask.
class SimSettingsScreen extends StatefulWidget {
  const SimSettingsScreen({super.key});

  /// The choices for [DialerPrefs.simChoice]; Settings shows the picked one as the row's value.
  /// [perAction] adds `calls` (same as keypad and contacts) for the tap and swipe rows.
  static Map<String, String> choiceLabels(AppLocalizations l10n, List<SimCard> sims, {bool perAction = false}) => {
    if (perAction) 'calls': l10n.sameAsKeypad,
    'phone': l10n.simSameAsPhone,
    'menu': l10n.askEveryTime,
    'recent': l10n.useRecentSim,
    for (final sim in sims) 'sim:${sim.id}': l10n.alwaysSim(sim.label),
  };

  @override
  State<SimSettingsScreen> createState() => _SimSettingsScreenState();
}

class _SimSettingsScreenState extends State<SimSettingsScreen> with WidgetsBindingObserver {
  final _simKey = GlobalKey();
  final _tapSimKey = GlobalKey();
  final _swipeSimKey = GlobalKey();
  List<SimCard> _sims = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Android's SIM settings: its default may have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final sims = await TelecomBridge.instance.getSims();
    if (mounted) setState(() => _sims = sims);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = DialerPrefs.instance;
    final l10n = context.l10n;
    final phoneDefault = _sims.where((s) => s.isDefault).firstOrNull;
    return CosSubpage(
      title: l10n.simCards,
      children: [
        // One row per way of calling, so "Ask every time" never seems to cover a swipe it doesn't.
        // The tap and swipe rows stay, greyed with the reason, while those options don't call
        // (Settings › Quick calling).
        ListenableBuilder(
          listenable: Listenable.merge([prefs.recentTap, prefs.swipeToCall]),
          builder: (context, _) => OneUIGroupCard(
            items: [
              choiceRow(
                context,
                title: l10n.keypadAndContacts,
                anchor: _simKey,
                value: prefs.simChoice,
                labels: SimSettingsScreen.choiceLabels(l10n, _sims),
                onPick: prefs.setSimChoice,
              ),
              choiceRow(
                context,
                title: l10n.tapRecentCall,
                subtitle: prefs.tapCalls ? null : l10n.tapSimUnused,
                enabled: prefs.tapCalls,
                anchor: _tapSimKey,
                value: prefs.tapSim,
                labels: SimSettingsScreen.choiceLabels(l10n, _sims, perAction: true),
                onPick: prefs.setTapSim,
              ),
              choiceRow(
                context,
                title: l10n.swipeToCallSim,
                subtitle: prefs.swipeToCall.value ? null : l10n.swipeSimUnused,
                enabled: prefs.swipeToCall.value,
                anchor: _swipeSimKey,
                value: prefs.swipeSim,
                labels: SimSettingsScreen.choiceLabels(l10n, _sims, perAction: true),
                onPick: prefs.setSwipeSim,
              ),
            ],
          ),
        ),
        OneUIGroupCard(
          items: [
            OneUIGroupItem(
              title: l10n.phoneDefaultSim,
              value: phoneDefault?.label ?? l10n.askEveryTime,
              onTap: () => openSystemSetting(context, 'sim'),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Text(l10n.simRulesHint, style: TextStyle(fontSize: 13, color: context.palette.textSecondary)),
        ),
      ],
    );
  }
}

/// Settings › Making calls › Keypad: the keypad's own choices, apart from SIM cards.
class KeypadSettingsScreen extends StatefulWidget {
  const KeypadSettingsScreen({super.key});

  @override
  State<KeypadSettingsScreen> createState() => _KeypadSettingsScreenState();
}

class _KeypadSettingsScreenState extends State<KeypadSettingsScreen> {
  List<SimCard> _sims = const [];

  /// [DialerPrefs.simpleKeypad] as the picker's value; only this page changes it.
  final _style = ValueNotifier(DialerPrefs.instance.simpleKeypad.value ? 'simple' : 'buttons');

  @override
  void dispose() {
    _style.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    TelecomBridge.instance.getSims().then((s) {
      if (mounted) setState(() => _sims = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final prefs = DialerPrefs.instance;
    final l10n = context.l10n;
    final dual = _sims.length > 1;
    return CosSubpage(
      title: l10n.keypadSettings,
      children: [
        ShowcasePicker(
          value: _style,
          onPick: (v) {
            _style.value = v;
            prefs.setSimpleKeypad(v == 'simple');
          },
          options: [
            ShowcaseOption(
              value: 'buttons',
              label: l10n.keypadStyleButtons,
              preview: const _KeypadPreview(simple: false),
            ),
            ShowcaseOption(value: 'simple', label: l10n.keypadStyleSimple, preview: const _KeypadPreview(simple: true)),
          ],
        ),
        // Shows what the keypad does now, including before it's been chosen ([keypadTwoCallButtons]).
        ListenableBuilder(
          listenable: Listenable.merge([prefs.keypadSimButtons, prefs.simChoice, prefs.keypadPaste]),
          builder: (context, _) => OneUIGroupCard(
            items: [
              switchRow(
                l10n.keypadSimButtons,
                ValueNotifier(keypadTwoCallButtons(_sims)),
                prefs.setKeypadSimButtons,
                subtitle: dual ? l10n.keypadSimButtonsSubtitle : l10n.keypadSimButtonsOneSim,
                enabled: dual,
              ),
              OneUIGroupItem(
                title: l10n.copiedNumbers,
                value: CopiedNumbersScreen.labels(l10n)[prefs.keypadPaste.value],
                onTap: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CopiedNumbersScreen())),
              ),
              OneUIGroupItem(
                title: l10n.speedDial,
                onTap: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SpeedDialScreen())),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Settings › Keypad › Copied numbers: what the empty keypad does with a copied phone number.
class CopiedNumbersScreen extends StatefulWidget {
  const CopiedNumbersScreen({super.key});

  /// The choices for [DialerPrefs.keypadPaste]; Settings › Keypad shows the picked one as the row's value.
  static Map<String, String> labels(AppLocalizations l10n) => {
    'chip': l10n.pasteChip,
    'key': l10n.pasteKey,
    'auto': l10n.pasteAuto,
  };

  @override
  State<CopiedNumbersScreen> createState() => _CopiedNumbersScreenState();
}

class _CopiedNumbersScreenState extends State<CopiedNumbersScreen> with SingleTickerProviderStateMixin {
  final _hideKey = GlobalKey();

  /// [DialerPrefs.keypadPaste] as the picker's value; only this page changes it.
  final _paste = ValueNotifier(DialerPrefs.instance.keypadPaste.value ?? DialerPrefs.keypadPastes.first);

  /// The previews' shared clock, so the three tell the same story side by side.
  late final _story = AnimationController(vsync: this, duration: const Duration(milliseconds: 4200));
  bool? _still;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still == _still) return;
    _still = still;
    _play();
  }

  /// Twice through, then up to the frame that shows what each choice does: motion that never ends
  /// would only distract (and drain). Picking a choice plays it again.
  Future<void> _play() async {
    if (_still!) {
      _story.value = _KeypadPreview.rest;
      return;
    }
    await _story.repeat(count: 2);
    if (!mounted) return;
    _story.value = 0;
    await _story.animateTo(_KeypadPreview.rest);
  }

  @override
  void dispose() {
    _story.dispose();
    _paste.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = DialerPrefs.instance;
    final l10n = context.l10n;
    return CosSubpage(
      title: l10n.copiedNumbers,
      children: [
        ShowcasePicker(
          value: _paste,
          footnote: l10n.copiedNumbersNote,
          onPick: (v) {
            _paste.value = v;
            prefs.setKeypadPaste(v);
            _play();
          },
          options: [
            for (final MapEntry(key: value, value: label) in CopiedNumbersScreen.labels(l10n).entries)
              ShowcaseOption(
                value: value,
                label: label,
                preview: AnimatedBuilder(
                  animation: _story,
                  builder: (context, _) =>
                      _KeypadPreview(simple: prefs.simpleKeypad.value, paste: value, at: _story.value),
                ),
              ),
          ],
        ),
        // Auto-paste shows nothing to hide.
        ListenableBuilder(
          listenable: Listenable.merge([_paste, prefs.pasteHide]),
          builder: (context, _) => _paste.value == 'auto'
              ? const SizedBox.shrink()
              : OneUIGroupCard(
                  items: [
                    choiceRow(
                      context,
                      title: l10n.pasteHideAfter,
                      subtitle: prefs.pasteHide.value == 'never' ? null : l10n.pasteHideAfterNote,
                      anchor: _hideKey,
                      value: prefs.pasteHide,
                      labels: {
                        for (final v in DialerPrefs.pasteHides)
                          v: v == 'never' ? l10n.autoDeleteNever : l10n.secondsCount(int.parse(v)),
                      },
                      onPick: prefs.setPasteHide,
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// A [PhonePreview] of the keypad sheet over the Calls list: keys on their pills, or [simple] bare.
/// With [paste] (a [DialerPrefs.keypadPastes]) it plays what that does with a copied number, [at] 0
/// to 1: the keypad rises, the number is offered and tapped (or just filled in), the keypad drops.
class _KeypadPreview extends StatelessWidget {
  const _KeypadPreview({required this.simple, this.paste, this.at = rest});

  final bool simple;
  final String? paste;
  final double at;

  /// The keypad is up and the number offered, but not tapped yet.
  static const rest = .42;

  static const _keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '*', '0', '#'];

  /// The sheet: its padding, five rows of keys and the gaps between them.
  static const double _sheetHeight = 12 + 17 * 5 + 4 * 4 + 16;

  /// How far [at] is from [start] to [end], 0 to 1.
  double _part(double start, double end, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((at - start) / (end - start)).clamp(0.0, 1.0));

  // Left to right in every language, as the keypad itself is; Settings turns around in Arabic.
  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.ltr, child: _phone(context));

  Widget _phone(BuildContext context) {
    final up = paste == null ? 1.0 : _part(0, .1) - _part(.92, 1, Curves.easeInCubic);
    // Offered, tapped, and gone again as the number takes its place.
    final isKey = paste == 'key';
    final morph = isKey ? _part(.2, .3, Curves.easeOutBack) - _part(.6, .7, Curves.easeOutBack) : 0.0;
    final typed = switch (paste) {
      'auto' => _part(.2, .26),
      'chip' || 'key' => _part(.6, .66),
      _ => 0.0,
    };
    // The chip springs out from behind the keypad's edge as it lands, and tucks back once tapped.
    final out = _part(.05, .14, Curves.easeOutBack) - _part(.63, .68, Curves.easeIn);
    final number = typed * (1 - _part(.88, .94));
    final tap = _part(.5, .56) - _part(.58, .64);
    final green = context.palette.green;

    Widget key(Widget child, {Color? color}) => Container(
      height: 17,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        color: color ?? (simple ? null : Colors.white.withValues(alpha: .13)),
        shape: const StadiumBorder(),
      ),
      child: child,
    );
    Widget row(List<Widget> keys) => Row(
      children: [
        for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(width: 5), Expanded(child: k)],
      ],
    );
    Widget bar(double width) => Container(
      width: width,
      height: 4,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(2)),
    );
    // The finger, over what it taps. Taller than a key, so it must not take part in the layout.
    Widget touched(Widget child) => Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        child,
        if (tap > 0)
          Positioned.fill(
            child: OverflowBox(
              minWidth: 0,
              minHeight: 0,
              maxWidth: 24,
              maxHeight: 24,
              child: Container(
                width: 24 - 6 * tap,
                height: 24 - 6 * tap,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .45 * tap),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
      ],
    );
    const icon = Color(0xCCFFFFFF);
    // Rolls as the real key does: Delete out at the top, Paste in from below.
    Widget roll(double away, Widget glyph) => Transform.translate(
      offset: Offset(0, -away * 12),
      child: Opacity(opacity: 1 - away * away, child: glyph),
    );
    final delete = key(
      Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (morph.abs() < 1) roll(morph, const Icon(Icons.backspace_outlined, size: 9, color: icon)),
          if ((morph - 1).abs() < 1) roll(morph - 1, Icon(Icons.content_paste_rounded, size: 11, color: green)),
        ],
      ),
    );
    return PhonePreview(
      showCaller: false,
      background: const ColoredBox(color: Colors.black),
      child: Stack(
        children: [
          // The Calls list behind the sheet, giving way to a pasted number.
          Positioned(
            left: 10,
            top: 18,
            child: Opacity(
              opacity: 1 - number,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final w in const <double>[50, 34, 56, 30, 46, 38]) bar(w),
                ],
              ),
            ),
          ),
          if (number > 0)
            Positioned(
              left: 6,
              right: 6,
              top: 24,
              child: Opacity(
                opacity: number,
                child: const FittedBox(
                  child: Text(
                    '0300 1234567',
                    textDirection: TextDirection.ltr,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: 14, height: 1, fontWeight: FontWeight.w500, color: Colors.white),
                  ),
                ),
              ),
            ),
          if (paste == 'chip' && out > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: _sheetHeight * up - 26 + 36 * out,
              child: Center(
                child: touched(
                  Container(
                    height: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: const ShapeDecoration(color: Color(0xFF3A3A3D), shape: StadiumBorder()),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        Icon(Icons.content_paste_rounded, size: 11, color: green),
                        Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(color: icon, borderRadius: BorderRadius.circular(2)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: _sheetHeight * (up - 1),
            child: Container(
              padding: const EdgeInsets.fromLTRB(7, 12, 7, 16),
              decoration: const BoxDecoration(
                color: Color(0xFF161618),
                borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
              ),
              child: Column(
                spacing: 4,
                children: [
                  for (var r = 0; r < 4; r++)
                    row([
                      for (final d in _keys.skip(r * 3).take(3))
                        key(
                          Text(
                            d,
                            textScaler: TextScaler.noScaling,
                            style: const TextStyle(fontSize: 10, height: 1, color: Colors.white),
                          ),
                        ),
                    ]),
                  row([
                    key(const Icon(Icons.dialpad_rounded, size: 10, color: icon)),
                    key(const Icon(Icons.call_rounded, size: 10, color: Colors.white), color: green),
                    isKey ? touched(delete) : delete,
                  ]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
