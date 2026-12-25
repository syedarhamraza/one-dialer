import 'dart:typed_data';

import 'package:dialer/widgets/editor_glyphs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets("each editor icon has a bright and a dim layer, fits its box, and is nobody else's", (tester) async {
    const box = 60, margin = 10, side = box + 2 * margin;
    final seen = <EditorIcon, Uint8List>{};
    for (final icon in EditorIcon.values) {
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            child: Padding(
              padding: EdgeInsets.all(margin + .0),
              child: EditorGlyph(icon, size: box + .0),
            ),
          ),
        ),
      );
      final drawn = tester.renderObject<RenderRepaintBoundary>(
        find.ancestor(of: find.byType(EditorGlyph), matching: find.byType(RepaintBoundary)).first,
      );
      final alphas = (await tester.runAsync(() async {
        final rgba = (await (await drawn.toImage()).toByteData())!;
        return Uint8List.fromList([for (var i = 3; i < rgba.lengthInBytes; i += 4) rgba.getUint8(i)]);
      }))!;
      expect(alphas.length, side * side);
      final bright = alphas.where((a) => a > 250).length, dim = alphas.where((a) => a > 50 && a < 200).length;
      expect(bright, greaterThan(300), reason: '$icon has a solid layer');
      expect(dim, greaterThan(100), reason: '$icon has a dim layer');
      for (final (i, alpha) in alphas.indexed) {
        final x = i % side - margin, y = i ~/ side - margin;
        if (x < 0 || y < 0 || x >= box || y >= box) expect(alpha, 0, reason: '$icon draws at $x, $y');
      }
      for (final MapEntry(key: other, value: theirs) in seen.entries) {
        var apart = 0;
        for (var i = 0; i < alphas.length; i++) {
          if ((alphas[i] - theirs[i]).abs() > 60) apart++;
        }
        expect(apart, greaterThan(box), reason: '$icon looks like $other');
      }
      seen[icon] = alphas;
    }
  });
}
