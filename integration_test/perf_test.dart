import 'dart:io';
import 'dart:ui' as ui;

import 'package:dialer/app/in_call_app.dart';
import 'package:dialer/app/layout.dart';
import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/core/telecom/call_info.dart';
import 'package:dialer/features/contacts/contacts_widgets.dart';
import 'package:dialer/features/in_call/call_background.dart';
import 'package:dialer/features/in_call/call_controls.dart';
import 'package:dialer/features/search/search_screen.dart';
import 'package:dialer/features/settings/call_background_screen.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/main.dart' as app;
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:dialer/widgets/one_ui_floating_nav_bar.dart';
import 'package:dialer/widgets/step_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Frame timings for each Settings › "Reduce visual effects" level, on a real phone in a
/// profile build. Run it as docs/performance.md says; results land in build/perf/.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Real frames at the display's rate, not the test's own pumps.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final results = <String, Object>{};
  tearDownAll(() => binding.reportData = results);

  // The call screen, fed made-up calls: nothing reaches Telecom, and the phone's own settings stay
  // as they are (these live in memory).
  testWidgets('call screen frame timings', (tester) async {
    final saved = SharedPreferencesAsyncPlatform.instance;
    final memory = InMemorySharedPreferencesAsync.empty();
    SharedPreferencesAsyncPlatform.instance = memory;
    final messenger = tester.binding.defaultBinaryMessenger;
    const telecom = MethodChannel('com.syedarhamraza.dialer/telecom');
    messenger.setMockMethodCallHandler(telecom, (call) async => call.method == 'getSims' ? <Object?>[] : null);
    messenger.setMockMethodCallHandler(const MethodChannel(_callState), (_) async => null);
    final photo = File('${(await getApplicationSupportDirectory()).path}/call_bg/perf-1.jpg');
    try {
      await photo.parent.create(recursive: true);
      await photo.writeAsBytes(await _drawnPhoto(tester.view.physicalSize));
      final hz = tester.view.display.refreshRate;
      results['refreshRate'] = hz;
      for (final level in const ['full', 'reduced', 'off']) {
        for (final (name, value) in const [
          ('gradient', null),
          ('photo', 'photo:perf-1.jpg'),
          ('soft_photo', 'soft:perf-1.jpg'),
        ]) {
          if (!_wanted('call_screen_$name')) continue;
          await DialerPrefs.instance.setCallEffects(level);
          await DialerPrefs.instance.setCallBackground('all', value);
          await CallBackgrounds.instance.load('all');
          await CallBackgrounds.instance.refresh();
          await tester.pumpWidget(const SizedBox());
          await _settle(tester);
          final opened = Stopwatch()..start();
          final frames = await _timed(hz, () async {
            await tester.pumpWidget(InCallApp(key: UniqueKey()));
            // As a real call does: the background is made ready while the screen opens.
            CallBackgrounds.instance
              ..newCall()
              ..prepare(CallSnapshot.fromMap(_call('ringing')).calls.first, 'Alex Morgan');
            await _calls(messenger, 'ringing');
            await _settle(tester);
            await _settle(tester);
            await _calls(messenger, 'active');
            await _settle(tester);
            await tester.tap(find.byType(DialPadGlyph).last);
            await _settle(tester);
            await _calls(messenger, 'disconnected');
            await _settle(tester);
          });
          (results.putIfAbsent(level, () => <String, Object>{}) as Map<String, Object>)['call_screen_$name'] = {
            ...frames,
            'rssMb': ProcessInfo.currentRss >> 20,
            'ranMs': opened.elapsedMilliseconds,
          };
        }
      }
    } finally {
      SharedPreferencesAsyncPlatform.instance = saved;
      messenger.setMockMethodCallHandler(telecom, null);
      messenger.setMockMethodCallHandler(const MethodChannel(_callState), null);
      if (photo.existsSync()) photo.deleteSync();
      await tester.pumpWidget(const SizedBox());
    }
  });

  // Settings › Call background, over made-up settings in memory: nothing is picked, applied or kept.
  testWidgets('call background page frame timings', (tester) async {
    final saved = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    final photo = File('${(await getApplicationSupportDirectory()).path}/call_bg/perf-1.jpg');
    final prefs = DialerPrefs.instance;
    final effects = prefs.visualEffects.value;
    try {
      await photo.parent.create(recursive: true);
      await photo.writeAsBytes(await _drawnPhoto(tester.view.physicalSize));
      final hz = tester.view.display.refreshRate;
      results['refreshRate'] = hz;
      await prefs.setCallBackground('all', 'photo:perf-1.jpg,0,original');
      for (final level in const ['full', 'reduced', 'off']) {
        await prefs.setCallEffects(level);
        prefs.visualEffects.value = level;
        CallBackgrounds.instance.newCall();
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            navigatorKey: navigator,
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: OneUITheme.darkTheme,
            // The app's own bounce, not Android's stretch, which draws the page through a shader.
            scrollBehavior: OneUITheme.scrollBehavior,
            builder: (context, child) => DesignWidth(child: child!),
            home: const ColoredBox(color: Color(0xFF000000)),
          ),
        );
        await _settle(tester);
        final scenarios = <String, Object>{};
        Future<void> measure(String name, Future<void> Function() run) async {
          final frames = await _timed(hz, run);
          if (_wanted(name)) scenarios[name] = {...frames, 'rssMb': ProcessInfo.currentRss >> 20};
        }

        Future<void> tap(Finder finder) async {
          await tester.tap(finder);
          await _settle(tester);
        }

        await measure('background_open', () async {
          navigator.currentState!.push(CallBackgroundScreen.route(scope: 'all')).ignore();
          await _settle(tester);
          await _settle(tester);
        });
        await measure('background_grow', () async {
          for (var i = 0; i < 3; i++) {
            await tap(find.byType(PageView)); // the card, growing to the preview
            await _back(tester);
          }
        });
        await measure('background_swipe', () async {
          for (final dx in const [300.0, 300.0, -300.0, -300.0, 300.0, 300.0]) {
            await tester.fling(find.byType(PageView), Offset(dx, 0), 1200);
            await _settle(tester);
          }
        });
        await measure('background_pattern', () async {
          await tap(find.text('Effects'));
          for (final choice in const ['Bloom', 'Lagoon', 'Haze', 'Ember', 'Aurora', 'Dusk']) {
            await tap(find.text(choice).last);
          }
          await _back(tester);
        });
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
        await _settle(tester);
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
        await _settle(tester);
        await measure('background_blur', () async {
          await tap(find.text('Effects'));
          final slider = tester.getRect(find.byType(StepSlider));
          for (var i = 0; i < 2; i++) {
            final (from, to) = (slider.left + 12, slider.right - 12);
            final start = Offset(i == 0 ? from : to, slider.center.dy);
            await tester.timedDragFrom(start, Offset(i == 0 ? to - from : from - to, 0), const Duration(seconds: 2));
            await _settle(tester);
          }
          await _back(tester);
        });
        await measure('background_preview', () async {
          await tap(find.byTooltip('Preview'));
          await tap(find.text('On call'));
          await tap(find.text('Incoming'));
          await _back(tester);
        });
        (results.putIfAbsent(level, () => <String, Object>{}) as Map<String, Object>).addAll(scenarios);
      }
    } finally {
      SharedPreferencesAsyncPlatform.instance = saved;
      prefs.visualEffects.value = effects;
      if (photo.existsSync()) photo.deleteSync();
      await tester.pumpWidget(const SizedBox());
    }
  }, skip: _only.isNotEmpty && !_only.startsWith('background'));

  final calls = _only.startsWith('call_screen') || _only.startsWith('background');
  testWidgets('frame timings per visual-effects level', skip: calls, (tester) async {
    app.main();
    // A cold start right after the install takes longer than one settle.
    for (var i = 0; i < 50 && find.byType(OneUIFloatingNavBar).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await _settle(tester);
    final prefs = DialerPrefs.instance;
    final saved = prefs.visualEffects.value;
    final hz = tester.view.display.refreshRate;
    results['refreshRate'] = hz;

    try {
      for (final level in const ['full', 'reduced', 'off']) {
        await prefs.setVisualEffects(level);
        await _settle(tester);
        final scenarios = <String, Object>{};
        Future<void> measure(String name, Future<void> Function() run) async {
          if (!_wanted(name)) return;
          scenarios[name] = await _timed(hz, run);
        }

        final nav = find.byType(OneUIFloatingNavBar);
        Finder tab(IconData icon) => find.descendant(of: nav, matching: find.byIcon(icon));

        // Launched from the Contacts icon the app opens on Contacts: go to Calls.
        if (tab(Icons.call_outlined).evaluate().isNotEmpty) {
          await tester.tap(tab(Icons.call_outlined));
          await _settle(tester);
        }
        // Hide the keypad to reach the list, only if it's up: Back with nothing open leaves the app.
        if (find.byTooltip('Show keypad').evaluate().isEmpty) await _back(tester);
        await measure('calls_scroll', () => _flings(tester, find.byType(CustomScrollView).first));
        await measure('call_details', () async {
          await tester.tap(find.byTooltip('Call details').first);
          await _settle(tester);
          await _back(tester);
        });
        await measure('menu', () async {
          await tester.tap(find.byTooltip('More options'));
          await _settle(tester);
          await _back(tester);
        });
        // The search button morphing into the field and Cancel, and back (three times).
        await measure('search', () async {
          for (var i = 0; i < 3; i++) {
            await tester.tap(find.byTooltip('Search'));
            // Open a moment, as when reading it: past the open, so the close brings the page back.
            await tester.pump(const Duration(milliseconds: 1500));
            await tester.tap(find.descendant(of: find.byType(SearchScreen), matching: find.text('Cancel')));
            await _settle(tester);
          }
        });
        await measure('keypad', () async {
          await tester.tap(find.byTooltip('Show keypad'));
          await _settle(tester);
          await _back(tester);
        });
        await measure('to_contacts', () async {
          await tester.tap(tab(Icons.people_alt_outlined));
          await _settle(tester);
        });
        await measure('contacts_scroll', () => _flings(tester, find.byType(CustomScrollView).last));
        await measure('contact_details', () async {
          await tester.tap(find.byType(ContactRow).first);
          await _settle(tester);
          await _back(tester);
        });
        await measure('to_calls', () async {
          await tester.tap(tab(Icons.call_outlined));
          await _settle(tester);
        });
        // Back to the launch state for the next level.
        await tester.tap(find.byTooltip('Show keypad'));
        await _settle(tester);
        (results.putIfAbsent(level, () => <String, Object>{}) as Map<String, Object>).addAll(scenarios);
      }
    } finally {
      await prefs.setVisualEffects(saved);
    }
  });
}

