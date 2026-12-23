import 'package:dialer/app/main_shell.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('a locked call that could not show asks for the permission on the next return, once', (tester) async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    var popupsAllowed = true;
    final opened = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in ['com.syedarhamraza.dialer/call_state', 'flutter_contacts']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    messenger.setMockMethodCallHandler(const MethodChannel('com.syedarhamraza.dialer/telecom'), (call) async {
      if (call.method == 'openSystemSettings') opened.add(call.arguments);
      return call.method == 'getCallHealth'
          ? {'isDefaultDialer': true, 'fullScreenAllowed': true, 'xiaomiPopupsAllowed': popupsAllowed}
          : null;
    });
    Future<void> comeBack() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: OneUITheme.darkTheme.copyWith(platform: TargetPlatform.android),
        home: const MainShell(),
      ),
    );
    await tester.pumpAndSettle();
    await comeBack();
    expect(find.text('Call screen blocked'), findsNothing);

    popupsAllowed = false;
    await comeBack();
    expect(find.text('Call screen blocked'), findsOneWidget);
    await comeBack();
    expect(find.text('Call screen blocked'), findsOneWidget);
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(opened.toString(), contains('xiaomiPermissions'));

    await comeBack();
    expect(find.text('Call screen blocked'), findsNothing);
  });
}
