import 'dart:io';
import 'dart:ui' as ui;

import 'package:dialer/app/layout.dart';
import 'package:dialer/features/contacts/editor/contact_editor_screen.dart';
import 'package:dialer/features/photo_crop/crop_math.dart';
import 'package:dialer/features/photo_crop/photo_crop_screen.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:dialer/widgets/letter_avatar.dart';
import 'package:dialer/widgets/editor_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'real_font.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const telecom = MethodChannel('com.syedarhamraza.dialer/telecom');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// 800x600: red, green, blue and white quarters.
  late Uint8List photo;

  /// The last call photo's result, and what its Preview was asked to show.
  CroppedPhoto? cut;
  final previewed = <Uint8List>[];

  /// What the native crop answers with (any decodable image does), or null to fail.
  Uint8List? cropped;
  final crops = <Map<Object?, Object?>>[];

  setUpAll(loadRealFont);

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final (i, colour) in const [Colors.red, Colors.green, Colors.blue, Colors.white].indexed) {
      canvas.drawRect(Rect.fromLTWH(i % 2 * 400, i ~/ 2 * 300, 400, 300), Paint()..color = colour);
    }
    final image = recorder.endRecording().toImageSync(800, 600);
    photo = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    // Not the picked photo, so a caller that skips the crop fails.
    final small = ui.PictureRecorder();
    Canvas(small).drawPaint(Paint());
    final result = small.endRecording().toImageSync(8, 8);
    cropped = (await result.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    crops.clear();
    previewed.clear();
    messenger.setMockMethodCallHandler(telecom, (call) async {
      switch (call.method) {
        case 'pickPhoto' || 'takePhoto':
          return photo;
        case 'cropPhoto':
          crops.add(call.arguments as Map<Object?, Object?>);
          return cropped ?? (throw PlatformException(code: 'FAILED'));
        case 'getContactAccounts':
          return <Object?>[];
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_contacts'), (call) async {
      if (call.method == 'groups.getAll' || call.method == 'groups.getOf') return <Object?>[];
      return null;
    });
  });

  Widget app(Widget home, {Locale? locale, double text = 1, TextDirection? direction}) => MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: OneUITheme.darkTheme,
    scrollBehavior: OneUITheme.scrollBehavior,
    builder: (context, child) => DesignWidth(
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
          child: Directionality(textDirection: direction ?? TextDirection.ltr, child: child!),
        ),
      ),
    ),
    home: home,
  );

  void phone(WidgetTester tester, [Size size = const Size(420, 933)]) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Lets the photo decode, then the page and the photo come to rest.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pump(const Duration(seconds: 1));
  }

  /// The crop screen over a page; the returned list gets its result.
  Future<List<Uint8List?>> open(
    WidgetTester tester, {
    double aspect = 1,
    int max = 720,
    bool call = false,
    CropFraming? start,
    Locale? locale,
    double text = 1,
    TextDirection? direction,
  }) async {
    final results = <Uint8List?>[];
    await tester.pumpWidget(
      app(
        locale: locale,
        text: text,
        direction: direction,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                call
                    ? (cut = await Navigator.of(context).push<CroppedPhoto>(
                        MaterialPageRoute(
                          builder: (_) => PhotoCropScreen(
                            photo: photo,
                            aspect: aspect,
                            max: max,
                            start: start,
                            over: const Placeholder(),
                            onPreview: (_, jpeg, _, _) async => previewed.add(jpeg),
                          ),
                        ),
                      ))?.jpeg
                    : await cropPhoto(context, photo, aspect: aspect, max: max),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await settle(tester);
    return results;
  }

  Rect region(Map<Object?, Object?> c) =>
      Rect.fromLTRB(c['left']! as double, c['top']! as double, c['right']! as double, c['bottom']! as double);

  void expectRect(Rect a, Rect b) {
    for (final (x, y) in [(a.left, b.left), (a.top, b.top), (a.right, b.right), (a.bottom, b.bottom)]) {
      expect(x, closeTo(y, 1e-3), reason: '$a is not $b');
    }
  }

  testWidgets('Done saves the centred square, and returns the cropped bytes', (tester) async {
    phone(tester);
    final results = await open(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.byType(PhotoCropScreen), findsNothing);
    expect(results, [cropped]);
    expectRect(region(crops.single), const Rect.fromLTRB(.125, 0, .875, 1));
    expect((crops.single['turns'], crops.single['width'], crops.single['height']), (0, 600, 600));
  });

  testWidgets('dragging past the edge springs back to a filled frame', (tester) async {
    phone(tester);
    await open(tester);
    await tester.drag(find.byType(PhotoCropScreen), const Offset(390, 200));
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    // Its left edge, at full height: nothing beyond the photo.
    expectRect(region(crops.single), const Rect.fromLTRB(0, 0, .75, 1));
  });

  testWidgets('pinching zooms in only as far as stays sharp', (tester) async {
    phone(tester);
    await open(tester, max: 400);
    final centre = tester.getCenter(find.byType(PhotoCropScreen));
    final a = await tester.startGesture(centre - const Offset(20, 0));
    final b = await tester.startGesture(centre + const Offset(20, 0));
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(-15, 0));
      await b.moveBy(const Offset(15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    // 200 of the photo's pixels, half of the 400 it may be saved at.
    expect(region(crops.single).width * 800, closeTo(200, .5));
    expect(crops.single['width'], 200);
  });

  testWidgets('Rotate turns it clockwise, even with a finger on the photo, and Reset undoes everything', (
    tester,
  ) async {
    phone(tester);
    await open(tester, aspect: 9 / 20, max: 2400, call: true);
    final finger = await tester.startGesture(tester.getCenter(find.byType(PhotoCropScreen)));
    await finger.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.text('Rotate'));
    await settle(tester);
    await finger.moveBy(const Offset(0, 40));
    await finger.up();
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(crops.single['turns'], 1);
    // Turned, the photo's whole width runs down the phone.
    final sideways = region(crops.single);
    expect(sideways.width, closeTo(1, 1e-3));
    expect(sideways.width * 800 / (sideways.height * 600), closeTo(20 / 9, 1e-3));
    expect(crops.single['height'], 800);

    await tester.tap(find.text('Open'));
    await settle(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Rotate'));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('Reset'));
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(crops.last['turns'], 0);
    expect(region(crops.last).center, within(distance: 1e-3, from: const Offset(.5, .5)));
    expect(region(crops.last).height, closeTo(1, 1e-3));
  });

  testWidgets('Cancel and Back return nothing', (tester) async {
    phone(tester);
    final results = await open(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    await tester.tap(find.text('Open'));
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(results, [null, null]);
    expect(crops, isEmpty);
  });

  testWidgets('a failed crop says so and stays open to try again', (tester) async {
    phone(tester);
    final answer = cropped;
    cropped = null;
    final results = await open(tester);
    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Couldn't use this photo. Try again."), findsOneWidget);
    expect(find.byType(PhotoCropScreen), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    cropped = answer;
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(results, [cropped]);
  });

  testWidgets('an unreadable photo says so and closes only itself', (tester) async {
    phone(tester);
    photo = Uint8List.fromList([1, 2, 3]);
    final results = await open(tester);
    expect(results, [null]);
    expect(find.text('Open'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('with animations off it moves at once', (tester) async {
    phone(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    await tester.tap(find.text('Rotate'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(crops.single['turns'], 1);
  });

  for (final (name, size, locale, direction) in [
    ('small phone, large German text', const Size(320, 640), const Locale('de'), TextDirection.ltr),
    ('Arabic, right to left', const Size(360, 780), const Locale('ar'), TextDirection.rtl),
    ('landscape', const Size(780, 360), const Locale('ru'), TextDirection.ltr),
    ('split screen', const Size(360, 260), const Locale('fr'), TextDirection.ltr),
  ]) {
    testWidgets('fits: $name', (tester) async {
      phone(tester, size);
      await open(tester, aspect: 9 / 20, max: 2400, call: true, locale: locale, text: 2, direction: direction);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(lookupAppLocalizations(locale).done));
      await settle(tester);
      expect(crops.single['height'], 600);
    });
  }

  testWidgets('a call photo opens as it was framed, zooms back out, and shows its preview', (tester) async {
    phone(tester);
    // Small enough that this photo can be zoomed.
    await open(tester, aspect: .5, max: 600, call: true, start: const CropFraming(.6, .5, 2, 1));
    await tester.tap(find.text('Preview'));
    await settle(tester);
    expect(previewed, [cropped]);
    expect(find.byType(PhotoCropScreen), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(cut!.framing.stored, const CropFraming(.6, .5, 2, 1).stored);
    // Turned, the frame is as high as half of the photo's width, twice zoomed in.
    expect(region(crops.last).width, closeTo(.5, 1e-3));

    await tester.tap(find.text('Open'));
    await settle(tester);
    await tester.tap(find.text('Reset'));
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(region(crops.last).height, closeTo(1, 1e-3));
    expect(cut!.framing.stored, const CropFraming(.5, .5, 1, 0).stored);
  });

  testWidgets("a call photo never shows outside the call's frame, zoomed in too", (tester) async {
    phone(tester);
    await open(tester, aspect: .5, max: 600, call: true, start: const CropFraming(.5, .5, 2, 0));
    final frame = tester.getRect(find.byType(EditorFrame));
    final drawn = tester.renderObject<RenderRepaintBoundary>(
      find
          .ancestor(
            of: find.byWidgetPredicate((w) => w is CustomPaint && w.size == Size.infinite),
            matching: find.byType(RepaintBoundary),
          )
          .first,
    );
    final (pixels, width) = (await tester.runAsync(() async {
      final image = await drawn.toImage();
      return ((await image.toByteData())!, image.width);
    }))!;
    int alpha(Offset at) => pixels.getUint8((at.dy.floor() * width + at.dx.floor()) * 4 + 3);
    expect(alpha(frame.center + const Offset(9, 9)), 255);
    for (final (outside, inside) in [
      (frame.topLeft + const Offset(4, 4), frame.centerLeft + const Offset(4, 0)),
      (frame.topRight + const Offset(-4, 4), frame.centerRight + const Offset(-4, 0)),
      (frame.bottomLeft + const Offset(4, -4), frame.bottomCenter + const Offset(0, -4)),
      (frame.centerRight + const Offset(4, 0), frame.topCenter + const Offset(0, 4)),
    ]) {
      expect(alpha(outside), 0, reason: 'outside at $outside');
      expect(alpha(inside), 255, reason: 'inside at $inside');
    }
  });

  testWidgets('without touching the photo it still moves and zooms', (tester) async {
    phone(tester);
    final handle = tester.ensureSemantics();
    await open(tester, aspect: .5, max: 600, call: true);
    final node = tester.getSemantics(find.bySemanticsLabel('Drag to move · pinch to zoom').first);
    for (final action in [SemanticsAction.increase, SemanticsAction.increase, SemanticsAction.scrollLeft]) {
      tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(node.id, action);
      await settle(tester);
    }
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(cut!.framing.zoom, closeTo(1.5625, 1e-3));
    expect(cut!.framing.x, greaterThan(.5));
    handle.dispose();
  });

  testWidgets('contact photo: gallery and camera both go through a square crop, Cancel keeps the old one', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(app(const ContactEditorScreen()));
    await settle(tester);
    Uint8List? shown() => tester.widget<LetterAvatar>(find.byType(LetterAvatar).first).photo;
    Future<void> pick(String from) async {
      await tester.tap(find.text('Change'));
      await settle(tester);
      await tester.tap(find.text(from));
      await settle(tester);
      expect(find.byType(PhotoCropScreen), findsOneWidget);
    }

    await pick('Camera');
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(shown(), cropped);
    expect((crops.single['width'], crops.single['height']), (600, 600));

    await pick('Select photos');
    await tester.tap(find.text('Cancel').last);
    await settle(tester);
    expect(shown(), cropped);
    expect(crops, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('previews', skip: !const bool.fromEnvironment('CROP_PREVIEWS'), (tester) async {
    phone(tester);
    for (final (name, aspect) in [('avatar', 1.0), ('call', 420 / 933)]) {
      await open(tester, call: name == 'call', aspect: aspect, max: 2400);
      await tester.runAsync(() async {
        final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
        final png = await (await layer.toImage(Offset.zero & const Size(420, 933)))
            .toByteData(format: ui.ImageByteFormat.png);
        await File('build/crop-previews/$name.png').create(recursive: true);
        await File('build/crop-previews/$name.png').writeAsBytes(png!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
    }
  });
}
