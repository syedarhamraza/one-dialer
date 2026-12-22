import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:dialer/app/layout.dart';
import 'package:dialer/app/main_shell.dart';
import 'package:dialer/core/crash_reporting.dart';
import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/features/keypad/keypad_screen.dart';
import 'package:dialer/features/recents/call_log.dart';
import 'package:dialer/features/recents/call_log_repository.dart';
import 'package:dialer/features/recents/recents_screen.dart';
import 'package:dialer/features/settings/dialing_settings_screen.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prefs = DialerPrefs.instance;
  final chip = find.text('Paste copied number');
  // The key's own caption; the chip says the whole thing.
  final pasteKey = find.text('Paste');
  final delete = find.byIcon(Icons.backspace_rounded);

  // The phone's clipboard, as CallBridge answers for it.
  late String? copied;
  late bool? phone;
  late int at;
  late int seen;
  late List<String> calls;
  Completer<void>? slowRead;
  PlatformException? refusal;
  final reports = <String>[];
  var sims = <Map<String, Object?>>[];

  void copy(String text, {bool? isPhone = true}) {
    copied = text;
    phone = isPhone;
    at++;
  }

  int reads() => calls.where((c) => c == 'newClipboardText').length;
  int peeks() => calls.where((c) => c == 'peekClipboard').length;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    copied = null;
    phone = null;
    at = 1;
    seen = 0;
    calls = [];
    slowRead = null;
    refusal = null;
    reports.clear();
    onReport = reports.add;
    sims = [];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['com.syedarhamraza.dialer/call_state', 'flutter_contacts']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    messenger.setMockMethodCallHandler(const MethodChannel('com.syedarhamraza.dialer/telecom'), (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getSims':
          return sims;
        case 'formatAsYouType':
          return (call.arguments as Map)['number'];
        case 'peekClipboard':
          if (refusal != null) throw refusal!;
          return copied == null ? null : {'at': at, 'used': seen == at, 'phone': phone};
        case 'newClipboardText':
          await slowRead?.future;
          if (copied == null || seen == at) return null;
          seen = at;
          return copied;
      }
      return null;
    });
  });
  tearDown(() {
    onReport = null;
    prefs.keypadPaste.value = null;
    prefs.pasteHide.value = '10';
    prefs.keypadSimButtons.value = null;
    prefs.simpleKeypad.value = false;
    prefs.visualEffects.value = 'full';
  });

  Future<(ValueNotifier<String>, ValueNotifier<bool>)> pump(
    WidgetTester tester, {
    Size size = const Size(420, 933),
    bool still = false,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final input = ValueNotifier('');
    final open = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: OneUITheme.darkTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still, textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: KeypadScreen(open: open, input: input),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (input, open);
  }

  Future<void> reopen(WidgetTester tester, ValueNotifier<bool> open) async {
    open.value = false;
    await tester.pumpAndSettle();
    open.value = true;
    await tester.pumpAndSettle();
  }

  group('Auto-paste', () {
    testWidgets('fills the empty keypad once per copy, as before', (tester) async {
      copy('0300 1234567');
      prefs.keypadPaste.value = 'auto';
      final (input, open) = await pump(tester);
      expect(input.value, '03001234567');
      expect(peeks(), 0);
      input.value = '';
      await reopen(tester, open);
      expect(input.value, '');
      copy('112');
      await reopen(tester, open);
      expect(input.value, '112');
    });
  });

  testWidgets('Auto-paste does not type when a page over the keypad closes', (tester) async {
    prefs.keypadPaste.value = 'auto';
    final (input, open) = await pump(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    copy('0300 1234567');
    navigator.pop();
    await tester.pumpAndSettle();
    expect(input.value, '');
    await reopen(tester, open);
    expect(input.value, '03001234567');
  });

  testWidgets('nothing touches the clipboard until the setting loads, and Chip is the default', (tester) async {
    copy('0300 1234567');
    final (input, open) = await pump(tester);
    await reopen(tester, open);
    expect(reads() + peeks(), 0);
    await prefs.loadChoices();
    await tester.pumpAndSettle();
    expect(prefs.keypadPaste.value, 'chip');
    expect(chip, findsOneWidget);
    expect(input.value, '');
  });

  test('a choice that no longer exists goes back to Chip', () async {
    await prefs.setKeypadPaste('off');
    await prefs.loadChoices();
    expect(prefs.keypadPaste.value, 'chip');
    await prefs.setKeypadPaste('auto');
    prefs.keypadPaste.value = null; // a fresh launch
    await prefs.loadChoices();
    expect(prefs.keypadPaste.value, 'auto');
  });

  for (final (mode, offer) in [('chip', chip), ('key', pasteKey)]) {
    group(mode, () {
      testWidgets('offers a copied number without reading it, then pastes it once', (tester) async {
        copy('0300 1234567');
        prefs.keypadPaste.value = mode;
        final (input, open) = await pump(tester);
        expect(offer, findsOneWidget);
        expect(find.text('#'), findsOneWidget);
        expect(reads(), 0);
        await tester.tap(offer);
        await tester.pumpAndSettle();
        expect(input.value, '03001234567');
        expect(reads(), 1);
        expect(offer, findsNothing);
        expect(delete, findsOneWidget);
        expect(calls, isNot(contains('placeCall')));
        // Used: not offered again, until something else is copied.
        input.value = '';
        await reopen(tester, open);
        expect(offer, findsNothing);
        copy('0300 7654321');
        await reopen(tester, open);
        expect(offer, findsOneWidget);
      });

      testWidgets('shows only for a phone number, and goes when the clipboard changes', (tester) async {
        prefs.keypadPaste.value = mode;
        final (_, open) = await pump(tester);
        expect(offer, findsNothing);
        copy('see you at six', isPhone: false);
        await reopen(tester, open);
        expect(offer, findsNothing);
        copy('0300 1234567');
        await reopen(tester, open);
        expect(offer, findsOneWidget);
        copied = null;
        await reopen(tester, open);
        expect(offer, findsNothing);
        expect(reads(), 0);
      });

      testWidgets('hides after the chosen time, until the keypad opens again', (tester) async {
        prefs.keypadPaste.value = mode;
        copy('0300 1234567');
        final (input, open) = await pump(tester);
        expect(offer, findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
        expect(offer, findsOneWidget);
        // Typing stops the clock; clearing the digits starts it over.
        input.value = '5';
        await tester.pump(const Duration(seconds: 15));
        input.value = '';
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 8));
        expect(offer, findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(offer, findsNothing);
        input.value = '5';
        await tester.pumpAndSettle();
        input.value = '';
        await tester.pumpAndSettle();
        expect(offer, findsNothing);
        await reopen(tester, open);
        expect(offer, findsOneWidget);
        expect(reads(), 0);
      });

      testWidgets('stays with Never, and for screen readers', (tester) async {
        prefs.keypadPaste.value = mode;
        prefs.pasteHide.value = 'never';
        copy('0300 1234567');
        final (_, open) = await pump(tester);
        await tester.pump(const Duration(minutes: 5));
        await tester.pumpAndSettle();
        expect(offer, findsOneWidget);
        prefs.pasteHide.value = '5';
        tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
          accessibleNavigation: true,
        );
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        await reopen(tester, open);
        await tester.pump(const Duration(minutes: 5));
        await tester.pumpAndSettle();
        expect(offer, findsOneWidget);
      });

      testWidgets('offers a number copied on a page over the open keypad', (tester) async {
        prefs.keypadPaste.value = mode;
        await pump(tester);
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
        await tester.pumpAndSettle();
        copy('0300 1234567');
        navigator.pop();
        await tester.pumpAndSettle();
        expect(offer, findsOneWidget);
        expect(reads(), 0);
      });

      testWidgets('hides while digits are typed and comes back when they go', (tester) async {
        copy('0300 1234567');
        prefs.keypadPaste.value = mode;
        final (input, _) = await pump(tester);
        await tester.tap(find.text('5').last);
        await tester.pumpAndSettle();
        expect(input.value, '5');
        expect(offer, findsNothing);
        input.value = '';
        await tester.pumpAndSettle();
        expect(offer, findsOneWidget);
      });

      testWidgets('digits typed while the clipboard is read are kept', (tester) async {
        copy('0300 1234567');
        prefs.keypadPaste.value = mode;
        final (input, _) = await pump(tester);
        slowRead = Completer();
        await tester.tap(offer);
        await tester.pump();
        await tester.tap(find.text('5').last);
        await tester.pump();
        slowRead!.complete();
        await tester.pumpAndSettle();
        expect(input.value, '5');
      });

      testWidgets('where Android cannot say, reads each copy once and keeps the number', (tester) async {
        copy('482913', isPhone: null); // a login code
        prefs.keypadPaste.value = mode;
        final (input, open) = await pump(tester);
        expect(offer, findsNothing);
        copy('+92 300 1234567', isPhone: null);
        await reopen(tester, open);
        await reopen(tester, open);
        expect(offer, findsOneWidget);
        expect(reads(), 2);
        await tester.tap(offer);
        await tester.pumpAndSettle();
        expect(input.value, '+923001234567');
        expect(reads(), 2);
      });

      testWidgets('says so when the text turns out to hold no number', (tester) async {
        copy('482913');
        prefs.keypadPaste.value = mode;
        final (input, _) = await pump(tester);
        await tester.tap(offer);
        await tester.pump(const Duration(milliseconds: 300));
        expect(input.value, '');
        expect(find.text('No phone number in the copied text'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      });
    });
  }

  testWidgets('the chip sits above the keys, goes when they do and is not built while hidden', (tester) async {
    copy('0300 1234567');
    prefs.keypadPaste.value = 'chip';
    final (_, open) = await pump(tester);
    final sheet = find.byKey(const ValueKey('keypad-panel'));
    expect(tester.getBottomLeft(chip).dy, lessThan(tester.getTopLeft(sheet).dy));
    expect(delete, findsOneWidget);
    open.value = false;
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    open.value = true;
    await tester.pumpAndSettle();
    expect(chip, findsOneWidget);
  });

  testWidgets('the chip comes out after the keypad and tucks in before it, no jumps', (tester) async {
    copy('0300 1234567');
    prefs.keypadPaste.value = 'chip';
    final (input, open) = await pump(tester);
    final sheet = find.byKey(const ValueKey('keypad-panel'));
    final pill = find.ancestor(of: find.byIcon(Icons.content_paste_rounded), matching: find.byType(InkWell));
    double edge() => tester.getTopLeft(sheet).dy;
    final (rest, restEdge) = (tester.getRect(pill), edge());
    // How far the chip stands out over the sheet's edge each frame, or null while it isn't built.
    Future<List<(double?, double)>> frames(int count) async {
      final seen = <(double?, double)>[];
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final chip = pill.evaluate().isEmpty ? null : tester.getRect(pill);
        if (chip != null) expect(chip.size, rest.size);
        seen.add((chip == null ? null : edge() - chip.top, edge()));
      }
      return seen;
    }

    // Tucked behind the edge before the keypad has gone a third of its way.
    open.value = false;
    await tester.pump();
    final leaving = await frames(30);
    final gone = leaving.firstWhere((f) => (f.$1 ?? 0) <= 0);
    expect(gone.$2 - restEdge, lessThan((933 - restEdge) / 3));
    expect(pill, findsNothing);

    // Not out until the keypad is nearly up; then past its place and back onto it.
    open.value = true;
    await tester.pump();
    final coming = await frames(70);
    final first = coming.firstWhere((f) => (f.$1 ?? 0) > 0);
    expect(first.$2 - restEdge, lessThan((933 - restEdge) / 3));
    final out = restEdge - rest.top;
    expect(coming.map((f) => f.$1 ?? 0).reduce(max), inExclusiveRange(out + 1, out + 10));
    expect(tester.getRect(pill), rest);

    // Hidden while it's still coming out, and shown again while it's still tucking in.
    open.value = false;
    await tester.pumpAndSettle();
    for (final (way, count) in [(true, 14), (false, 4), (true, 60)]) {
      open.value = way;
      await tester.pump();
      var last = pill.evaluate().isEmpty ? null : edge() - tester.getRect(pill).top;
      for (final (now, _) in await frames(count)) {
        if (last != null && now != null) expect((now - last).abs(), lessThan(24));
        last = now;
      }
    }
    expect(tester.getRect(pill), rest);

    // With the keypad staying up it goes behind the edge, and stays hidden as the keypad drops from
    // in front of it.
    input.value = '5';
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    open.value = false;
    await tester.pump();
    expect((await frames(30)).map((f) => f.$1), everyElement(isNull));
  });

  testWidgets('a tap meant for the chip as its time runs out does not reach the call under it', (tester) async {
    prefs.keypadPaste.value = 'chip';
    copy('0300 1234567');
    tester.view.physicalSize = const Size(420, 933);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var under = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: OneUITheme.darkTheme,
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => under++),
              ),
              KeypadScreen(open: ValueNotifier(true), input: ValueNotifier('')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final spot = tester.getCenter(chip);
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 280)); // just behind the keypad
    await tester.tapAt(spot);
    await tester.pumpAndSettle();
    expect(under, 0);
    expect(reads(), 0);
    await tester.tapAt(spot);
    expect(under, 1);
  });

  group('Reports', () {
    testWidgets('say what happened step by step, never the number', (tester) async {
      copy('0300 1234567');
      prefs.keypadPaste.value = 'chip';
      final (input, open) = await pump(tester);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(input.value, '03001234567');
      input.value = '';
      open.value = false;
      await tester.pumpAndSettle();
      open.value = true;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      open.value = false;
      await tester.pumpAndSettle();
      expect(reports.sublist(0, 5), [
        'paste: offered',
        'paste: filled from the chip',
        'keypad hides',
        'keypad opens',
        'paste: not offered, already used',
      ]);
      expect(reports.last, matches(r'^keypad hides, turned back at \d+%$'));
      expect(reports.join(), isNot(contains('1234567')));
    });

    testWidgets('a chip that gave no number says how the text was made up, not what it said', (tester) async {
      const text = 'Aunt Zara: ०३००\u2011१२३४५६७ or ٤2';
      copy(text);
      prefs.keypadPaste.value = 'chip';
      final (input, _) = await pump(tester);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(input.value, '');
      expect(
        reports.last,
        'paste_failed: PasteFailed from the chip: ${text.length} characters, 2 digits, 11 other digits, '
        'marks U+0020 U+003A U+2011',
      );
      expect('${PasteFailed('the Paste key', null)}', 'PasteFailed from the Paste key: Android gave no text');
      await tester.pumpAndSettle(const Duration(seconds: 5)); // the toast
    });

    testWidgets('Android refusing the clipboard is reported masked, and the keypad goes on', (tester) async {
      copy('0300 1234567');
      refusal = PlatformException(code: 'error', message: 'Denied reading tel:03001234567 for 0300 1234567');
      prefs.keypadPaste.value = 'chip';
      final (input, open) = await pump(tester);
      expect(chip, findsNothing);
      final report = reports.firstWhere((r) => r.startsWith('clipboard_peek: '));
      expect(report, contains('Denied reading tel:… for #'));
      expect(report, isNot(contains('1234567')));
      refusal = null;
      await reopen(tester, open);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(input.value, '03001234567');
    });

    test('follow the choices as they change', () {
      reportChoices();
      prefs.keypadPaste.value = 'key';
      prefs.pasteHide.value = '3';
      expect(reports, ['paste_mode is now key', 'paste_hide is now 3']);
    });
  });

  testWidgets('without room for the chip the Paste key stands in', (tester) async {
    copy('0300 1234567');
    prefs.keypadPaste.value = 'chip';
    await pump(tester, size: const Size(800, 380));
    expect(chip, findsNothing);
    expect(pasteKey, findsOneWidget);
  });

  testWidgets('Remove animations: the chip is there at once', (tester) async {
    copy('0300 1234567');
    prefs.keypadPaste.value = 'chip';
    final (input, _) = await pump(tester, still: true);
    input.value = '5';
    await tester.pump();
    await tester.pump();
    expect(chip, findsNothing);
    input.value = '';
    await tester.pump();
    await tester.pump();
    expect(chip.hitTestable(), findsOneWidget);
  });

  testWidgets('large text fits', (tester) async {
    copy('0300 1234567');
    prefs.keypadPaste.value = 'chip';
    await pump(tester, textScale: 2.5);
    expect(tester.takeException(), isNull);
    prefs.keypadPaste.value = 'key';
    await tester.pumpAndSettle();
    expect(pasteKey, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping Delete fast to empty does not run on into Paste', (tester) async {
    copy('0300 1234567');
    prefs.keypadPaste.value = 'key';
    final (input, _) = await pump(tester);
    input.value = '55';
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await tester.tap(delete.last);
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(input.value, '');
    expect(reads(), 0);
    await tester.pump(const Duration(milliseconds: 400));
    expect(pasteKey, findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(pasteKey, findsOneWidget);
    // Holding Delete to clear waits the same way.
    input.value = '55';
    await tester.pumpAndSettle();
    await tester.longPress(delete);
    expect(input.value, '');
    expect(pasteKey, findsNothing);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(pasteKey, findsOneWidget);
  });

  testWidgets('Delete and Paste pass each other: the key is never empty', (tester) async {
    copy('0300 1234567');
    prefs.keypadPaste.value = 'key';
    final (input, _) = await pump(tester);
    double shown(Finder glyph) => glyph.evaluate().isEmpty
        ? 0
        : tester.widget<Opacity>(find.ancestor(of: glyph, matching: find.byType(Opacity)).first).opacity;
    Future<void> watch() async {
      var both = false;
      for (var i = 0; i < 40; i++) {
        expect(max(shown(delete), shown(pasteKey)), greaterThan(.5));
        both |= shown(delete) > 0 && shown(pasteKey) > 0;
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(both, isTrue);
      await tester.pumpAndSettle();
    }

    for (final (digits, gone) in [('5', pasteKey), ('', delete)]) {
      input.value = digits;
      await tester.pump();
      await watch();
      expect(gone, findsNothing);
    }
    await tester.tap(pasteKey);
    await tester.pump();
    await watch();
    expect(input.value, '03001234567');
  });

  testWidgets('holding Delete pastes any copied number on the empty keypad, and clears digits', (tester) async {
    prefs.keypadPaste.value = 'chip';
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call.method);
      return call.method == 'Clipboard.getData' ? {'text': copied} : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    int systemReads() => calls.where((c) => c == 'Clipboard.getData').length;
    copy('112', isPhone: false);
    final (input, _) = await pump(tester);
    expect(chip, findsNothing);
    await tester.longPress(delete);
    await tester.pumpAndSettle();
    expect(input.value, '112');
    expect((reads(), systemReads()), (1, 0)); // one read, one "pasted" notice
    await tester.longPress(delete);
    await tester.pumpAndSettle();
    expect(input.value, '');
    expect((reads(), systemReads()), (1, 0));
    // Again, though this copy was used.
    await tester.longPress(delete);
    await tester.pumpAndSettle();
    expect(input.value, '112');
    expect(systemReads(), 1);
    input.value = '';
    copy('see you at six', isPhone: false);
    await tester.pumpAndSettle();
    await tester.longPress(delete);
    await tester.pump(const Duration(milliseconds: 400));
    expect(input.value, '');
    expect(find.text('No phone number in the copied text'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('the Paste key fits beside two Call buttons and is named for screen readers', (tester) async {
    sims = [
      {'id': 'a', 'label': 'SIM 1'},
      {'id': 'b', 'label': 'SIM 2'},
    ];
    prefs.keypadSimButtons.value = true;
    copy('0300 1234567');
    prefs.keypadPaste.value = 'key';
    await pump(tester, size: const Size(360, 780));
    expect(pasteKey, findsOneWidget);
    expect(find.bySemanticsLabel('Paste copied number'), findsOneWidget);
    expect(find.bySemanticsLabel('Delete, long-press to clear'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('copiedNumber takes whole numbers, and finds one in a message only when told', () {
    expect(copiedNumber('0300 1234567'), '03001234567');
    expect(copiedNumber('\u202a+92 300 1234567\u202c'), '+923001234567');
    expect(copiedNumber('+123456789012345'), '+123456789012345');
    expect(copiedNumber('123456'), isNull);
    expect(copiedNumber('112'), isNull);
    expect(copiedNumber('Call me at 0300 1234567.'), isNull);
    expect(copiedNumber('Call me at 0300 1234567.', inside: true), '03001234567');
    expect(copiedNumber('Code 482913\n+1 (555) 019-2834', inside: true), '+15550192834');
    expect(copiedNumber('Room 12, floor 3', inside: true), isNull);
  });

  test('Arabic, Persian and Urdu digits, and long dashes, are read as the plain ones', () {
    for (final number in [
      '٠٣٠٠ ١٢٣٤٥٦٧',
      '۰۳۰۰-۱۲۳۴۵۶۷',
      '\u200f٠٣٠٠١٢٣٤٥٦٧\u200e',
      '0300\u20111234567',
      '0300 – 1234567',
    ]) {
      expect(phoneNumberIn(number), '03001234567', reason: number);
      expect(copiedNumber(number), '03001234567', reason: number);
      expect(copiedNumber('اتصل بي على $number.', inside: true), '03001234567', reason: number);
    }
    expect(copiedNumber('+٩٢ ٣٠٠ ١٢٣٤٥٦٧'), '+923001234567');
    expect(dialableOf('٠٣٠٠ ۱۲۳#'), '0300123#');
  });

  for (final mode in ['chip', 'key', 'auto']) {
    testWidgets('a number in Arabic digits pastes with $mode', (tester) async {
      copy('٠٣٠٠ ١٢٣٤٥٦٧');
      prefs.keypadPaste.value = mode;
      final (input, _) = await pump(tester);
      if (mode != 'auto') await tester.tap(mode == 'chip' ? chip : pasteKey);
      await tester.pumpAndSettle();
      expect(input.value, '03001234567');
    });
  }

  testWidgets("a number in Arabic digits pastes from the number's own menu", (tester) async {
    final (input, _) = await pump(tester);
    input.value = '5';
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(find.byType(EditableText)).controller;
    field.value = const TextEditingValue(text: '٠٣٠٠ ١٢٣', selection: TextSelection.collapsed(offset: 8));
    await tester.pumpAndSettle();
    expect(input.value, '0300123');
    expect(field.text, '0300123');
    expect(field.selection.end, 7);
  });

  group('Settings › Keypad › Copied numbers', () {
    Future<void> openSettings(WidgetTester tester, Widget page, {bool still = false}) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: OneUITheme.darkTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: page,
        ),
      );
    }

    testWidgets('picks and saves a choice; the previews play, then rest', (tester) async {
      await openSettings(tester, const CopiedNumbersScreen());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      // At rest each phone shows its own choice: only Auto-paste has filled the number in.
      expect(find.text('0300 1234567'), findsOneWidget);
      await tester.tap(find.text('Paste key'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(prefs.keypadPaste.value, 'key');
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      prefs.keypadPaste.value = null;
      await prefs.loadChoices();
      expect(prefs.keypadPaste.value, 'key');
    });

    testWidgets('the finger on a preview does not move its keypad', (tester) async {
      await openSettings(tester, const CopiedNumbersScreen());
      await tester.pump(const Duration(milliseconds: 1500));
      final before = [for (var i = 0; i < 3; i++) tester.getCenter(find.text('1').at(i))];
      await tester.pump(const Duration(milliseconds: 890)); // pressing
      expect([for (var i = 0; i < 3; i++) tester.getCenter(find.text('1').at(i))], before);
      await tester.pumpAndSettle();
    });

    testWidgets('its row on the Keypad page shows the choice and follows it', (tester) async {
      await prefs.loadChoices();
      await openSettings(tester, const KeypadSettingsScreen());
      await tester.pumpAndSettle();
      expect(find.text('Chip'), findsOneWidget);
      await tester.tap(find.text('Copied numbers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Auto-paste'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Auto-paste'), findsOneWidget);
      expect(find.text('Chip'), findsNothing);
    });

    testWidgets('Hide after is picked, saved, and left out for Auto-paste', (tester) async {
      await prefs.loadChoices();
      await openSettings(tester, const CopiedNumbersScreen(), still: true);
      await tester.pumpAndSettle();
      expect(find.text('10 seconds'), findsOneWidget);
      await tester.tap(find.text('Hide after'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3 seconds'));
      await tester.pumpAndSettle();
      expect(prefs.pasteHide.value, '3');
      await tester.tap(find.text('Hide after'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Never'));
      await tester.pumpAndSettle();
      expect(find.text('Never'), findsOneWidget);
      prefs.pasteHide.value = '10';
      await prefs.loadChoices();
      expect(prefs.pasteHide.value, 'never');
      await tester.tap(find.text('Auto-paste'));
      await tester.pumpAndSettle();
      expect(find.text('Hide after'), findsNothing);
    });

    testWidgets('the previews keep the keypad left to right in Arabic', (tester) async {
      const page = Directionality(textDirection: TextDirection.rtl, child: CopiedNumbersScreen());
      await openSettings(tester, page, still: true);
      await tester.pump();
      expect(tester.getCenter(find.text('1').first).dx, lessThan(tester.getCenter(find.text('3').first).dx));
    });

    testWidgets('Remove animations: the previews hold still', (tester) async {
      await openSettings(tester, const CopiedNumbersScreen(), still: true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('0300 1234567'), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  // Optional real-font renders for visual review (see keypad_screen_test.dart): build/paste-previews/.
  const fontPath = String.fromEnvironment('PREVIEW_FONT');
  if (fontPath.isEmpty) return;

  Future<void> loadFonts(WidgetTester tester) => tester.runAsync(() async {
    Future<ByteData> read(String path) async => ByteData.sublistView(await File(path).readAsBytes());
    for (final family in ['sans-serif', OneUITheme.fontFamily]) {
      await (FontLoader(family)..addFont(read(fontPath))).load();
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(read('${File(fontPath).parent.path}/materialicons-regular.otf'))).load();
  });

  final boundary = GlobalKey();
  Future<void> capture(WidgetTester tester, String name) => tester.runAsync(() async {
    final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(
      pixelRatio: 1.5,
    );
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/paste-previews/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  });

  Widget app(Widget home, {required bool dark, Locale? locale}) => RepaintBoundary(
    key: boundary,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: dark ? OneUITheme.darkTheme : OneUITheme.lightTheme,
      builder: (context, child) => DesignWidth(child: child!),
      home: home,
    ),
  );

  for (final dark in [true, false]) {
    for (final fx in ['full', 'reduced', 'off']) {
      for (final mode in ['chip', 'key']) {
        for (final simple in [false, true]) {
          final name = '${mode}_${dark ? 'dark' : 'light'}_${fx}_${simple ? 'simple' : 'buttons'}';
          testWidgets('render $name', (tester) async {
            await loadFonts(tester);
            tester.view.physicalSize = const Size(420, 933);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            CallLogRepository.instance.calls.value = [
              for (var i = 0; i < 9; i++)
                CallLogEntry(id: i, number: '030012345$i$i', type: CallType.incoming, date: DateTime(2026, 1, 9 - i)),
            ];
            addTearDown(() => CallLogRepository.instance.calls.value = const []);
            copy('0300 1234567');
            prefs.visualEffects.value = fx;
            prefs.simpleKeypad.value = simple;
            prefs.keypadPaste.value = mode;
            await tester.pumpWidget(app(const MainShell(), dark: dark));
            await tester.pumpAndSettle();
            await capture(tester, name);
          });
        }
      }
    }
  }

  for (final (fx, dark) in [('full', true), ('full', false), ('reduced', true), ('reduced', false), ('off', true)]) {
    testWidgets('render the chip sliding $fx $dark', (tester) async {
      await loadFonts(tester);
      tester.view.physicalSize = const Size(420, 933);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      CallLogRepository.instance.calls.value = [
        for (var i = 0; i < 9; i++)
          CallLogEntry(id: i, number: '030012345$i$i', type: CallType.incoming, date: DateTime(2026, 1, 9 - i)),
      ];
      addTearDown(() => CallLogRepository.instance.calls.value = const []);
      prefs.visualEffects.value = fx;
      prefs.keypadPaste.value = 'chip';
      await tester.pumpWidget(app(const MainShell(), dark: dark));
      await tester.pumpAndSettle();
      copy('0300 1234567');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      debugDisableShadows = false;
      final name = 'pop_${fx}_${dark ? 'dark' : 'light'}';
      await tester.pumpAndSettle();
      await capture(tester, '${name}_rest');
      final keypad = tester.widget<KeypadScreen>(find.byType(KeypadScreen)).open;
      // Closed, opened, and closed again before it had finished opening.
      for (final (way, open, ms) in [('close', false, 32), ('open', true, 48), ('early', false, 32)]) {
        if (way == 'early') {
          keypad.value = false;
          await tester.pumpAndSettle();
          keypad.value = true;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 176));
        }
        keypad.value = open;
        await tester.pump();
        for (var i = 0; i < 8; i++) {
          await tester.pump(Duration(milliseconds: ms));
          await capture(tester, '${name}_${way}_$i');
        }
        await tester.pumpAndSettle();
      }
      debugDisableShadows = true;
    });
  }

  for (final (lang, dark) in [
    ('en', true),
    ('en', false),
    for (final lang in ['de', 'ru', 'tr', 'fr', 'es', 'it']) (lang, true),
  ]) {
    testWidgets('render the Calls menu $lang $dark', (tester) async {
      await loadFonts(tester);
      tester.view.physicalSize = const Size(420, 933);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      CallLogRepository.instance.calls.value = [
        for (var i = 0; i < 9; i++)
          CallLogEntry(
            id: i,
            number: '030012345$i$i',
            type: CallType.incoming,
            date: DateTime(2026, 1, 9 - i),
            appPackage: i == 1 ? 'com.whatsapp' : null,
          ),
      ];
      addTearDown(() => CallLogRepository.instance.calls.value = const []);
      await tester.pumpWidget(
        app(
          const Scaffold(body: RecentsScreen()),
          dark: dark,
          locale: Locale(lang),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await capture(tester, 'menu_${lang}_${dark ? 'dark' : 'light'}');
      if (dark) {
        prefs.hideAppCalls.value = true;
        addTearDown(() => prefs.hideAppCalls.value = false);
        await tester.tapAt(const Offset(20, 900));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        await capture(tester, 'menu_${lang}_hidden');
      }
    });
  }

  for (final (lang, dark, own) in [
    ('en', true, false),
    ('en', false, false),
    ('en', true, true),
    ('en', false, true),
    ('de', true, true),
    ('ru', true, true),
    ('ar', true, true),
  ]) {
    testWidgets('render settings $lang $dark $own', (tester) async {
      await prefs.loadChoices();
      await loadFonts(tester);
      tester.view.physicalSize = const Size(420, 933);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        app(own ? const CopiedNumbersScreen() : const KeypadSettingsScreen(), dark: dark, locale: Locale(lang)),
      );
      final name = '${own ? 'copied' : 'keypad'}_${lang}_${dark ? 'dark' : 'light'}';
      if (lang == 'en' && dark && own) {
        for (var ms = 0; ms < 4200; ms += 300) {
          await capture(tester, 'story_${'$ms'.padLeft(4, '0')}');
          await tester.pump(const Duration(milliseconds: 300));
        }
      }
      await tester.pumpAndSettle();
      await capture(tester, name);
    });
  }
}
