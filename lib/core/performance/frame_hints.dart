import 'dart:ffi';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart' show NavigatorObserver, Route;

/// Android's performance hints (ADPF) for the app's frames, as Android's own UI toolkit sends
/// them. Idle for half a second, a Galaxy S25 slows its CPU and GPU, and a page opened then built
/// and drew its first frames 4 to 6 times slower; Flutter tells the system nothing. So a touch, a
/// page change, and every frame's real cost go to a hint session for the Dart (main) and raster
/// threads, through libandroid directly. Android 13+; the speed-up asks Android 16+.
abstract final class FrameHints {
  static _Session? _session;

  /// For [Navigator.observers]: a page change asks for speed even without a touch (system Back).
  static final NavigatorObserver observer = _Observer();

  static void start() {
    if (!Platform.isAndroid || _session != null) return;
    _session = _Session.create();
    if (_session == null) return;
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is PointerDownEvent) speedUp();
    });
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final t in timings) {
        _session?.report((t.buildDuration + t.rasterDuration).inMicroseconds * 1000);
      }
    });
  }

  static void speedUp() => _session?.speedUp();
}

class _Observer extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => FrameHints.speedUp();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => FrameHints.speedUp();
}

typedef _Report = int Function(Pointer<Void>, int);
typedef _Increase = int Function(Pointer<Void>, bool, bool, Pointer<Uint8>);

class _Session {
  _Session(this._handle, this._report, this._increase, this._name);

  final Pointer<Void> _handle;
  final _Report _report;
  final _Increase? _increase;
  final Pointer<Uint8> _name;

  // One frame at 120 Hz: slower frames ask for more speed.
  static const _targetNanos = 8333333;

  static _Session? create() {
    try {
      final android = DynamicLibrary.open('libandroid.so');
      final malloc = DynamicLibrary.process()
          .lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('malloc');
      final manager = android.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'APerformanceHint_getManager',
      )();
      // Dart runs on the main thread (tid = pid); the raster threads are named n.raster.
      final tids = [
        pid,
        for (final task in Directory('/proc/self/task').listSync())
          if (_comm(task).endsWith('.raster')) int.parse(task.uri.pathSegments.where((s) => s.isNotEmpty).last),
      ];
      final array = malloc(tids.length * 4).cast<Int32>();
      for (var i = 0; i < tids.length; i++) {
        array[i] = tids[i];
      }
      final handle = android
          .lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Int32>, Size, Int64),
            Pointer<Void> Function(Pointer<Void>, Pointer<Int32>, int, int)
          >('APerformanceHint_createSession')(manager, array, tids.length, _targetNanos);
      if (handle == nullptr) return null;
      _Increase? increase;
      try {
        increase = android.lookupFunction<Int32 Function(Pointer<Void>, Bool, Bool, Pointer<Uint8>), _Increase>(
          'APerformanceHint_notifyWorkloadIncrease',
        );
      } on ArgumentError {
        // Before Android 16: frame reports only.
      }
      const label = 'frame';
      final name = malloc(label.length + 1).cast<Uint8>();
      for (var i = 0; i < label.length; i++) {
        name[i] = label.codeUnitAt(i);
      }
      name[label.length] = 0;
      return _Session(
        handle,
        android.lookupFunction<Int32 Function(Pointer<Void>, Int64), _Report>(
          'APerformanceHint_reportActualWorkDuration',
        ),
        increase,
        name,
      );
    } on Object {
      // Before Android 13, or no hint support on this phone.
      return null;
    }
  }

  static String _comm(FileSystemEntity task) {
    try {
      return File('${task.path}/comm').readAsStringSync().trim();
    } on FileSystemException {
      return '';
    }
  }

  void report(int nanos) {
    if (nanos > 0) _report(_handle, nanos);
  }

  void speedUp() => _increase?.call(_handle, true, true, _name);
}
