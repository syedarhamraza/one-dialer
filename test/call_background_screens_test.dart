import 'dart:typed_data';

import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/features/in_call/call_background.dart';
import 'package:dialer/features/settings/call_background_screen.dart';
import 'package:dialer/features/settings/call_preview_screen.dart';
import 'package:dialer/widgets/step_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'call_background_harness.dart';
import 'real_font.dart';

/// Every state of the Call background page, as approved in the mockups (their numbers are the
/// pictures' names).
void main() {
  setUpAll(loadRealFont);

  late Uint8List photo;
  setUp(() async => photo = await landscape());

  Future<BackgroundApp> open(WidgetTester tester, {String? saved, String? kept}) async {
    final app = await BackgroundApp.start(tester);
    app
      ..picked = photo
      ..cropped = photo;
    if (saved != null) await DialerPrefs.instance.setCallBackground('all', saved);
    if (kept != null) await DialerPrefs.instance.setKeptCallPhoto('all', kept);
    await app.show(tester, const CallBackgroundScreen(scope: 'all'));
    return app;
  }

  testWidgets('cards', (tester) async {
    final app = await open(tester);
    expect(find.text('Gradient'), findsOneWidget);
    expect(find.text('1 of 3'), findsOneWidget);
    await app.capture(tester, 'screens/01-gradient');

    final swipe = await tester.startGesture(const Offset(210, 450));
    for (var i = 0; i < 6; i++) {
      await swipe.moveBy(const Offset(-28, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await app.capture(tester, 'screens/04-swiping');
    await swipe.moveBy(const Offset(-60, 0));
    await swipe.up();
    await BackgroundApp.settle(tester);
    expect(find.text('Contact photo'), findsOneWidget);
    expect(find.text('2 of 3'), findsOneWidget);
    await app.capture(tester, 'screens/02-contact-photo');

    await tester.tap(find.text('Contact photo')); // the title moves on, without a swipe
    await BackgroundApp.settle(tester);
    expect(find.text('Your photo'), findsOneWidget);
    expect(find.text('Resize'), findsNothing);
    await app.capture(tester, 'screens/08-your-photo-empty');
    await tester.tap(find.text('Effects'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Add a photo first'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    await tester.tap(find.bySemanticsLabel('Add photo'));
    await BackgroundApp.settle(tester);
    await app.capture(tester, 'screens/05-move-and-scale');
    await tester.tap(find.text('Done'));
    await BackgroundApp.settle(tester);
    expect(find.bySemanticsLabel('Change photo'), findsOneWidget);
    expect(find.text('Resize'), findsOneWidget);
    await app.capture(tester, 'screens/03-your-photo');

    await tester.tap(find.text('Effects'));
    await BackgroundApp.settle(tester);
    final slider = tester.getRect(find.byType(StepSlider));
    await tester.tapAt(Offset(slider.left + slider.width * .42, slider.center.dy));
    await tester.tap(find.text('Glow'));
    await BackgroundApp.settle(tester);
    await app.capture(tester, 'screens/06-effects-photo');
  });

  testWidgets('gradient effects and one button', (tester) async {
    final app = await open(tester, saved: 'gradient:bloom,dusk');
    await tester.tap(find.text('Effects'));
    await BackgroundApp.settle(tester);
    await app.capture(tester, 'screens/07-effects-gradient');
    await tester.tap(find.text('Haze'));
    await tester.tapAt(const Offset(210, 200));
    await BackgroundApp.settle(tester);

    await tester.tap(find.text('Buttons'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1 button'), findsNothing, reason: 'the card shows it');
    await app.capture(tester, 'screens/09-one-button');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('preview', (tester) async {
    final app = await open(tester);
    await tester.tap(find.byTooltip('Preview'));
    await BackgroundApp.settle(tester);
    expect(find.byType(CallPreviewScreen), findsOneWidget);
    await app.capture(tester, 'screens/10-preview-incoming');
    await tester.tap(find.text('On call'));
    await BackgroundApp.settle(tester);
    await app.capture(tester, 'screens/11-preview-on-call');
    await tester.tap(find.byTooltip('Call screen effects'));
    await BackgroundApp.settle(tester);
    await app.capture(tester, 'screens/12-preview-effects-menu');
    for (final (label, level, name) in [
      ('Reduced effects', 'reduced', '13-preview-reduced'),
      ('Effects off', 'off', '14-preview-off'),
    ]) {
      await tester.tap(find.text(label));
      await BackgroundApp.settle(tester);
      expect(DialerPrefs.instance.callEffects.value, level);
      await tester.pump(const Duration(seconds: 3)); // the toast
      await tester.pump(const Duration(seconds: 1));
      await app.capture(tester, 'screens/$name');
      await tester.tap(find.byTooltip('Call screen effects'));
      await BackgroundApp.settle(tester);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('on a call over a pale gradient', (tester) async {
    final app = await open(tester, saved: 'gradient:haze,mint');
    expect(CallBackgrounds.instance.stored('all')?.stored, 'gradient:haze,mint');
    await tester.tap(find.byTooltip('Preview'));
    await BackgroundApp.settle(tester);
    await tester.tap(find.text('On call'));
    await BackgroundApp.settle(tester);
    await app.capture(tester, 'screens/15-on-call-pale-gradient');
    await tester.pumpWidget(const SizedBox());
  });
}
