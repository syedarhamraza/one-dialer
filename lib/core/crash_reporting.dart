import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'diagnostics/lag_diagnostics.dart';
import 'prefs/dialer_prefs.dart';

final _started = Completer<void>();

/// Completes once [initCrashReporting] has started Firebase (or found it unavailable); never in
/// tests, which don't start it.
Future<void> get crashReportingStarted => _started.future;

/// Sends uncaught errors to Firebase Crashlytics and usage stats to Firebase Analytics. Called by
/// both engines (main and in-call).
///
/// Debug builds send nothing unless built with `--dart-define=TELEMETRY_IN_DEBUG=true`
/// (for checking the setup). Without `android/app/google-services.json` it does nothing.
Future<void> initCrashReporting({String engine = 'main'}) async {
  try {
    await Firebase.initializeApp();
  } catch (error) {
    if (kDebugMode) debugPrint('Crash reporting off: $error');
    return;
  } finally {
    if (!_started.isCompleted) _started.complete();
  }
  const enabled = !kDebugMode || bool.fromEnvironment('TELEMETRY_IN_DEBUG');
  final crashlytics = FirebaseCrashlytics.instance;
  await crashlytics.setCrashlyticsCollectionEnabled(enabled);
  // Analytics' own automatic events only (installs, sessions, engagement); the app logs none.
  await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(enabled);
  FlutterError.onError = (details) =>
      crashlytics.recordFlutterFatalError(details.copyWith(exception: scrubForReport(details.exception)));
  PlatformDispatcher.instance.onError = (error, stack) {
    crashlytics.recordError(scrubForReport(error), stack, fatal: true);
    return true;
  };
  if (engine == 'main') reportChoices();
  await LagDiagnostics.instance.start(engine: engine, enabled: enabled);
}

/// Sees every report as it's made; tests have no Firebase to look in.
@visibleForTesting
void Function(String report)? onReport;

void _send(Future<void> Function(FirebaseCrashlytics) send) =>
    unawaited(crashReportingStarted.then((_) => send(FirebaseCrashlytics.instance)).catchError((_) {}));

/// Adds a line to the log that goes with the next crash, problem or Report lag, to show what led up
/// to it. Say what happened, never what a number or name was (long numbers are masked regardless).
void reportStep(String step) {
  final line = scrubText(step)!;
  onReport?.call(line);
  _send((crashlytics) => crashlytics.log(line));
}

/// Keeps the choices that change how the keypad and Calls behave on every report.
@visibleForTesting
void reportChoices() {
  final prefs = DialerPrefs.instance;
  for (final (key, choice) in [
    ('paste_mode', prefs.keypadPaste),
    ('paste_hide', prefs.pasteHide),
    ('hide_app_calls', prefs.hideAppCalls),
    ('effects_level', prefs.visualEffects),
  ]) {
    void send() => _send((crashlytics) => crashlytics.setCustomKey(key, '${choice.value}'));
    send();
    choice.addListener(() {
      send();
      reportStep('$key is now ${choice.value}');
    });
  }
}

final _reported = <String>{};

/// Records a handled error as a non-fatal, once per [key] per process (a provider that refuses
/// every reload would otherwise report each time). Nothing when Firebase isn't running (tests).
void reportOnce(String key, Object error, StackTrace stack) {
  onReport?.call('$key: ${scrubForReport(error)}');
  if (!_reported.add(key)) return;
  try {
    if (Firebase.apps.isEmpty) return;
    unawaited(FirebaseCrashlytics.instance.recordError(scrubForReport(error), stack, reason: key).catchError((_) {}));
  } catch (_) {
    // Firebase isn't set up.
  }
}

/// Android's error messages can quote what the app handed it: a contact's address in a `geo:`
/// link, an email, a phone number. The privacy policy keeps those on the phone, so a platform
/// error is reported with them masked (its code and native stack stay).
Object scrubForReport(Object error) => error is PlatformException
    ? PlatformException(
        code: error.code,
        message: scrubText(error.message),
        details: error.details is String ? scrubText(error.details as String) : null,
        stacktrace: error.stacktrace,
      )
    : error;

final _link = RegExp(r'\b(tel|sms|smsto|mailto|geo|content|https?|url):[^\s)}\]]+', caseSensitive: false);
final _digits = RegExp(r'\+?\d[\d \-]{5,}\d');

@visibleForTesting
String? scrubText(String? text) => text?.replaceAllMapped(_link, (m) => '${m[1]}:…').replaceAll(_digits, '#');
