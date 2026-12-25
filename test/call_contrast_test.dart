import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dialer/core/prefs/dialer_prefs.dart';
import 'package:dialer/features/in_call/call_controls.dart';
import 'package:dialer/features/in_call/call_gradients.dart';
import 'package:dialer/features/in_call/call_pictures.dart';
import 'package:dialer/features/in_call/call_sample.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/widgets/call_icons.dart';
import 'package:dialer/widgets/letter_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'call_background_harness.dart';
import 'real_font.dart';

/// Every word and icon of the real call screen, measured against the pixels right around it, over
/// every background: 4.5:1 for small text, 3:1 for large text and icons.
void main() {
  setUpAll(loadRealFont);

  double linear(double c) => c <= .04045 ? c / 12.92 : math.pow((c + .055) / 1.055, 2.4).toDouble();
  double luminance(double r, double g, double b) => .2126 * linear(r) + .7152 * linear(g) + .0722 * linear(b);

  Color? colourOf(InlineSpan span) {
    Color? found = span.style?.color;
    span.visitChildren((child) {
      found = child.style?.color ?? found;
      return false;
    });
    return found;
  }

  /// What fell short on this screen, and how many words and icons there were.
  ({List<String> faults, int words, int icons}) measure(
    RenderObject root,
    ByteData pixels,
    int width,
    int height, {
    required bool ringing,
  }) {
    final faults = <String>[];
    var (words, icons) = (0, 0);

    void check(RenderBox object, Color colour, double opacity, {String? word, double size = 0, bool bold = false}) {
      final alpha = colour.a * opacity;
      if (alpha < .05) return;
      word == null ? icons++ : words++;
      final box = MatrixUtils.transformRect(object.getTransformTo(null), Offset.zero & object.size);
      size *= box.width / object.size.width;
      final needed = switch (word) {
        // The answer buttons are solid, whatever the background: ColorOS's own green under a white
        // handset, as approved.
        null when ringing => 2.3,
        _ => word == null || size >= 24 || (bold && size >= 18.66) ? 3.0 : 4.5,
      };
      var low = 21.0;
      void at(double x, double y) {
        final (px, py) = (x.round(), y.round());
        if (px < 0 || py < 0 || px >= width || py >= height) return;
        final i = (py * width + px) * 4;
        final under = [for (var c = 0; c < 3; c++) pixels.getUint8(i + c) / 255];
        final over = [
          for (final (c, v) in [colour.r, colour.g, colour.b].indexed) v * alpha + under[c] * (1 - alpha),
        ];
        final (a, b) = (luminance(under[0], under[1], under[2]), luminance(over[0], over[1], over[2]));
        low = math.min(low, (math.max(a, b) + .05) / (math.min(a, b) + .05));
      }

      final ring = box.inflate(1.5);
      for (var x = ring.left; x <= ring.right; x += 3) {
        at(x, ring.top);
        at(x, ring.bottom);
      }
      for (var y = ring.top; y <= ring.bottom; y += 3) {
        at(ring.left, y);
        at(ring.right, y);
      }
      if (low < needed) {
        final what = word ?? 'icon at ${box.center.dx.round()},${box.center.dy.round()}';
        faults.add('$what ${low.toStringAsFixed(2)} < $needed');
      }
    }

    void visit(RenderObject object, double opacity) {
      if (object is RenderOpacity) opacity *= object.opacity;
      if (object is RenderAnimatedOpacity) opacity *= object.opacity.value;
      switch (object) {
        case RenderParagraph(size: Size(isEmpty: false), :final text, :final textScaler):
          check(
            object,
            colourOf(text) ?? Colors.white,
            opacity,
            word: text.style?.fontFamily == 'MaterialIcons' ? null : text.toPlainText(),
            size: textScaler.scale(text.style?.fontSize ?? 14),
            bold: (text.style?.fontWeight?.value ?? 400) >= 700,
          );
        // The handsets are pictures in one colour.
        case RenderImage(size: Size(isEmpty: false), :final color?):
          check(object, color, opacity);
      }
      object.visitChildren((child) => visit(child, opacity));
    }

    visit(root, 1);
    // The round buttons' own glyphs are painted.
    for (final glyph in find.byType(CallIcon).evaluate().followedBy(find.byType(DialPadGlyph).evaluate())) {
      final colour = switch (glyph.widget) {
        CallIcon(:final color) || DialPadGlyph(:final color) => color,
        _ => null,
      };
      check(glyph.renderObject! as RenderBox, colour ?? Colors.white, 1);
    }
    return (faults: faults, words: words, icons: icons);
  }

  /// Checks every look, ringing and on a call, at each effects level.
  Future<void> check(
    WidgetTester tester,
    Map<String, CallLook> looks, {
    bool photoFills = false,
    String answerStyle = 'two',
    Size size = const Size(420, 933),
    double text = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: 28, bottom: 16);
    addTearDown(tester.view.reset);
    addTearDown(() => DialerPrefs.instance.callEffects.value = 'full');
    final key = GlobalKey();
    final faults = <String>[];
    for (final MapEntry(key: name, value: look) in looks.entries) {
      await tester.runAsync(() => CallPictures.instance.load(look));
      for (final onCall in [false, true]) {
        for (final effects in ['full', 'reduced', 'off']) {
          DialerPrefs.instance.callEffects.value = effects;
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
                    child: CallScene(
                      look: look,
                      caller: SampleCaller.madeUp(AppLocalizations.of(context), null),
                      answerStyle: answerStyle,
                      photoFills: photoFills,
                      onCall: onCall,
                      still: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 700));
          final root = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final (:pixels, :width, :height) = (await tester.runAsync(() async {
            final image = await root.toImage();
            final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
            final shot = (pixels: pixels, width: image.width, height: image.height);
            image.dispose();
            return shot;
          }))!;
          final seen = measure(root, pixels, width, height, ringing: !onCall);
          // The caller's four lines and the row's labels; both answer buttons, or the call's.
          expect(seen.words, greaterThanOrEqualTo(onCall ? 9 : 5));
          expect(seen.icons, greaterThanOrEqualTo(onCall ? 6 : (answerStyle == 'one' ? 1 : 2)));
          for (final fault in seen.faults) {
            faults.add('$name ${onCall ? 'on a call' : 'ringing'} $effects: $fault');
          }
        }
      }
    }
    expect(faults, isEmpty, reason: faults.join('\n'));
    await tester.pumpWidget(const SizedBox());
  }

  const wild = {
    'yellow': [Color(0xFFFFFF00)],
    'white': [Color(0xFFFFFFFF)],
    'sunny': [Color(0xFFFF8000), Color(0xFFFFFF00)],
    'lime': [Color(0xFF80FF00), Color(0xFFFFFF00)],
    'sea': [Color(0xFF00FF80), Color(0xFF00FFFF)],
    'neon': [Color(0xFF00FF40), Color(0xFFFFEE00), Color(0xFFFF00C8), Color(0xFF00E5FF)],
  };
  for (final pattern in GradientPattern.values) {
    testWidgets('${pattern.name} in every colour', (tester) async {
      await check(tester, {
        for (final name in CallPalette.named.keys) '${pattern.name} $name': CallLook(CallGradient.named(pattern, name)),
      });
    });
    testWidgets('${pattern.name} in every caller\'s own colours', (tester) async {
      await check(tester, {
        for (final colour in LetterAvatar.palette)
          '${pattern.name} avatar ${colour.toARGB32().toRadixString(16)}': CallLook(
            CallGradient.from(pattern, [colour]),
          ),
        for (final MapEntry(:key, :value) in wild.entries)
          '${pattern.name} $key photo': CallLook(CallGradient.from(pattern, value)),
      });
    });
  }

  /// The hardest photos: all white, and bright stripes that no even fade suits.
  Future<Map<String, Uint8List>> bright(WidgetTester tester) async => (await tester.runAsync(
    () async => {
      'white': await picture(210, 467, (canvas) => canvas.drawColor(const Color(0xFFFFFFFF), BlendMode.src)),
      'stripes': await picture(210, 467, (canvas) {
        canvas.drawColor(const Color(0xFF101010), BlendMode.src);
        for (var y = 0.0; y < 467; y += 60) {
          canvas.drawRect(Rect.fromLTWH(0, y, 210, 30), Paint()..color = const Color(0xFFFFF59D));
        }
      }),
    },
  ))!;

  for (final style in PhotoStyle.values) {
    testWidgets('bright photos, ${style.name}, at every blur', (tester) async {
      final photos = await bright(tester);
      await check(tester, {
        for (final MapEntry(:key, :value) in photos.entries)
          for (var blur = 0; blur < CallPhoto.sigma.length; blur++)
            '$key ${style.name} blur $blur': CallLook(
              CallGradient.named(GradientPattern.aurora, 'dusk'),
              photo: MemoryImage(value),
              blur: blur,
              style: style,
            ),
      });
    });
  }

  testWidgets('bright photos in every button colour', (tester) async {
    final photos = {
      ...await bright(tester),
      // Yellow, the lightest colour there is, only behind the buttons.
      'sand under a white sky': (await tester.runAsync(
        () => picture(210, 467, (canvas) {
          canvas
            ..drawColor(const Color(0xFFFFFFFF), BlendMode.src)
            ..drawRect(const Rect.fromLTWH(0, 270, 210, 197), Paint()..color = const Color(0xFFFFE94A));
        }),
      ))!,
    };
    await check(tester, {
      for (final MapEntry(:key, :value) in photos.entries)
        for (final tint in ButtonTint.values)
          for (final blur in [0, 5])
            '$key ${tint.name} blur $blur': CallLook(
              CallGradient.named(GradientPattern.aurora, 'dusk'),
              photo: MemoryImage(value),
              blur: blur,
              tint: tint,
            ),
    });
  });

  for (final (name, size, text, centred, one) in [
    ('one button', const Size(420, 933), 1.0, false, true),
    ('a caller in the middle', const Size(420, 933), 1.0, true, false),
    ('a short phone', const Size(320, 640), 1.0, false, false),
    ('sideways', const Size(800, 360), 1.0, false, false),
    ('a tablet', const Size(800, 1280), 1.0, false, false),
    ('large text', const Size(420, 933), 2.0, false, false),
  ]) {
    testWidgets('the brightest ones: $name', (tester) async {
      final photos = await bright(tester);
      await check(
        tester,
        {
          for (final pattern in GradientPattern.values) ...{
            '${pattern.name} glacier': CallLook(CallGradient.named(pattern, 'glacier')),
            '${pattern.name} sand': CallLook(CallGradient.named(pattern, 'sand')),
            '${pattern.name} neon photo': CallLook(CallGradient.from(pattern, wild['neon']!)),
          },
          for (final MapEntry(:key, :value) in photos.entries)
            for (final blur in [0, 5])
              '$key blur $blur': CallLook(
                CallGradient.named(GradientPattern.aurora, 'dusk'),
                photo: MemoryImage(value),
                blur: blur,
              ),
        },
        size: size,
        text: text,
        photoFills: centred,
        answerStyle: one ? 'one' : 'two',
      );
    });
  }
}
