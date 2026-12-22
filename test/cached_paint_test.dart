import 'package:dialer/widgets/cached_paint.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

class _Counting extends CustomPainter {
  _Counting(this.id);
  final int id;
  static int paints = 0;

  @override
  void paint(Canvas canvas, Size size) => paints++;

  @override
  bool shouldRepaint(_Counting old) => old.id != id;

  @override
  bool operator ==(Object other) => other is _Counting && other.id == id;

  @override
  int get hashCode => id;
}

void main() {
  testWidgets('a page opened again reuses its artwork; old artwork is let go', (tester) async {
    Future<void> show(int id) => tester.pumpWidget(
      SizedBox(
        width: 50,
        height: 50,
        child: CachedPaint(key: UniqueKey(), painter: _Counting(id)),
      ),
    );
    _Counting.paints = 0;
    await show(1);
    await show(1);
    expect(_Counting.paints, 1);
    // Four others push the first one out.
    for (var id = 2; id <= 5; id++) {
      await show(id);
    }
    await show(1);
    expect(_Counting.paints, 6);
  });
}
