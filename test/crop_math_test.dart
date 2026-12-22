import 'dart:math' as math;
import 'dart:ui';

import 'package:dialer/features/photo_crop/crop_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const photo = Size(4000, 3000);
  final square = CropGeometry(photo: photo, aspect: 1, max: 720);
  final phone = CropGeometry(photo: photo, aspect: 9 / 20, max: 2400);

  /// The frame's corners all sit on the photo: no empty edges.
  void expectFilled(CropGeometry g, CropView v) {
    for (final x in [-.5, .5]) {
      for (final y in [-.5, .5]) {
        final p = g.toPhoto(v, Offset(g.frame.width * x, g.frame.height * y));
        expect(p.dx, inInclusiveRange(-1e-6, g.photo.width + 1e-6));
        expect(p.dy, inInclusiveRange(-1e-6, g.photo.height + 1e-6));
      }
    }
  }

  void expectNear(Offset a, Offset b) => expect((a - b).distance, lessThan(1e-6), reason: '$a is not $b');

  test('starts centred with as much of the photo as fits', () {
    expect(square.crop(square.start), const Rect.fromLTWH(500, 0, 3000, 3000));
    final tall = phone.crop(phone.start);
    expect(tall.height, 3000);
    expect(tall.width, closeTo(1350, 1e-6));
    expect(tall.center, const Offset(2000, 1500));
  });

  test('any view clamps to a filled frame, at any angle', () {
    final random = math.Random(1);
    for (final g in [square, phone, CropGeometry(photo: const Size(300, 5000), aspect: 9 / 20, max: 2400)]) {
      for (var i = 0; i < 500; i++) {
        final wild = CropView(
          centre: Offset(random.nextDouble() * 12000 - 4000, random.nextDouble() * 12000 - 4000),
          scale: math.pow(10, random.nextDouble() * 6 - 5).toDouble(),
          turns: random.nextDouble() * 8 - 4,
        );
        final view = g.clamp(wild);
        expectFilled(g, view);
        expect(view.scale, inInclusiveRange(g.minScale(view.turns), g.maxScale(view.turns)));
      }
    }
  });

  test('a view already in bounds is left alone', () {
    final view = CropView(centre: const Offset(1200, 1600), scale: square.minScale(0) * 2, turns: 1);
    final clamped = square.clamp(view);
    expectNear(clamped.centre, view.centre);
    expect(clamped.scale, view.scale);
  });

  test('screen and photo coordinates round-trip, and a quarter turn is clockwise', () {
    for (final turns in [0.0, 1.0, 2.0, 3.0, .4]) {
      final view = CropView(centre: const Offset(900, 700), scale: .001, turns: turns);
      const point = Offset(.2, -.3);
      expectNear(square.toScreen(view, square.toPhoto(view, point)), point);
    }
    const turned = CropView(centre: Offset(900, 700), scale: .001, turns: 1);
    // Up on the photo points right on the screen.
    expectNear(square.toScreen(turned, const Offset(900, 600)), const Offset(.1, 0));
  });

  test('a pinch keeps the photo under the fingers', () {
    for (final turns in [0.0, 1.0, 2.0, 3.0]) {
      final view = CropView(centre: const Offset(1500, 1500), scale: .0005, turns: turns);
      const from = Offset(.1, .2), to = Offset(-.15, .05);
      final moved = square.moved(view, from: from, to: to, zoom: 1.7);
      expectNear(square.toPhoto(moved, to), square.toPhoto(view, from));
      expect(moved.scale, closeTo(.00085, 1e-12));
    }
  });

  test('pulling past the edge gives a little, and picking it up again does not jump', () {
    final out = CropView(centre: const Offset(-400, 1500), scale: square.minScale(0) * 1.5);
    final shown = square.stretch(out);
    final bound = square.clamp(out);
    expect(shown.centre.dx, inExclusiveRange(out.centre.dx, bound.centre.dx));
    expectNear(square.unstretch(shown).centre, out.centre);
    final small = CropView(centre: const Offset(2000, 1500), scale: square.minScale(0) / 2);
    expect(square.stretch(small).scale, inExclusiveRange(small.scale, square.minScale(0)));
    expect(square.unstretch(square.stretch(small)).scale, closeTo(small.scale, 1e-12));
  });

  test('rotating keeps the frame filled and the zoom, and four turns come back', () {
    var view = phone.clamp(CropView(centre: const Offset(2100, 1400), scale: phone.minScale(0) * 1.2));
    final before = view;
    for (var i = 1; i <= 4; i++) {
      view = phone.rotated(view);
      expect(view.turns, i);
      expectFilled(phone, view);
    }
    expect(view.scale, closeTo(before.scale, 1e-12));
    // Turned, the frame's height runs along the photo's width.
    final crop = phone.crop(phone.rotated(phone.start));
    expect(crop.width / crop.height, closeTo(20 / 9, 1e-6));
    expect(crop.width, 4000);
  });

  test('zoom stops at two saved pixels per photo pixel, and small photos do not zoom', () {
    CropView zoomed(CropGeometry g) => g.clamp(CropView(centre: g.photo.center(Offset.zero), scale: 1e9));
    expect(square.crop(zoomed(square)).width, closeTo(360, 1e-6));
    expect(phone.crop(zoomed(phone)).height, closeTo(1200, 1e-6));
    final small = CropGeometry(photo: const Size(320, 240), aspect: 1, max: 720);
    expect(small.crop(zoomed(small)).width, closeTo(240, 1e-6));
  });

  test('saves the framed pixels in the exact shape, never enlarged or above the maximum', () {
    expect(square.output(square.start), (width: 720, height: 720));
    expect(phone.output(phone.start), (width: 1080, height: 2400));
    final small = CropGeometry(photo: const Size(320, 240), aspect: 1, max: 720);
    expect(small.output(small.start), (width: 240, height: 240));
    expect(phone.output(phone.rotated(phone.start)), (width: 1080, height: 2400));
  });
}