const _callState = 'com.syedarhamraza.dialer/call_state';

/// One made-up call in [state], as `CallManager.snapshot()` sends it.
Future<void> _calls(TestDefaultBinaryMessenger messenger, String state) => messenger.handlePlatformMessage(
  _callState,
  const StandardMethodCodec().encodeSuccessEnvelope(_call(state)),
  (_) {},
);

Map<String, Object?> _call(String state) => {
  'calls': [
    {
      'id': 'call-1',
      'state': state,
      'number': '03001234567',
      'name': 'Alex Morgan',
      'connectTimeMillis': state == 'ringing' ? 0 : DateTime.now().millisecondsSinceEpoch,
    },
  ],
  'audio': {
    'muted': false,
    'route': 'earpiece',
    'supportedRoutes': ['earpiece', 'speaker'],
  },
};

/// A photo-like picture the size of the screen: soft colours with hard edges over them.
Future<Uint8List> _drawnPhoto(Size size) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFFE2B8), Color(0xFFE0782E), Color(0xFF2F6F8A)],
      ).createShader(rect),
  );
  for (var i = 0; i < 160; i++) {
    canvas.drawCircle(
      Offset(size.width * ((i * 37) % 100) / 100, size.height * ((i * 61) % 100) / 100),
      size.width * (.02 + (i % 7) * .012),
      Paint()..color = HSVColor.fromAHSV(.8, (i * 47) % 360, .5, .9).toColor(),
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return png!.buffer.asUint8List();
}

/// `--dart-define=PERF_ONLY=<start of a name>` measures just those scenarios (each level still runs).
const _only = String.fromEnvironment('PERF_ONLY');
bool _wanted(String name) => name.startsWith(_only);

/// Six flings down, six back up.
Future<void> _flings(WidgetTester tester, Finder list) async {
  for (final dy in [for (var i = 0; i < 6; i++) -600.0, for (var i = 0; i < 6; i++) 600.0]) {
    await tester.fling(list, Offset(0, dy), 2500);
    await _settle(tester);
  }
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _settle(tester);
}

// Springs and the keypad slide finish well inside this; pumpAndSettle would wait on
// repeating animations.
Future<void> _settle(WidgetTester tester) => tester.pump(const Duration(milliseconds: 900));

/// Runs [run] and summarizes the frames it drew against the display's frame budget.
Future<Map<String, Object>> _timed(double hz, Future<void> Function() run) async {
  final frames = <FrameTiming>[];
  void collect(List<FrameTiming> timings) => frames.addAll(timings);
  SchedulerBinding.instance.addTimingsCallback(collect);
  await run();
  // Timings arrive in batches; let the last one in.
  await Future<void>.delayed(const Duration(milliseconds: 300));
  SchedulerBinding.instance.removeTimingsCallback(collect);
  // Behind the lock screen or with the screen off Android draws nothing, which would read as perfect.
  expect(frames, isNotEmpty, reason: 'Nothing was drawn: wake and unlock the phone, then run it again.');
  return summarize(frames.map((f) => (f.buildDuration, f.rasterDuration, f.totalSpan)).toList(), hz);
}

/// p50/p90/p95/p99 of build, raster and total ms, and the frames over budget (1000 / [hz] ms).
@visibleForTesting
Map<String, Object> summarize(List<(Duration, Duration, Duration)> frames, double hz) {
  final budget = 1000 / hz;
  Map<String, double> percentiles(Iterable<Duration> values) {
    final ms = [for (final v in values) v.inMicroseconds / 1000]..sort();
    double at(double p) => ms.isEmpty ? 0 : ms[((ms.length - 1) * p).round()];
    return {'p50': at(.5), 'p90': at(.9), 'p95': at(.95), 'p99': at(.99), 'max': at(1)};
  }

  return {
    'frames': frames.length,
    'budgetMs': budget,
    'build': percentiles(frames.map((f) => f.$1)),
    'raster': percentiles(frames.map((f) => f.$2)),
    'total': percentiles(frames.map((f) => f.$3)),
    'jankyBuild': frames.where((f) => f.$1.inMicroseconds / 1000 > budget).length,
    'jankyRaster': frames.where((f) => f.$2.inMicroseconds / 1000 > budget).length,
  };
}
