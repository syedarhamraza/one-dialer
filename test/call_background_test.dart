import 'dart:io';
import 'dart:math' as math;

import 'package:dialer/core/crash_reporting.dart';
import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/features/in_call/call_backdrop.dart';
import 'package:dialer/features/in_call/call_background.dart';
import 'package:dialer/features/in_call/call_gradients.dart';
import 'package:dialer/features/in_call/call_pictures.dart';
import 'package:dialer/features/photo_crop/crop_math.dart';
import 'package:dialer/widgets/letter_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'call_background_harness.dart';

/// The swatches before the gradients existed.
const oldSwatches = [0xFF2F80ED, 0xFF14B8A6, 0xFF22C55E, 0xFFF59E0B, 0xFFF97316, 0xFFEF4444, 0xFFEC4899, 0xFF8B5CF6];

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  /// A support folder of its own, and the backgrounds reading from it.
  Future<Directory> folder() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = await Directory.systemTemp.createTemp('call_bg_test');
    addTearDown(() => dir.delete(recursive: true));
    CallBackgrounds.instance.useFolder('${dir.path}/call_bg');
    CallBackgrounds.instance.newCall();
    return dir;
  }

  List<String> files(Directory dir) => [
    for (final f in dir.listSync(recursive: true).whereType<File>()) f.path.split(RegExp(r'[/\\]')).last,
  ];

  group('saved backgrounds', () {
    test('everything saved before the gradients still shows what was picked', () {
      expect(CallBackground.parse('auto:'), const CallBackground.gradient());
      expect(CallBackground.parse('contact:'), const CallBackground.contactPhoto());
      expect(CallBackground.parse('photo:12-34.jpg'), const CallBackground.photo('12-34.jpg'));
      // Blur & dim is the blur step nearest to it.
      expect(CallBackground.parse('contact:soft'), const CallBackground.contactPhoto(blur: 4));
      expect(CallBackground.parse('soft:12-34.jpg'), const CallBackground.photo('12-34.jpg', blur: 4));
      for (final argb in oldSwatches) {
        final background = CallBackground.parse('color:${argb.toRadixString(16)}')!;
        expect((background.kind, background.pattern), (BackgroundKind.gradient, GradientPattern.aurora));
        final (was, now) = (
          HSLColor.fromColor(Color(argb)),
          HSLColor.fromColor(background.gradient(const []).palette.main),
        );
        final apart = (was.hue - now.hue).abs();
        expect(math.min(apart, 360 - apart), lessThan(2), reason: argb.toRadixString(16));
      }
    });

    test('every new choice reads back as it was saved', () {
      for (final background in [
        for (final pattern in GradientPattern.values)
          for (final colour in [CallBackground.auto, '#2f80ed', ...CallPalette.named.keys])
            CallBackground.gradient(pattern, colour),
        for (var blur = 0; blur <= 5; blur++)
          for (final style in PhotoStyle.values) ...[
            CallBackground.contactPhoto(blur: blur, style: style),
            CallBackground.photo('all-1.jpg', blur: blur, style: style),
            CallBackground.photo('all-1.jpg', blur: blur, style: style, framing: const CropFraming(.25, .5, 1.5, 3)),
          ],
        for (final tint in ButtonTint.values) ...[
          CallBackground.contactPhoto(blur: 1, tint: tint),
          CallBackground.photo('all-1.jpg', tint: tint),
          CallBackground.photo('all-1.jpg', tint: tint, framing: const CropFraming(.25, .5, 1.5, 3)),
        ],
      ]) {
        final read = CallBackground.parse(background.stored);
        expect(read, background);
        expect(read!.framing?.stored, background.framing?.stored);
        expect(read.tint, background.tint);
      }
      // The main colour is what every photo saved before the others has.
      expect(const CallBackground.contactPhoto(blur: 1).stored, 'contact:1,original');
    });

    test('an unreadable value is no choice, and a damaged one keeps what it can', () {
      for (final bad in [
        null,
        '',
        'color:zz',
        'photo:',
        'photo:../x.jpg',
        'photo:a/b.jpg',
        'soft:',
        'soft:../x.jpg',
        'x:1',
      ]) {
        expect(CallBackground.parse(bad), isNull, reason: '$bad');
      }
      expect(CallBackground.parse('gradient:swirl,plaid'), const CallBackground.gradient());
      expect(CallBackground.parse('contact:9,neon'), const CallBackground.contactPhoto(blur: 5));
      expect(CallBackground.parse('photo:a.jpg,2,mono,x,y')?.framing, isNull);
    });
  });

  test("a call shows the contact's own choice, else the one for all calls, else Auto", () {
    const mint = CallBackground.gradient(GradientPattern.bloom, 'mint'),
        iris = CallBackground.gradient(GradientPattern.haze, 'iris');
    const contactPhoto = CallBackground.contactPhoto(blur: 2, style: PhotoStyle.mono);
    final photo = MemoryImage(Uint8List(1));
    final auto = CallLook(CallGradient.from(GradientPattern.aurora, [callerColour('Test')]));
    CallGradient named(GradientPattern p, String n) => CallGradient.named(p, n);
    expect(callLook(own: mint, all: iris, callerPhoto: photo), CallLook(named(GradientPattern.bloom, 'mint')));
    expect(callLook(all: iris), CallLook(named(GradientPattern.haze, 'iris')));
    expect(callLook(seed: 'Test'), auto);
    final shown = callLook(all: contactPhoto, callerPhoto: photo, seed: 'Test');
    expect((shown.photo, shown.blur, shown.style), (photo, 2, PhotoStyle.mono));
    // A caller without a photo: Auto.
    expect(callLook(all: contactPhoto, seed: 'Test').photo, isNull);
    expect(callLook(all: contactPhoto, seed: 'Test').gradient, auto.gradient);
    // Auto takes the photo's colours before the avatar's.
    const orange = Color(0xFFD9822B);
    expect(callLook(tones: [orange], seed: 'Test').gradient, CallGradient.from(GradientPattern.aurora, const [orange]));
  });

  test("Auto for a caller without a photo is the design's palette from their avatar colour", () {
    // What `from_colour` in the design's script gives.
    for (final (colour, palette) in const [
      (0xFF297AA3, [0x060F14, 0x11454A, 0x2E83AD, 0x5681E6, 0x9AB2CB, 0x667584]),
      (0xFFC2553A, [0x140906, 0x4A1113, 0xAD472E, 0xE6A756, 0xCBAC9A, 0x746F76]),
      (0xFF3F8F5B, [0x06140B, 0x114A18, 0x2EAD5B, 0x56E6BD, 0x9ACBB3, 0x667A7B]),
    ]) {
      final p = CallPalette.from([Color(colour)]);
      for (final (i, ours) in [p.top, p.deep, p.main, p.second, p.soft, p.foot].indexed) {
        for (final shift in [16, 8, 0]) {
          expect((ours.toARGB32() >> shift) & 255, closeTo((palette[i] >> shift) & 255, 2), reason: '$colour, $i');
        }
      }
    }
  });

  test("Auto keeps to one family: the photo's strongest colour, and only a neighbour beside it", () {
    Color hue(double h) => HSLColor.fromAHSL(1, h, .6, .4).toColor();
    CallPalette auto(List<double> hues) => CallPalette.from([for (final h in hues) hue(h)]);
    double apart(Color c, double h) => 180 - ((HSLColor.fromColor(c).hue - h).abs() - 180).abs();
    List<Color> all(CallPalette p) => [p.top, p.deep, p.main, p.second, p.soft, p.foot];
    // Navy, a yellow shirt and purple hair: the yellow stays out.
    final sample = auto([232, 35, 279, 312]);
    expect(apart(sample.main, 232), lessThan(2));
    expect(apart(sample.second, 279), lessThan(2));
    // No neighbour: as from the one colour.
    expect(all(auto([16, 186, 100])), all(auto([16])));
    // Around the end of the wheel too.
    expect(apart(auto([350, 20]).second, 20), lessThan(2));
    for (var h = 0.0; h < 360; h += 15) {
      for (var other = 0.0; other < 360; other += 15) {
        final p = auto([h, other]);
        expect(p.layout, isNull, reason: 'the pattern itself is the same for all');
        for (final c in [p.top, p.deep, p.main, p.second, p.soft]) {
          expect(apart(c, h), lessThan(63), reason: '$h with $other');
        }
      }
    }
  });

  test("photoTones: the main colours, not their average; grey stays grey", () {
    // 16x16: red on the left half, blue on the right.
    final rgba = Uint8List(16 * 16 * 4);
    for (var y = 0; y < 16; y++) {
      for (var x = 0; x < 16; x++) {
        rgba.setAll((y * 16 + x) * 4, x < 8 ? [220, 30, 30, 255] : [30, 30, 220, 255]);
      }
    }
    final tones = photoTones(rgba, 16, 16).map(HSLColor.fromColor).toList();
    expect(tones, hasLength(2));
    expect(tones.where((t) => t.hue < 1 || t.hue > 359), hasLength(1));
    expect(tones.where((t) => (t.hue - 240).abs() < 1), hasLength(1));
    // A small vivid patch on a dull background still shows.
    final patch = Uint8List(16 * 16 * 4);
    for (var i = 0; i < 16 * 16; i++) {
      patch.setAll(i * 4, i < 40 ? [240, 90, 20, 255] : [110, 130, 100, 255]);
    }
    final hues = photoTones(patch, 16, 16).map((c) => HSLColor.fromColor(c).hue);
    expect(hues.where((h) => h > 10 && h < 40), isNotEmpty);
    final grey = photoTones(Uint8List.fromList(List.filled(4 * 4 * 4, 128)), 4, 4);
    expect(grey.map((c) => HSLColor.fromColor(c).saturation), everyElement(lessThan(.01)));
  });

  test("a light multiplied into an inverted picture is BlendMode.screen's", () {
    const under = Color(0xFF406080), light = Color.from(alpha: .62, red: 1, green: .77, blue: .51);
    double screened(double under, double light) => under + light * .62 - under * light * .62;
    final left = unlit(light);
    expect(1 - (1 - under.r) * left.r, closeTo(screened(under.r, light.r), 1e-6));
    expect(1 - (1 - under.g) * left.g, closeTo(screened(under.g, light.g), 1e-6));
    expect(1 - (1 - under.b) * left.b, closeTo(screened(under.b, light.b), 1e-6));
    expect(unlit(light.withValues(alpha: 0)), const Color(0xFFFFFFFF), reason: 'no light changes nothing');
  });

  test("a photo tints the call as far as it has colour", () {
    const grey = [140, 138, 136], black = [6, 5, 5], orange = [240, 120, 30];

    /// How saturated the tint of a photo is that's [rest] but for [share] of [orange].
    double tint(double share, {List<int> rest = grey, PhotoStyle style = PhotoStyle.original}) {
      final rgba = Uint8List(20 * 20 * 4);
      for (var i = 0; i < 400; i++) {
        rgba.setAll(i * 4, [...i < 400 * share ? orange : rest, 255]);
      }
      return HSLColor.fromColor(PhotoMood.of(rgba, 20, 20, style).shades[ButtonTint.main]!).saturation;
    }

    final full = HSLColor.fromColor(callShade(const Color.fromARGB(255, 240, 120, 30))).saturation;
    expect(tint(1), closeTo(full, .06));
    expect(tint(.25), closeTo(tint(1), .001), reason: 'a quarter is enough');
    expect(tint(.15), inExclusiveRange(.2, tint(.25) - .1));
    // A face in a grey street, or none.
    expect(tint(.05), lessThan(.03));
    expect(tint(0), lessThan(.03));
    // Something bright at night is what the photo is about; in black and white nothing has a colour.
    expect(tint(.05, rest: black), closeTo(tint(1), .001));
    expect(tint(1, style: PhotoStyle.mono), lessThan(.03));
  });

  test("the buttons' colour is the photo's main one, its most vivid, the one behind them, or none", () {
    // A pale sky over most of it, someone in a red jumper, and grass behind the buttons.
    Uint8List photo(List<int> sky, List<int> jumper, List<int> grass) {
      final rgba = Uint8List(20 * 20 * 4);
      for (var i = 0; i < 400; i++) {
        final (x, y) = (i % 20, i ~/ 20);
        rgba.setAll(i * 4, [...y >= 11 ? grass : (y >= 4 && x >= 5 && x < 15 ? jumper : sky), 255]);
      }
      return rgba;
    }

    Map<ButtonTint, HSLColor> shades(Uint8List rgba, [PhotoStyle style = PhotoStyle.original]) =>
        PhotoMood.of(rgba, 20, 20, style).shades.map((tint, shade) => MapEntry(tint, HSLColor.fromColor(shade)));

    const sky = [215, 225, 238], red = [170, 30, 60], green = [70, 85, 55];
    final many = shades(photo(sky, red, green));
    expect(many.keys, unorderedEquals(ButtonTint.values));
    expect(many[ButtonTint.main]!.hue, inInclusiveRange(200, 230));
    expect(many[ButtonTint.vivid]!.hue, anyOf(greaterThan(335), lessThan(10)));
    expect(many[ButtonTint.blend]!.hue, inInclusiveRange(80, 120));
    expect(many[ButtonTint.clear]!.saturation, 0);
    // Dark enough for white labels, whichever it is.
    expect(many.values.map((shade) => shade.lightness), everyElement(lessThan(.09)));

    // Of one colour, they all agree; without any, none makes one up.
    final one = shades(photo(green, green, green));
    for (final tint in [ButtonTint.vivid, ButtonTint.blend]) {
      expect(one[tint]!.hue, closeTo(one[ButtonTint.main]!.hue, 8), reason: tint.name);
    }
    const grey = [120, 120, 120];
    for (final none in [shades(photo(grey, grey, grey)), shades(photo(sky, red, green), PhotoStyle.mono)]) {
      expect(none.values.map((shade) => shade.saturation), everyElement(lessThan(.03)));
    }
    // A grey street behind the buttons stays grey, whatever is above it.
    expect(shades(photo(sky, red, grey))[ButtonTint.blend]!.saturation, lessThan(.03));
  });

  group('saving', () {
    const scope = 'keep';
    final whole = Uint8List.fromList([9, 9, 9]);
    FramedPhoto framed(int byte, {Uint8List? original}) =>
        FramedPhoto(Uint8List.fromList([byte]), const CropFraming(.5, .5, 1, 0), original: original);

    test('a picked photo outlives another choice, and a new one replaces it and its files', () async {
      final dir = await folder();
      final backgrounds = CallBackgrounds.instance;
      await backgrounds.save(scope, const CallBackground.photo(''), framed: framed(1, original: whole));
      final first = backgrounds.stored(scope)!;
      expect(files(dir), [first.file, first.file]);
      expect((await backgrounds.original(first)).bytes, whole);

      await backgrounds.save(scope, const CallBackground.gradient(GradientPattern.haze, 'iris'), photo: first);
      expect(backgrounds.kept(scope), first);
      expect(files(dir), [first.file, first.file]);

      // Framed again: the whole photo comes along.
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await backgrounds.save(scope, first, photo: first.copyWith(blur: 3), framed: framed(2));
      final second = backgrounds.stored(scope)!;
      expect((second.blur, second.file == first.file), (3, false));
      expect(files(dir), [second.file, second.file]);
      expect((await backgrounds.original(second)).whole, isTrue);

      // What the call screen's engine reads next.
      backgrounds.newCall();
      await backgrounds.load(scope);
      expect(backgrounds.stored(scope), second);
      // Following all calls again keeps the photo for later.
      await backgrounds.save(scope, null, photo: second);
      expect((backgrounds.stored(scope), backgrounds.kept(scope)), (null, second));
    });

    test('a save that fails changes nothing', () async {
      final dir = await folder();
      final backgrounds = CallBackgrounds.instance;
      const before = CallBackground.gradient(GradientPattern.bloom, 'mint');
      await backgrounds.save(scope, before);
      File('${dir.path}/call_bg').writeAsStringSync('in the way of the folder');
      await expectLater(
        backgrounds.save(scope, const CallBackground.photo(''), framed: framed(1)),
        throwsA(isA<FileSystemException>()),
      );
      expect(backgrounds.stored(scope), before);
      expect(await DialerPrefs.instance.callBackground(scope), before.stored);
    });

    test('a photo from before originals were kept opens as it was cut', () async {
      final dir = await folder();
      await Directory('${dir.path}/call_bg').create();
      File('${dir.path}/call_bg/12-34.jpg').writeAsBytesSync(whole);
      final original = await CallBackgrounds.instance.original(const CallBackground.photo('12-34.jpg'));
      expect(original.bytes, whole);
      expect(original.whole, isFalse);
    });
  });

  testWidgets('between calls only the last gradient is kept, so the next call opens at once', (tester) async {
    final pictures = CallPictures.instance..clear();
    addTearDown(pictures.clear);
    const first = CallGradient.named(GradientPattern.haze, 'iris'),
        last = CallGradient.named(GradientPattern.bloom, 'mint');
    final (gone, small, kept) = (
      pictures.gradient(first),
      pictures.gradient(last, small: true),
      pictures.gradient(last),
    );
    pictures.clear();
    expect((gone.debugDisposed, small.debugDisposed, kept.debugDisposed), (true, true, false));
    expect(pictures.gradient(last), same(kept));
  });

  testWidgets('a photo whose file is gone shows the gradient, and is reported without its name', (tester) async {
    final reports = <String>[];
    onReport = reports.add;
    addTearDown(() => onReport = null);
    final look = CallLook(
      CallGradient.named(GradientPattern.aurora, 'dusk'),
      photo: FileImage(File('${Directory.systemTemp.path}/4711-1.jpg')),
    );
    await tester.runAsync(() => CallPictures.instance.load(look));
    await tester.pumpWidget(
      MaterialApp(
        home: CallBackdrop(look: look, child: const SizedBox.expand()),
      ),
    );
    await tester.pumpAndSettle();
    expect(CallPictures.instance.failed(look), isTrue);
    expect(tester.takeException(), isNull);
    expect(reports.where((r) => r.startsWith('call_bg_decode')), hasLength(1));
    expect(reports.join(), isNot(contains('4711')));
  });

  if (const bool.hasEnvironment('PREVIEW_FONT')) {
    // To compare with the design: build/call-previews/gradients/<pattern>-<colour>.png
    testWidgets('render every gradient', (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory('build/call-previews/gradients').create(recursive: true);
        for (final pattern in GradientPattern.values) {
          for (final name in CallPalette.named.keys) {
            final png = await picture(420, 933, CallGradient.named(pattern, name).paint);
            await File('${dir.path}/${pattern.name}-$name.png').writeAsBytes(png);
          }
          final auto = await picture(420, 933, CallGradient.from(pattern, [LetterAvatar.palette.first]).paint);
          await File('${dir.path}/${pattern.name}-auto.png').writeAsBytes(auto);
        }
      });
    });
  }
}
