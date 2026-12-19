import 'package:dialer/features/recents/call_log.dart';
import 'package:dialer/features/recents/recents_screen.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:dialer/widgets/choice_row.dart';
import 'package:dialer/widgets/one_ui_group_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child) => MaterialApp(
  theme: OneUITheme.darkTheme,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('a switch row is one item: its title, a switch and its state', (tester) async {
    final semantics = tester.ensureSemantics();
    final on = ValueNotifier(true);
    await tester.pumpWidget(_app(OneUIGroupCard(items: [switchRow('Flash on call', on, (v) => on.value = v)])));
    expect(
      tester.getSemantics(find.text('Flash on call')),
      isSemantics(label: 'Flash on call', hasToggledState: true, isToggled: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets("a Calls row's arrow says the call type when asked to", (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(const CallTypeIcon(type: CallType.missed, semanticLabel: 'Missed call')));
    expect(find.bySemanticsLabel('Missed call'), findsOneWidget);
    semantics.dispose();
  });
}
