import 'dart:async';
import 'dart:io';

import 'package:dialer/core/crash_reporting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('links and phone numbers are masked, the rest of the message stays', () {
    expect(scrubText('url:geo:0,0?q=12%20Main%20Street%20Springfield'), 'url:…');
    expect(
      scrubText('No Activity found to handle Intent { act=android.intent.action.SENDTO dat=smsto:03001234567 }'),
      'No Activity found to handle Intent { act=android.intent.action.SENDTO dat=smsto:… }',
    );
    expect(scrubText('Calling 0300 1234567 failed'), 'Calling # failed');
    expect(scrubText('mailto:someone@example.com'), 'mailto:…');
    expect(scrubText('Unknown call id'), 'Unknown call id');
    expect(scrubText(null), isNull);
  });

  test('a platform error keeps its code and loses the personal parts', () {
    final scrubbed = scrubForReport(
      PlatformException(code: 'NO_ACTIVITY', message: 'url:https://example.com/u/0300 1234567', details: 7),
    ) as PlatformException;
    expect(scrubbed.code, 'NO_ACTIVITY');
    expect(scrubbed.message, 'url:… #');
    expect(scrubbed.details, isNull);
    final other = StateError('x');
    expect(scrubForReport(other), same(other));
  });

  // A background file is named after its contact, and lies in the app's own folder.
  const path = '/data/user/0/com.syedarhamraza.onedialer/files/call_bg/8812345-1700000000000.jpg';
  const missing = PathNotFoundException(path, OSError('No such file or directory', 2), 'Cannot open file');

  void expectPrivate(String report) {
    for (final secret in ['8812345', '1700000000000', 'call_bg/', '.jpg', '/data/user']) {
      expect(report, isNot(contains(secret)));
    }
  }

  test('a file error keeps its reason and loses the file', () {
    final scrubbed = scrubForReport(missing) as FileSystemException;
    expect(scrubbed.path, isNull);
    expect(scrubbed.osError!.errorCode, 2);
    expect('$scrubbed', contains('Cannot open file'));
    expectPrivate('$scrubbed');
    // However it's wrapped or worded.
    expectPrivate('${scrubForReport(AsyncError(missing, StackTrace.empty))}');
    expectPrivate('${scrubForReport(ParallelWaitError<List<void>, List<Object?>>([], [missing]))}');
    expectPrivate('${scrubForReport(Exception('FileImage("$path", scale: 1.0)'))}');
    expectPrivate(scrubText("Cannot copy file to '$path', path = '$path'")!);
    expectPrivate(scrubText('file://$path')!);
  });

  test('what Flutter notes about a picture that failed loses the file too', () {
    final details = scrubDetails(
      FlutterErrorDetails(
        exception: missing,
        informationCollector: () => [
          DiagnosticsProperty<String>('Image provider', 'FileImage("$path", scale: 1.0)'),
          ErrorDescription('Path: $path'),
        ],
      ),
    );
    expectPrivate('${details.exception}');
    expectPrivate(details.informationCollector!().join());
  });

  test('a failure is reported by a fixed name and cause, once, with nothing of the error itself', () {
    final reports = <String>[];
    onReport = reports.add;
    addTearDown(() => onReport = null);
    for (final (error, cause) in [
      (missing, 'file 2'),
      (const FormatException(path), 'format'),
      (PlatformException(code: 'PHOTO', message: path), 'platform PHOTO'),
      (TimeoutException(path), 'timeout'),
      (MissingPluginException(path), 'no plugin'),
      (UnsupportedError(path), 'unsupported'),
      (Exception(path), 'exception'),
      (StateError(path), 'error'),
      (ParallelWaitError<List<void>, List<Object?>>([], [null, AsyncError(missing, StackTrace.empty)]), 'file 2'),
      (
        ParallelWaitError<(void, void), (AsyncError?, AsyncError?)>(
          (null, null),
          (null, AsyncError(missing, StackTrace.empty)),
        ),
        'file 2',
      ),
    ]) {
      reports.clear();
      reportFailure('call_bg_test', error, StackTrace.empty);
      expect(reports, ['call_bg_test: $cause']);
    }
    reports.clear();
    reportStep('call_bg_pick $path');
    expectPrivate(reports.single);
  });
}
