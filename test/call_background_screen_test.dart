import 'dart:async';
import 'dart:io';

import 'package:dialer/core/crash_reporting.dart';
import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/features/in_call/call_backdrop.dart';
import 'package:dialer/features/in_call/call_background.dart';
import 'package:dialer/features/in_call/call_controls.dart';
import 'package:dialer/features/in_call/call_gradients.dart';
import 'package:dialer/features/in_call/call_pictures.dart';
import 'package:dialer/features/in_call/call_sample.dart';
import 'package:dialer/features/photo_crop/photo_crop_screen.dart';
import 'package:dialer/features/settings/call_background_screen.dart';
import 'package:dialer/features/settings/call_preview_screen.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:dialer/widgets/call_glass.dart';
import 'package:dialer/widgets/editor_chrome.dart';
import 'package:dialer/widgets/pick_ring.dart';
import 'package:dialer/widgets/press_glow.dart';
import 'package:dialer/widgets/round_header_controls.dart';
import 'package:dialer/widgets/step_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'back_gesture.dart';
import 'call_background_harness.dart';
import 'real_font.dart';

void main() {
  setUpAll(loadRealFont);

  late Uint8List photo, crop;
  final reports = <String>[];

  Future<BackgroundApp> start(WidgetTester tester) async {
    photo = (await tester.runAsync(landscape))!;
    crop = (await tester.runAsync(() => picture(42, 93, (c) => c.drawColor(Colors.teal, BlendMode.src))))!;
    reports.clear();
    onReport = reports.add;
    addTearDown(() => onReport = null);
    return (await BackgroundApp.start(tester))
      ..picked = photo
      ..cropped = crop;
  }

  Future<void> open(WidgetTester tester, BackgroundApp app, {String scope = 'all'}) => app.show(
    tester,
    CallBackgroundScreen(
      scope: scope,
      name: scope == 'all' ? null : 'Ayesha',
      number: scope == 'all' ? null : '0300 7654321',
    ),
  );

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await BackgroundApp.settle(tester);
  }

  Future<void> preview(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Preview'));
    await BackgroundApp.settle(tester);
  }

  Future<void> goTo(WidgetTester tester, String card) async {
    for (var i = 0; i < 4 && find.text(card).evaluate().isEmpty; i++) {
      final title = find.textContaining(RegExp(r' of \d$'));
      await tester.tap(title);
      await BackgroundApp.settle(tester);
    }
    expect(find.text(card), findsOneWidget);
  }

  final cropPage = find.byType(PhotoCropScreen);

  /// Waits for Move and scale to show the photo, then takes it as it is.
  Future<void> useCrop(WidgetTester tester) async {
    await BackgroundApp.until(tester, () => cropPage.evaluate().isNotEmpty);
    final done = find.widgetWithText(HeaderTextPill, 'Done');
    await BackgroundApp.until(tester, () => tester.widget<HeaderTextPill>(done).onTap != null);
    await tester.tap(done);
    await BackgroundApp.until(tester, () => cropPage.evaluate().isEmpty);
  }

  Future<void> addPhoto(WidgetTester tester, {String box = 'Add photo'}) async {
    await tester.tap(find.bySemanticsLabel(box));
    await useCrop(tester);
  }

  List<String> files(BackgroundApp app) => [
    for (final f in app.dir.listSync(recursive: true).whereType<File>()) f.path.split(RegExp(r'[/\\]')).last,
  ];

  Future<String?> saved([String scope = 'all']) => DialerPrefs.instance.callBackground(scope);
  final page = find.byType(CallBackgroundScreen);

  /// Applies, and waits for the page to close.
  Future<void> apply(WidgetTester tester) async {
    await tester.tap(find.text('Apply'));
    await BackgroundApp.until(tester, () => page.evaluate().isEmpty);
  }

  Future<void> reopen(WidgetTester tester) async {
    await tester.tap(find.text('Open the page'));
    await BackgroundApp.settle(tester);
  }

  Future<void> says(WidgetTester tester, String message) async {
    await BackgroundApp.until(tester, () => find.text(message).evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 5)); // and goes
  }

  testWidgets('Apply saves the card in the middle, its effects and the buttons; nothing is saved before', (
    tester,
  ) async {
    final app = await start(tester);
    await open(tester, app);
    await tap(tester, 'Effects');
    await tap(tester, 'Haze');
    await tap(tester, 'Dusk');
    await tester.tapAt(const Offset(210, 200)); // off the sheet
    await BackgroundApp.settle(tester);
    await tap(tester, 'Buttons');
    expect((await saved(), DialerPrefs.instance.answerStyle.value), (null, 'two'));
    await apply(tester);
    expect(page, findsNothing);
    expect((await saved(), DialerPrefs.instance.answerStyle.value), ('gradient:haze,dusk', 'one'));
  });

  for (final leave in ['Cancel', 'Back']) {
    testWidgets('$leave drops every change, a picked photo too', (tester) async {
      final app = await start(tester);
      await DialerPrefs.instance.setCallBackground('all', 'gradient:bloom,mint');
      await open(tester, app);
      await tap(tester, 'Buttons');
      await goTo(tester, 'Your photo');
      await addPhoto(tester);
      if (leave == 'Cancel') {
        await tap(tester, 'Cancel');
      } else {
        await tester.binding.handlePopRoute();
        await BackgroundApp.settle(tester);
      }
      expect(page, findsNothing);
      expect(await saved(), 'gradient:bloom,mint');
      expect(DialerPrefs.instance.answerStyle.value, 'two');
      expect(files(app), isEmpty);
    });
  }

  testWidgets('a photo is saved with its original, opens as it was framed, and a new one replaces both', (
    tester,
  ) async {
    final app = await start(tester);
    await open(tester, app);
    await goTo(tester, 'Your photo');
    await addPhoto(tester);
    await apply(tester);
    final first = CallBackground.parse(await saved())!;
    expect(first.kind, BackgroundKind.photo);
    expect(files(app), [first.file, first.file]);
    expect(File('${app.dir.path}/call_bg/${first.file}').readAsBytesSync(), crop);
    expect(File('${app.dir.path}/call_bg_full/${first.file}').readAsBytesSync(), photo);

    await reopen(tester);
    await tester.tap(find.text('Resize'));
    await BackgroundApp.until(tester, () => cropPage.evaluate().isNotEmpty);
    final resize = tester.widget<PhotoCropScreen>(cropPage);
    expect(resize.photo, photo);
    expect(resize.start?.stored, first.framing!.stored);
    await useCrop(tester);
    await apply(tester);
    final again = CallBackground.parse(await saved())!;
    expect(again.file, isNot(first.file));
    expect(files(app), [again.file, again.file]);
    expect(File('${app.dir.path}/call_bg_full/${again.file}').readAsBytesSync(), photo);
  });

  testWidgets('Preview opens from its glass and from the ring around it, and Apply is the lit button', (tester) async {
    await open(tester, await start(tester));
    expect(find.widgetWithText(LitButton, 'Apply'), findsOneWidget);
    expect(find.widgetWithText(LitButton, 'Cancel'), findsNothing);
    final eye = tester.getCenter(find.byTooltip('Preview'));
    for (final off in [Offset.zero, const Offset(-22, 0)]) {
      await tester.tapAt(eye + off);
      await BackgroundApp.settle(tester);
      expect(find.byType(CallPreviewScreen), findsOneWidget, reason: '$off');
      await tester.tap(find.byTooltip('Close preview'));
      await BackgroundApp.settle(tester);
      expect(find.byType(CallPreviewScreen), findsNothing);
    }
  });

  testWidgets('the photo button is there on Your photo only, and shows the photo once there is one', (tester) async {
    await open(tester, await start(tester));
    final add = find.widgetWithText(EditorTool, 'Add photo');
    final change = find.widgetWithText(EditorTool, 'Change photo');
    expect(add, findsNothing);
    expect(find.byTooltip('Preview'), findsOneWidget);
    await goTo(tester, 'Your photo');
    expect(find.byTooltip('Preview'), findsNothing); // nothing to see yet
    expect(find.descendant(of: add, matching: find.byType(PickRing)), findsNothing); // only its icon
    await addPhoto(tester);
    await BackgroundApp.settle(tester);
    expect(add, findsNothing);
    expect(find.byTooltip('Preview'), findsOneWidget);
    expect(find.descendant(of: change, matching: find.byType(Image)), findsOneWidget);
    expect(find.descendant(of: change, matching: find.byIcon(Icons.add_rounded)), findsOneWidget);
    await goTo(tester, 'Gradient');
    expect(change, findsNothing);
    expect(find.text('Resize'), findsNothing);
  });

  /// How far along each ring is, every 20 ms for a second and a half.
  Future<List<List<double>>> rings(WidgetTester tester, {void Function(double picked)? each}) async => [
    for (var i = 0; i < 75; i++)
      await () async {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
        await tester.pump(const Duration(milliseconds: 20));
        final now = [for (final ring in tester.widgetList<PickRing>(find.byType(PickRing))) ring.picked];
        for (final picked in now) {
          each?.call(picked);
        }
        return now;
      }(),
  ];

  testWidgets('a picked photo fills its button once Move and scale is gone, then its ring forms', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await goTo(tester, 'Your photo');
    await tester.tap(find.bySemanticsLabel('Add photo'));
    await BackgroundApp.settle(tester);
    await tester.tap(find.widgetWithText(HeaderTextPill, 'Done'));
    final drawn = (await rings(
      tester,
      each: (_) => expect(cropPage, findsNothing, reason: 'nobody would see it'),
    )).where((now) => now.isNotEmpty).map((now) => now.single).toList();
    expect((drawn.first, drawn.last), (0, 1));
    expect(drawn.where((picked) => picked > 0 && picked < 1).length, greaterThan(4), reason: 'smoothly');
    for (var i = 1; i < drawn.length; i++) {
      expect(drawn[i], greaterThanOrEqualTo(drawn[i - 1]));
    }

    // Saved, it's just there.
    await apply(tester);
    await tester.tap(find.text('Open the page'));
    final saved = (await rings(tester)).expand((now) => now);
    expect(saved, isNotEmpty);
    expect(saved, everyElement(1));
  });

  testWidgets('a colour picked in Effects takes the ring from the one before', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await tester.tap(find.text('Effects'));
    final opening = await rings(tester);
    expect(opening.expand((now) => now), everyElement(anyOf(0, 1)), reason: 'nothing moves until a tap');
    expect(opening.last.where((picked) => picked == 1), hasLength(1));
    final pictures = find.descendant(of: find.byType(PickRing), matching: find.byType(ClipRSuperellipse));
    List<Rect> places() => [for (final e in pictures.evaluate()) tester.getRect(find.byWidget(e.widget))];
    final before = places();
    await tester.tap(find.text('Dusk'));
    final changing = await rings(tester, each: (_) => expect(places(), before, reason: 'only the ring moves'));
    expect(changing[4].where((picked) => picked > 0 && picked < 1), hasLength(2));
    expect(changing.last.where((picked) => picked == 1), hasLength(1));
    expect(changing.last.indexOf(1), isNot(opening.last.indexOf(1)));
  });

  testWidgets('a swipe builds no card again', (tester) async {
    await open(tester, await start(tester));
    await goTo(tester, 'Contact photo');
    final cards = find.byType(CallScene, skipOffstage: false);
    List<CallScene> scenes() => tester.widgetList<CallScene>(cards).toList();
    final before = scenes();
    expect(before, hasLength(3));

    final swipe = await tester.startGesture(tester.getCenter(find.byType(PageView)));
    for (var i = 0; i < 12; i++) {
      await swipe.moveBy(const Offset(-25, 0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await swipe.up();
    await BackgroundApp.settle(tester);
    expect(find.text('Your photo'), findsOneWidget);
    // Each is a whole call screen: building them as a swipe started, passed a card and ended made it stutter.
    final after = scenes();
    expect([for (final (i, scene) in after.indexed) identical(scene, before[i])], [true, true, true]);
  });

  testWidgets('another card keeps the photo for later, and shows it when I come back', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await goTo(tester, 'Your photo');
    await addPhoto(tester);
    await goTo(tester, 'Gradient');
    await apply(tester);
    expect(await saved(), 'gradient:aurora,auto');
    expect(files(app), hasLength(2));
    await reopen(tester);
    await goTo(tester, 'Your photo');
    expect(find.bySemanticsLabel('Change photo'), findsOneWidget);
  });

  testWidgets('a cancelled picker changes nothing, and a photo that can\'t be read says so', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await goTo(tester, 'Your photo');
    app.picked = null;
    await tester.tap(find.bySemanticsLabel('Add photo'));
    await BackgroundApp.settle(tester);
    expect(cropPage, findsNothing);
    for (final broken in [
      PlatformException(code: 'PHOTO'),
      Uint8List.fromList([1, 2, 3]),
    ]) {
      app.picked = broken;
      await tester.tap(find.bySemanticsLabel('Add photo'));
      await says(tester, "Couldn't use this photo. Try again.");
    }
    expect(find.bySemanticsLabel('Add photo'), findsOneWidget);
    expect(reports.where((r) => r.contains(': ')), ['call_bg_pick: platform PHOTO', startsWith('photo_decode: ')]);

    // No photo, nothing to apply.
    await tester.tap(find.text('Apply'));
    await says(tester, 'Add a photo first');
    expect(page, findsOneWidget);
  });

  testWidgets('Apply waits for the photo, and a second tap does nothing', (tester) async {
    final app = await start(tester);
    photo = (await tester.runAsync(() => picture(6000, 4000, (c) => c.drawColor(Colors.teal, BlendMode.src))))!;
    app.picked = photo;
    final smaller = Completer<Uint8List>();
    BackgroundApp.messenger.setMockMethodCallHandler(BackgroundApp.telecom, (call) async {
      app.calls.add(call);
      if (call.method == 'pickPhoto') return photo;
      if (call.method != 'cropPhoto') return null;
      return (call.arguments as Map)['width'] == 3464 ? smaller.future : crop;
    });
    await open(tester, app);
    await goTo(tester, 'Your photo');
    final add = find.bySemanticsLabel('Add photo');
    await tester.tap(add);
    await tester.tap(add, warnIfMissed: false);
    await useCrop(tester);
    expect(app.calls.where((c) => c.method == 'pickPhoto'), hasLength(1));
    await tester.tap(find.text('Apply'));
    await tester.tap(find.text('Apply'));
    await BackgroundApp.settle(tester);
    expect(page, findsOneWidget);
    expect(await saved(), isNull);
    smaller.complete(crop);
    await BackgroundApp.until(tester, () => page.evaluate().isEmpty);
    expect(find.text('Open the page'), findsOneWidget);
    final file = CallBackground.parse(await saved())!.file;
    expect(File('${app.dir.path}/call_bg_full/$file').readAsBytesSync(), crop);
  });

  testWidgets('when it can\'t be saved it says so, and stays to try again', (tester) async {
    final app = await start(tester);
    File('${app.dir.path}/call_bg').writeAsStringSync('in the way');
    await open(tester, app);
    await goTo(tester, 'Your photo');
    await addPhoto(tester);
    await tester.tap(find.text('Apply'));
    await says(tester, "Couldn't save the background. Try again.");
    expect(page, findsOneWidget);
    expect(await saved(), isNull);
    expect(reports.where((r) => r.startsWith('call_bg_save: file')), hasLength(1));
    File('${app.dir.path}/call_bg').deleteSync();
    await apply(tester);
    expect(page, findsNothing);
  });

  testWidgets('a saved photo whose file is gone shows Auto, and can be changed', (tester) async {
    final app = await start(tester);
    await DialerPrefs.instance.setCallBackground('all', 'photo:all-1.jpg');
    await open(tester, app);
    expect(tester.takeException(), isNull);
    expect(find.text('Your photo'), findsOneWidget);
    await tester.tap(find.text('Resize'));
    await says(tester, "Couldn't use this photo. Try again.");
    await addPhoto(tester, box: 'Change photo');
    await apply(tester);
    expect(files(app), hasLength(2));
  });

  group('a contact', () {
    testWidgets('follows all calls until something is chosen, and can go back to it', (tester) async {
      final app = await start(tester);
      await DialerPrefs.instance.setCallBackground('all', 'gradient:haze,mint');
      app.contactPhotos['7'] = photo;
      await open(tester, app, scope: '7');
      expect(find.text('Same as all calls'), findsOneWidget);
      expect(find.text('1 of 4'), findsOneWidget);
      expect(find.byType(EditorTool), findsNothing); // nothing of theirs to change
      expect(find.byTooltip('Preview'), findsOneWidget);
      expect(find.text('Ayesha'), findsWidgets);
      await apply(tester);
      expect(await saved('7'), isNull);

      await reopen(tester);
      await tester.drag(find.byType(PageView), const Offset(-280, 0));
      await BackgroundApp.settle(tester);
      expect(find.text('Gradient'), findsOneWidget);
      await apply(tester);
      expect(await saved('7'), 'gradient:haze,mint'); // starts from all calls'

      await reopen(tester);
      expect(find.text('2 of 4'), findsOneWidget);
      await goTo(tester, 'Contact photo');
      expect(find.text('This contact has no photo, so Auto shows'), findsNothing);
      final shown = tester.widgetList<CallScene>(find.byType(CallScene)).where((scene) => scene.photoFills);
      expect((shown.single.look!.photo! as MemoryImage).bytes, photo);
      await apply(tester);
      expect(await saved('7'), 'contact:0,original');
      expect(await saved(), 'gradient:haze,mint');

      await reopen(tester);
      expect(find.text('3 of 4'), findsOneWidget);
      await goTo(tester, 'Same as all calls');
      await apply(tester);
      expect(await saved('7'), isNull);
    });

    testWidgets('has their own answer buttons, and all calls\' again with Same as all calls', (tester) async {
      final app = await start(tester);
      final prefs = DialerPrefs.instance;
      List<String> cards() => [
        for (final scene in tester.widgetList<CallScene>(find.byType(CallScene, skipOffstage: false)))
          scene.answerStyle,
      ];
      await open(tester, app, scope: '7');
      await goTo(tester, 'Gradient');
      await tap(tester, 'Buttons');
      expect(cards().first, 'two'); // Same as all calls
      expect(cards().skip(1), everyElement('one'));
      expect(await prefs.contactAnswerStyle('7'), isNull); // not before Apply
      await apply(tester);
      expect((await prefs.contactAnswerStyle('7'), prefs.answerStyle.value), ('one', 'two'));

      await reopen(tester);
      expect(find.text('2 of 4'), findsOneWidget);
      expect(cards().skip(1), everyElement('one'));
      await goTo(tester, 'Same as all calls');
      await apply(tester);
      expect((await saved('7'), await prefs.contactAnswerStyle('7')), (null, null));
    });

    testWidgets('keeps all calls\' photo as their own copy', (tester) async {
      final app = await start(tester);
      Directory('${app.dir.path}/call_bg').createSync();
      File('${app.dir.path}/call_bg/all-1.jpg').writeAsBytesSync(crop);
      await DialerPrefs.instance.setCallBackground('all', 'photo:all-1.jpg,2,mono');
      await open(tester, app, scope: '7');
      await goTo(tester, 'Your photo');
      await apply(tester);
      final own = CallBackground.parse(await saved('7'))!;
      expect((own.kind, own.blur, own.style.name), (BackgroundKind.photo, 2, 'mono'));
      expect(own.file, startsWith('7-'));
      expect(files(app)..sort(), [own.file, 'all-1.jpg']);
    });

    testWidgets('a photo picked for them is kept while they\'re the same as all calls', (tester) async {
      final app = await start(tester);
      Directory('${app.dir.path}/call_bg').createSync();
      File('${app.dir.path}/call_bg/all-1.jpg').writeAsBytesSync(photo);
      await DialerPrefs.instance.setCallBackground('all', 'photo:all-1.jpg,2,mono');
      await open(tester, app, scope: '7');
      await goTo(tester, 'Your photo');
      await addPhoto(tester, box: 'Change photo');
      await goTo(tester, 'Same as all calls');
      CallScene scene(int card) => tester.widget<CallScene>(find.byType(CallScene, skipOffstage: false).at(card));
      // Still all calls' photo, not the one just picked.
      expect(scene(0).look!.photo, isA<FileImage>());
      await apply(tester);
      expect(await saved('7'), isNull);
      final kept = files(app).where((file) => file.startsWith('7-')).toSet();
      expect(kept, hasLength(1));
      expect(await saved(), 'photo:all-1.jpg,2,mono');

      await reopen(tester);
      expect(find.text('Same as all calls'), findsOneWidget);
      await goTo(tester, 'Your photo');
      await apply(tester);
      expect(CallBackground.parse(await saved('7'))!.file, kept.single);
    });

    testWidgets('without a photo is told why Contact photo looks like Auto', (tester) async {
      final app = await start(tester);
      await DialerPrefs.instance.setCallBackground('all', 'contact:0,original');
      await open(tester, app, scope: '7');
      expect(find.text('Same as all calls'), findsOneWidget);
      expect(find.text('This contact has no photo, so Auto shows'), findsOneWidget);
      await goTo(tester, 'Contact photo');
      expect(find.text('This contact has no photo, so Auto shows'), findsOneWidget);
      expect(tester.widgetList<CallScene>(find.byType(CallScene)).every((s) => !s.photoFills), isTrue);
    });
  });

  testWidgets('turning the phone keeps the choice', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await goTo(tester, 'Contact photo');
    app.size(tester, const Size(933, 420));
    await BackgroundApp.settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Contact photo'), findsOneWidget);
    expect(find.text('2 of 3'), findsOneWidget);
    await apply(tester);
    expect(await saved(), 'contact:0,original');
  });

  testWidgets('every control is named and at least 48 dp', (tester) async {
    final app = await start(tester);
    final handle = tester.ensureSemantics();
    await open(tester, app);
    for (final card in ['Gradient', 'Contact photo', 'Your photo']) {
      await goTo(tester, card);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    }
    await goTo(tester, 'Gradient');
    await tap(tester, 'Effects');
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await tester.tapAt(const Offset(210, 200));
    await BackgroundApp.settle(tester);
    await preview(tester);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await tester.pumpWidget(const SizedBox());
    handle.dispose();
  });

  testWidgets('a call looks the same size here at every Display size, as on a real call', (tester) async {
    final app = await start(tester);
    final size = DialerPrefs.instance.displaySize;
    addTearDown(() => size.value = 1);
    final name = find.text('Christina');
    (double, double)? card;
    Rect? full;
    for (final pages in [1.0, .9, 1.2]) {
      size.value = pages;
      await open(tester, app);
      // As shares of the card, which is a little smaller where larger controls leave less room.
      final screen = tester.getRect(find.byType(CallMiniature).first);
      final small = tester.getRect(name.first);
      final share = (small.width / screen.width, (small.top - screen.top) / screen.height);
      double sharpness(Finder of) => MediaQuery.devicePixelRatioOf(tester.element(of));
      final sharp = sharpness(name.first);
      await preview(tester);
      final large = tester.getRect(find.descendant(of: find.byType(CallPreviewScreen), matching: name));
      card ??= share;
      full ??= large;
      expect(share.$1, closeTo(card.$1, .002), reason: 'the card at $pages');
      expect(share.$2, closeTo(card.$2, .002), reason: 'the card at $pages');
      expect((large.topLeft - full.topLeft).distance, lessThan(.5), reason: 'the preview at $pages');
      expect((large.bottomRight - full.bottomRight).distance, lessThan(.5), reason: 'the preview at $pages');
      // Else the preview would grow without the caller's photo, still being decoded at its size.
      expect(sharpness(find.descendant(of: find.byType(CallPreviewScreen), matching: name)), closeTo(sharp, 1e-6));
      // The card is the preview, small.
      expect(share.$1, closeTo(large.width / 420, .002), reason: 'at $pages');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a tap on the card grows it to the preview, and closing shrinks it back', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    final card = tester.getRect(find.byType(CallMiniature).first);
    final scene = find.descendant(of: find.byType(CallPreviewScreen), matching: find.byType(CallScene));
    const screen = Rect.fromLTWH(0, 0, 420, 933);

    /// How far the preview is from the card (0) to the screen (1), always over the card and in its shape.
    double grown() {
      final rect = tester.getRect(scene);
      expect(rect.width / rect.height, closeTo(420 / 933, .001));
      expect(rect.inflate(.5).contains(card.topLeft) && rect.inflate(.5).contains(card.bottomRight), isTrue);
      return (rect.width - card.width) / (screen.width - card.width);
    }

    Future<List<double>> film({required bool opening}) async {
      final seen = <double>[];
      for (var i = 0; i < 40 && scene.evaluate().isNotEmpty; i++) {
        seen.add(grown());
        // One picture of the call, complete from the start: nothing fades in on it as it grows.
        if (seen.last < .99 && seen.last > .01) {
          final picture = find.descendant(of: find.byType(CallPreviewScreen), matching: find.byType(SnapshotWidget));
          expect(tester.widget<SnapshotWidget>(picture).controller.allowSnapshotting, isTrue);
          if (opening) expect(tester.widget<CallScene>(scene).still, isTrue);
        }
        await tester.pump(const Duration(milliseconds: 16));
      }
      return seen;
    }

    await tester.tapAt(card.center);
    await tester.pump();
    await tester.pump();
    final opening = await film(opening: true);
    expect(opening.first, closeTo(0, .01));
    for (var i = 1; i < opening.length; i++) {
      expect(opening[i], greaterThanOrEqualTo(opening[i - 1] - 1e-6), reason: 'it never goes back');
    }
    // Most of the way in a third of the time, then ever slower.
    expect(opening[13], greaterThan(.75));
    expect(tester.getRect(scene), screen);

    await tester.tap(find.byTooltip('Close preview'));
    await tester.pump();
    final closing = await film(opening: false);
    expect(closing.first, closeTo(1, .01));
    expect(closing.last, closeTo(0, .02));
    expect(find.byType(CallPreviewScreen), findsNothing);
    expect(tester.getRect(find.byType(CallMiniature).first), card);

    // Android's back swipe: it follows the finger, and shrinks on from there as quickly.
    final glass = find.descendant(of: find.byType(CallPreviewScreen), matching: find.byType(CallGlass));
    bool blurred() => tester.widgetList<CallGlass>(glass).every((button) => button.blur);
    await tester.tapAt(card.center);
    await BackgroundApp.settle(tester);
    expect(blurred(), isTrue);
    await backGesture(tester, 'startBackGesture');
    await backGesture(tester, 'updateBackGestureProgress', .3);
    expect(grown(), closeTo(.7, .01));
    expect(blurred(), isFalse, reason: 'too slow to draw as the page moves');
    await backGesture(tester, 'cancelBackGesture');
    await BackgroundApp.settle(tester);
    expect(tester.getRect(scene), screen);
    expect(blurred(), isTrue);

    await backGesture(tester, 'startBackGesture');
    await backGesture(tester, 'updateBackGestureProgress', .3);
    await backGesture(tester, 'commitBackGesture');
    final swiped = await film(opening: false);
    expect(swiped.first, closeTo(.7, .01), reason: 'not back to full size first');
    for (var i = 1; i < swiped.length; i++) {
      expect(swiped[i], lessThanOrEqualTo(swiped[i - 1] + 1e-6), reason: 'it never goes back');
      expect(swiped[i], lessThanOrEqualTo(closing[i] + .01), reason: 'no slower than by its button');
    }
    expect(find.byType(CallPreviewScreen), findsNothing);
    expect(tester.getRect(find.byType(CallMiniature).first), card);
  });

  for (final scope in ['all', '7']) {
    testWidgets('an empty Your photo shows the sample photo ($scope), but asks for one', (tester) async {
      final app = await start(tester);
      await open(tester, app, scope: scope);
      await goTo(tester, 'Your photo');
      final look = tester
          .widgetList<CallBackdrop>(find.byType(CallBackdrop))
          .map((b) => b.look!)
          .singleWhere((look) => look.photo is AssetImage);
      expect(CallPictures.instance.photo(look), isNotNull, reason: 'it could be read');
      expect(reports.where((r) => r.contains(': ')), isEmpty);
      await tester.tapAt(const Offset(210, 450));
      await says(tester, 'Add a photo first');
      expect(find.byType(CallPreviewScreen), findsNothing);
      await tester.tap(find.text('Apply'));
      await says(tester, 'Add a photo first');
      expect(await saved(scope), isNull);
      expect(files(app), isEmpty);
    });
  }

  testWidgets('Buttons changes the card without a word, except to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    final app = await start(tester);
    await open(tester, app);
    String now() => tester.getSemantics(find.bySemanticsLabel('Buttons')).value;
    expect(now(), '2 buttons');
    for (final style in ['1 button', '2 buttons']) {
      await tester.tap(find.bySemanticsLabel('Buttons'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(style), findsNothing);
      expect(now(), style);
      expect(tester.takeAnnouncements().map((a) => a.message), [style]);
    }
    await BackgroundApp.settle(tester);
    handle.dispose();
  });

  testWidgets('the On call preview has no running time', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await preview(tester);
    await tap(tester, 'On call');
    expect(find.text('Connected'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining(RegExp(r'\d:\d\d')), findsNothing);
  });

  for (final photo in [false, true]) {
    testWidgets('${photo ? 'photo' : 'gradient'} Effects hold still, and a pull down closes them', (tester) async {
      final app = await start(tester);
      await open(tester, app);
      if (photo) {
        await goTo(tester, 'Your photo');
        await addPhoto(tester);
      }
      final sheet = find.byType(BottomSheet);
      final title = find.descendant(of: sheet, matching: find.text('Effects'));
      final effects = find.widgetWithText(EditorTool, 'Effects');
      // From the bar at the top, and from the middle of the sheet.
      for (final hold in ['bar', 'middle']) {
        await tester.tap(effects);
        await BackgroundApp.settle(tester);
        final at = tester.getRect(sheet);
        final from = hold == 'bar' ? Offset(at.center.dx, at.top + 12) : Offset(at.left + 8, at.center.dy);

        // Up: nothing moves.
        final (still, colour) = (tester.getTopLeft(title), find.text(photo ? 'Glow' : 'Colour'));
        final below = tester.getTopLeft(colour);
        final up = await tester.startGesture(from);
        await up.moveBy(const Offset(0, -30));
        await up.moveBy(const Offset(0, -60));
        await tester.pump();
        expect((tester.getTopLeft(title), tester.getTopLeft(colour)), (still, below), reason: hold);
        await up.up();
        await BackgroundApp.settle(tester);

        // Down: it follows the finger, and goes.
        final down = await tester.startGesture(from);
        await down.moveBy(const Offset(0, 30));
        await down.moveBy(Offset(0, at.height * .6));
        await tester.pump();
        expect(tester.getTopLeft(title).dy - still.dy, greaterThan(at.height * .5), reason: hold);
        await down.up();
        await BackgroundApp.settle(tester);
        expect(sheet, findsNothing, reason: hold);
      }
    });
  }

  /// Whether the buttons over the preview are on screen.
  bool shown(WidgetTester tester) => tester.getRect(find.byTooltip('Close preview')).bottom > 0;

  testWidgets('nothing in the preview or on the cards reaches the phone', (tester) async {
    final app = await start(tester);
    final handle = tester.ensureSemantics();
    await open(tester, app);

    /// Touches, holds, drags and types all over the screen, then asks the phone what it heard.
    Future<void> poke(String where) async {
      app.calls.clear();
      for (var y = 120.0; y < 933; y += 45) {
        for (var x = 30.0; x < 420; x += 45) {
          await tester.tapAt(Offset(x, y));
          await tester.pump(const Duration(milliseconds: 16));
        }
      }
      for (final y in [650.0, 710.0, 790.0, 860.0]) {
        for (final by in const [Offset(0, -260), Offset(0, 200), Offset(260, 0), Offset(-260, 0)]) {
          await tester.dragFrom(Offset(210, y), by);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.longPressAt(Offset(60, y));
      }
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(focused?.findAncestorWidgetOfExactType<CallScene>(), isNull, reason: where);
      }
      for (final key in [LogicalKeyboardKey.digit5, LogicalKeyboardKey.numpadAdd]) {
        await tester.sendKeyEvent(key);
      }
      await BackgroundApp.settle(tester);
      expect(app.calls.map((c) => c.method), isEmpty, reason: where);
    }

    for (final style in ['two', 'one']) {
      if (style == 'one') await tap(tester, 'Buttons');
      await preview(tester);
      for (final tab in ['Incoming', 'On call']) {
        await tap(tester, tab);
        await poke('$style buttons, $tab');
        expect(find.byType(CallPreviewScreen), findsOneWidget);
        for (final spoken in ['Answer', 'Decline', 'End call', 'Mute', 'Speaker', 'SMS reply']) {
          expect(find.bySemanticsLabel(spoken), findsNothing, reason: 'a screen reader could press $spoken');
        }
        // The taps may have hidden the buttons over it.
        if (!shown(tester)) {
          await tester.tapAt(const Offset(210, 450));
          await BackgroundApp.settle(tester);
        }
      }
      await tester.tap(find.byTooltip('Close preview'));
      await BackgroundApp.settle(tester);
    }
    handle.dispose();
  });

  testWidgets('call screen effects are saved at once, whatever Cancel does', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await preview(tester);
    await tester.tap(find.byTooltip('Call screen effects'));
    await BackgroundApp.settle(tester);
    expect(Theme.of(tester.element(find.text('Effects off'))).brightness, Brightness.dark, reason: 'in light mode too');
    await tester.tap(find.text('Effects off'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('For all calls, saved right away'), findsOneWidget);
    await BackgroundApp.settle(tester);
    await tester.binding.handlePopRoute(); // the preview
    await BackgroundApp.settle(tester);
    await tap(tester, 'Cancel');
    expect(DialerPrefs.instance.callEffects.value, 'off');
    await DialerPrefs.instance.loadCallEffects();
    expect(DialerPrefs.instance.callEffects.value, 'off');
  });

  group('the button colour', () {
    /// What the call buttons on the first of [on] are coloured from.
    Color? tone(WidgetTester tester, Finder on) =>
        tester.widget<CallTone>(find.descendant(of: on, matching: find.byType(CallTone)).first).colour;
    final effects = find.widgetWithText(EditorTool, 'Effects');
    Finder dot(String name) => find.bySemanticsLabel('Button colour, $name');

    /// Whether the preview's colours can be seen, which a screen reader must agree with.
    bool offers(WidgetTester tester) {
      final call = find.byType(CallPreviewScreen);
      final balls = find.descendant(of: call, matching: find.byType(TintBall));
      final seen = balls.evaluate().isNotEmpty && tester.getRect(balls.first).top < tester.getRect(call).bottom;
      expect(find.semantics.byLabel('Button colour, Main').evaluate(), hasLength(seen ? 1 : 0));
      return seen;
    }

    testWidgets('is picked in Effects or in the preview, shows at once, and is saved by Apply', (tester) async {
      final app = await start(tester);
      app.cropped = photo;
      await open(tester, app);
      await goTo(tester, 'Your photo');
      await addPhoto(tester);
      final card = find.byKey(const ValueKey('card 2'));
      Map<ButtonTint, Color> shades() => CallPictures.instance
          .photo(tester.widget<CallBackdrop>(find.descendant(of: card, matching: find.byType(CallBackdrop))).look!)!
          .mood
          .shades;
      expect(tone(tester, card), shades()[ButtonTint.main], reason: 'as it always was');

      await tester.tap(effects);
      await BackgroundApp.settle(tester);
      final tiles = find.descendant(
        of: find.descendant(of: find.byType(BottomSheet), matching: find.byType(PickRing)),
        matching: find.byType(ClipRSuperellipse),
      );
      final rings = find.descendant(of: find.byType(BottomSheet), matching: find.byType(PickRing));
      final accent = tester.element(rings.first).palette.accent;
      expect(tester.widgetList<PickRing>(rings).map((ring) => ring.color), everyElement(accent));
      final at = [for (final tile in tiles.evaluate()) tester.getRect(find.byWidget(tile.widget))];
      expect(at, hasLength(PhotoStyle.values.length + ButtonTint.values.length));
      final (styles, colours) = (at.take(3).toList(), at.skip(3).toList());
      // Both rows go all the way across, as the slider does.
      final slider = tester.getRect(find.byType(StepSlider));
      for (final row in [styles, colours]) {
        expect(row.first.left, closeTo(slider.left, 1));
        expect(row.last.right, closeTo(slider.right, 1));
        expect(row.map((tile) => tile.width), everyElement(closeTo(row.first.width, .01)));
        for (var i = 1; i < row.length; i++) {
          expect(row[i].left - row[i - 1].right, closeTo(styles[1].left - styles[0].right, .01), reason: 'one gap');
        }
      }
      expect(styles[1].left - styles[0].right, lessThan(20));
      final painted = find.descendant(of: tiles, matching: find.byType(CustomPaint));
      expect(tester.widgetList<CustomPaint>(painted).map((tile) => (tile.painter as dynamic).gradient), [
        for (final tint in ButtonTint.values) CallGradient.from(GradientPattern.aurora, [shades()[tint]!]),
      ]);
      await tap(tester, 'Clear');
      expect(tone(tester, card), shades()[ButtonTint.clear]);
      await tester.binding.handlePopRoute();
      await BackgroundApp.settle(tester);

      await preview(tester);
      final call = find.byType(CallPreviewScreen);
      expect(tone(tester, call), shades()[ButtonTint.clear]);
      final screen = tester.getRect(call), tabs = find.byType(FilterTabs);
      expect(tester.getCenter(tabs).dx, closeTo(screen.center.dx, .5));
      expect(offers(tester), isFalse, reason: 'the buttons it colours come with the call');
      await tap(tester, 'On call');
      expect(tester.getCenter(tabs).dx, closeTo(screen.center.dx, .5));
      for (final name in ['Main', 'Vivid', 'Blend', 'Clear']) {
        expect(tester.getSize(dot(name)).shortestSide, greaterThanOrEqualTo(48));
        expect(tester.getRect(dot(name)).top, greaterThan(tester.getRect(find.text('Dial pad').last).bottom));
        expect(tester.getRect(dot(name)).bottom, lessThan(screen.bottom));
      }
      await tester.tap(dot('Vivid'));
      await BackgroundApp.settle(tester);
      expect(tone(tester, call), shades()[ButtonTint.vivid]);
      // Hidden with the rest, and back.
      await tester.tapAt(const Offset(210, 450));
      await BackgroundApp.settle(tester);
      expect(offers(tester), isFalse);
      await tester.tapAt(const Offset(210, 450));
      await BackgroundApp.settle(tester);
      expect(offers(tester), isTrue);
      await tester.tap(find.byTooltip('Close preview'));
      await BackgroundApp.settle(tester);
      expect(tone(tester, card), shades()[ButtonTint.vivid]);

      expect(await saved(), isNull);
      await apply(tester);
      expect(CallBackground.parse(await saved())!.tint, ButtonTint.vivid);
      await reopen(tester);
      expect(tone(tester, card), shades()[ButtonTint.vivid]);
    });

    testWidgets('and the styles stay level under names of any length', (tester) async {
      final app = await start(tester);
      app.contactPhotos['7'] = photo;
      await DialerPrefs.instance.setCallBackground('7', 'contact:0,original');
      await app.show(
        tester,
        const CallBackgroundScreen(scope: '7', name: 'Ayesha', number: '0300 7654321'),
        locale: const Locale('ru'),
        text: 2,
      );
      await tester.tap(find.widgetWithText(EditorTool, 'Эффекты'));
      await BackgroundApp.settle(tester);
      final rings = find.descendant(of: find.byType(BottomSheet), matching: find.byType(PickRing));
      final tops = [for (final ring in rings.evaluate()) tester.getRect(find.byWidget(ring.widget)).top];
      expect(tops, hasLength(7));
      expect(tops.take(3).toSet(), hasLength(1));
      expect(tops.skip(3).toSet(), hasLength(1));
    });

    testWidgets('is only offered where it would show', (tester) async {
      final app = await start(tester);
      app.contactPhotos['7'] = photo;
      await DialerPrefs.instance.setCallBackground('all', 'contact:0,original');
      await open(tester, app, scope: '7');

      Future<void> offered(bool there, String where, {bool sheet = true}) async {
        await preview(tester);
        await tap(tester, 'On call');
        expect(offers(tester), there, reason: where);
        await tester.tap(find.byTooltip('Close preview'));
        await BackgroundApp.settle(tester);
        if (!sheet) return;
        await tester.tap(effects);
        await BackgroundApp.settle(tester);
        expect(find.text('Button colour'), there ? findsOneWidget : findsNothing, reason: where);
        await tester.binding.handlePopRoute();
        await BackgroundApp.settle(tester);
      }

      await offered(false, 'same as all calls', sheet: false);
      await goTo(tester, 'Gradient');
      await offered(false, 'a gradient');
      await goTo(tester, 'Contact photo');
      await offered(true, 'a photo');
      // A low split window has no room for them; a phone on its side does.
      await preview(tester);
      await tap(tester, 'On call');
      for (final (size, there) in const [(Size(420, 520), false), (Size(910, 420), true), (Size(420, 933), true)]) {
        app.size(tester, size, screen: const Size(420, 933));
        await BackgroundApp.settle(tester);
        expect(offers(tester), there, reason: '$size');
      }
      await tester.tap(find.byTooltip('Close preview'));
      await BackgroundApp.settle(tester);
      DialerPrefs.instance.callEffects.value = 'reduced';
      await BackgroundApp.settle(tester);
      await offered(false, 'flat buttons');
    });
  });

  testWidgets('a tap hides and shows the preview\'s buttons', (tester) async {
    final app = await start(tester);
    await open(tester, app);
    await preview(tester);
    expect(shown(tester), isTrue);
    await tester.tapAt(const Offset(210, 450));
    await BackgroundApp.settle(tester);
    expect(shown(tester), isFalse);
    await tester.tapAt(const Offset(210, 450));
    await BackgroundApp.settle(tester);
    expect(shown(tester), isTrue);
  });
}
