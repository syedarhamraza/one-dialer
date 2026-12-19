import 'package:dialer/widgets/step_slider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const labels = ['Small', 'Default', 'Large', 'Larger'];

  Future<(List<int>, List<int>)> pump(WidgetTester tester, {int value = 0, bool still = false}) async {
    final changes = <int>[], ends = <int>[];
    var step = value;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Center(
            child: SizedBox(
              width: 300,
              child: StatefulBuilder(
                builder: (context, setState) => StepSlider(
                  value: step,
                  labels: labels,
                  onChanged: (s) => setState(() {
                    changes.add(s);
                    step = s;
                  }),
                  onChangeEnd: ends.add,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return (changes, ends);
  }

  testWidgets('a tap near the right end picks the last step', (tester) async {
    final (changes, ends) = await pump(tester);
    await tester.tapAt(tester.getRect(find.byType(StepSlider)).centerRight - const Offset(5, 0));
    await tester.pumpAndSettle();
    expect(changes, [3]);
    expect(ends, [3]);
  });

  testWidgets('a drag reports each step it reaches and lands once', (tester) async {
    final (changes, ends) = await pump(tester);
    final start = tester.getRect(find.byType(StepSlider)).centerLeft + const Offset(12, 0);
    final gesture = await tester.startGesture(start);
    for (var i = 0; i < 20; i++) {
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(changes, [1, 2]);
    expect(ends, [2]);
  });

  testWidgets('a screen reader steps it one at a time', (tester) async {
    final handle = tester.ensureSemantics();
    final (changes, ends) = await pump(tester, value: 1);
    final node = tester.getSemantics(find.byType(StepSlider));
    expect(node.value, 'Default');
    tester.semantics.performAction(find.semantics.byValue('Default'), SemanticsAction.increase);
    await tester.pumpAndSettle();
    expect(changes, [2]);
    expect(ends, [2]);
    handle.dispose();
  });

  testWidgets('with animations off it lands at once', (tester) async {
    await pump(tester, still: true);
    await tester.tapAt(tester.getRect(find.byType(StepSlider)).centerRight - const Offset(5, 0));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });
}
