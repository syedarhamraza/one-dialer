import 'dart:async';
import 'dart:io';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'diagnostics/lag_diagnostics.dart';
import 'prefs/dialer_prefs.dart';
import 'telecom/telecom_bridge.dart';

final _started = Completer<void>();

/// Completes once [initCrashReporting] has started Firebase (or found it unavailable); never in
/// tests, which don't start it.
Future<void> get crashReportingStarted => _started.future;

/// Sends uncaught errors to Firebase Crashlytics and usage stats to Firebase Analytics. Called by
/// both engines (main and in-call).
///
/// Debug builds send nothing unless built with `--dart-define=TELEMETRY_IN_DEBUG=true`
/// (for checking the setup). Without `android/app/google-services.json` it does nothing.
///
/// Firebase itself starts only once the app has opened (or the call screen has), 5 seconds after the
/// first frame: on slow phones it took the processor from both.
Future<void> initCrashReporting({String engine = 'main'}) async {
  const enabled = !kDebugMode || bool.fromEnvironment('TELEMETRY_IN_DEBUG');
  // Errors until then are printed here, and sent once it's up ([_send]).
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    _send((c) => c.recordFlutterFatalError(scrubDetails(details)));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _send((c) => c.recordError(scrubForReport(error), stack, fatal: true));
    return false; // Flutter prints it
  };
  try {
    // A call that rings as a banner never draws the call screen, so there may be no first frame.
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized.timeout(const Duration(seconds: 3), onTimeout: () {});
    await Future<void>.delayed(const Duration(seconds: 5));
    await TelecomBridge.instance.startReporting();
    await Firebase.initializeApp();
    await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(enabled); // before what waited is sent
  } catch (error) {
    if (kDebugMode) debugPrint('Crash reporting off: $error');
    return;
  } finally {
    if (!_started.isCompleted) _started.complete();
  }
  final crashlytics = FirebaseCrashlytics.instance;
  // Analytics' own automatic events only (installs, sessions, engagement); the app logs none.
  await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(enabled);
  FlutterError.onError = (details) => crashlytics.recordFlutterFatalError(scrubDetails(details));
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
  // [_send] waits for Firebase: the first contacts read can fail before it has started.
  if (_reported.add(key)) _send((crashlytics) => crashlytics.recordError(scrubForReport(error), stack, reason: key));
}

/// Records that something the user was doing failed, once per [name] and cause per process, under
/// that fixed [name]: release builds scramble class names, and an error's own text can say whose
/// file it was. Never throws.
void reportFailure(String name, Object error, StackTrace stack) {
  final failure = ReportedFailure(name, failureCause(error));
  onReport?.call('$failure');
  if (_reported.add('$failure')) {
    _send((crashlytics) => crashlytics.recordError(failure, stack, reason: name));
  }
}

/// What [reportFailure] sends in place of the error: only our own words for it.
class ReportedFailure implements Exception {
  const ReportedFailure(this.name, this.cause);
  final String name, cause;

  @override
  String toString() => '$name: $cause';
}

/// Why something failed, in fixed words that survive a release build.
@visibleForTesting
String failureCause(Object error) => switch (error) {
  ParallelWaitError(:final errors) => failureCause(_firstOf(errors) ?? 'unknown'),
  PlatformException(:final code) => 'platform ${scrubText(code)}',
  MissingPluginException() => 'no plugin',
  FileSystemException(:final osError) => 'file ${osError?.errorCode ?? 'error'}',
  TimeoutException() => 'timeout',
  FormatException() => 'format',
  UnsupportedError() => 'unsupported',
  Exception() => 'exception',
  _ => 'error',
};

/// The first error of a `.wait` on several futures: a list, or a record of two or three.
Object? _firstOf(Object? errors) => switch (errors) {
  final List<Object?> list => list.nonNulls.map(_bare).firstOrNull,
  (final a, final b) => _bare(a ?? b),
  (final a, final b, final c) => _bare(a ?? b ?? c),
  _ => null,
};

Object? _bare(Object? error) => error is AsyncError ? error.error : error;

/// Keeps [keys] on every later report.
void reportKeys(Map<String, String> keys) => keys.forEach((key, value) {
  if (_keys[key] == value) return;
  _keys[key] = value;
  onReport?.call('$key=$value');
  _send((crashlytics) => crashlytics.setCustomKey(key, value));
});

final _keys = <String, String>{};

/// An error's message can quote what the app handed Android: a contact's address in a `geo:` link,
/// an email, a phone number, or a file named after a contact. The privacy policy keeps those on the
/// phone, so an error is reported with them masked (its code and native stack stay).
Object scrubForReport(Object error) => switch (error) {
  PlatformException() => PlatformException(
    code: error.code,
    message: scrubText(error.message),
    details: error.details is String ? scrubText(error.details as String) : null,
    stacktrace: error.stacktrace,
  ),
  // Without its path.
  FileSystemException(:final message, :final osError) => FileSystemException(
    scrubText(message)!,
    null,
    osError == null ? null : OSError(scrubText(osError.message)!, osError.errorCode),
  ),
  _ => switch ('$error') {
    // Anything else that quotes one, such as an error wrapping several.
    final text when scrubText(text) != text => _ScrubbedError(scrubText(text)!),
    _ => error,
  },
};

class _ScrubbedError implements Exception {
  const _ScrubbedError(this._text);
  final String _text;

  @override
  String toString() => _text;
}

/// [details] with nothing private in the error or in what Flutter collected about it (a picture that
/// can't be drawn names its file there).
@visibleForTesting
FlutterErrorDetails scrubDetails(FlutterErrorDetails details) => details.copyWith(
  exception: scrubForReport(details.exception),
  informationCollector: switch (details.informationCollector) {
    final collect? => () => [for (final node in collect()) DiagnosticsNode.message(scrubText('$node')!)],
    null => null,
  },
);

final _link = RegExp(r'\b(tel|sms|smsto|mailto|geo|content|file|https?|url):[^\s)}\]]+', caseSensitive: false);
final _path = RegExp(r'''(?<![\w:/])/(data|storage|sdcard|mnt)/[^\s'",)\]]*''');
final _digits = RegExp(r'\+?\d[\d \-]{5,}\d');

@visibleForTesting
String? scrubText(String? text) => text
    ?.replaceAllMapped(_link, (m) => '${m[1]}:…')
    .replaceAll(_path, '/…')
    .replaceAll(_digits, '#');
