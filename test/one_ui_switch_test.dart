import 'package:dialer/widgets/one_ui_switch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<bool>> pump(WidgetTester tester, {bool value = false, bool still = false}) async {
    final changes = <bool>[];
    var on = value;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Center(
            child: StatefulBuilder(
              builder: (context, setState) => OneUISwitch(
                value: on,
                onChanged: (v) => setState(() {
                  changes.add(v);
                  on = v;
                }),
              ),
            ),
          ),
        ),
      ),
    );
    return changes;
  }

  testWidgets('a tap flips it', (tester) async {
    final changes = await pump(tester);
    await tester.tap(find.byType(OneUISwitch));
    await tester.pumpAndSettle();
    expect(changes, [true]);
  });

  testWidgets('dragging the thumb past the middle flips it', (tester) async {
    final changes = await pump(tester);
    final left = tester.getCenter(find.byType(OneUISwitch)) - const Offset(10, 0);
    await tester.timedDragFrom(left, const Offset(20, 0), const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(changes, [true]);
  });

  testWidgets('a short drag that comes back changes nothing', (tester) async {
    final changes = await pump(tester, value: true);
    final gesture = await tester.startGesture(tester.getCenter(find.byType(OneUISwitch)) + const Offset(10, 0));
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(18, 0));
    await tester.pump(const Duration(seconds: 1));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });

  testWidgets('with animations off it lands at once', (tester) async {
    await pump(tester, still: true);
    await tester.tap(find.byType(OneUISwitch));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });
}
