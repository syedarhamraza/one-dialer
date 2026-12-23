import 'dart:async';

import 'package:dialer/core/crash_reporting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Firebase starts only after launch, and an error before that is still handled', (tester) async {
    final asked = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.syedarhamraza.dialer/telecom'),
      (call) async {
        asked.add(call.method);
        return null;
      },
    );
    final before = FlutterError.onError, printed = FlutterError.presentError;
    final errors = <Object>[];
    FlutterError.presentError = (details) => errors.add(details.exception);
    var started = false;
    unawaited(crashReportingStarted.then((_) => started = true));
    try {
      unawaited(initCrashReporting());
      FlutterError.reportError(const FlutterErrorDetails(exception: 'early'));
      expect(errors, ['early']);
      // No frame is drawn here, so 3 seconds of waiting for one, then 5 more.
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 4));
      expect(asked, isEmpty);
      expect(started, isFalse);
      await tester.pump(const Duration(seconds: 2));
      // Firebase's own channel has no fake here, so its answer comes in real time.
      for (var i = 0; i < 50 && !started; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(asked, ['startReporting']);
      expect(started, isTrue); // Firebase isn't set up here: nothing waits on it for ever
    } finally {
      FlutterError.onError = before;
      FlutterError.presentError = printed;
      PlatformDispatcher.instance.onError = null;
    }
  });
}
