import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Android's predictive back, as the engine sends it.
Future<void> backGesture(WidgetTester tester, String method, [double progress = 0]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    SystemChannels.backGesture.codec.encodeMethodCall(
      MethodCall(method, {
        'touchOffset': [5.0, 300.0],
        'progress': progress,
        'swipeEdge': 0,
      }),
    ),
    (_) {},
  );
  await tester.pump();
}
