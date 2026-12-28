import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:convert';

import 'package:ffi/ffi.dart';

// Process CPU across Dart and native worker threads, in microseconds.
int Function() cpuReader() {
  if (Platform.isLinux) {
    return DynamicLibrary.process()
        .lookupFunction<Int64 Function(), int Function()>('clock');
  }
  final dll = DynamicLibrary.open('kernel32.dll');
  final times = dll
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        ),
        int Function(
          int,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        )
      >('GetProcessTimes');
  return () => using((arena) {
    final p = arena<Uint64>(4);
    if (times(-1, p, p + 1, p + 2, p + 3) == 0) {
      throw StateError('GetProcessTimes');
    }
    return (p[2] + p[3]) ~/ 10;
  });
}

void emit(String key, Object value) {
  stdout.writeln('@uft $key ${jsonEncode(value)}');
}

class Metrics {
  final _cpu = cpuReader();
  final _clock = Stopwatch()..start();
  final data = <String, Object>{};
  late final Timer _ticker;
  int bytes = 0;
  int _last = 0;
  int _peak = 0;
  int _elapsed = 0;
  String phase = 'boot';
  Metrics() {
    mark('boot');
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final current = ProcessInfo.currentRss;
      if (current > _peak) _peak = current;
      if (_clock.elapsedMilliseconds - _elapsed >= 5000) {
        _elapsed = _clock.elapsedMilliseconds;
        emit('tick', [phase, bytes, _elapsed]);
      }
      if (_clock.elapsedMilliseconds - _last > 360000 &&
          phase != 'hash' &&
          phase != 'verify') {
        emit('stalled', [phase, bytes]);
        exit(4);
      }
    });
  }
  void mark(String name) {
    phase = name;
    _last = _clock.elapsedMilliseconds;
    data[name] = [_clock.elapsedMicroseconds, _cpu(), ProcessInfo.currentRss];
    if (name == 'start') _peak = ProcessInfo.currentRss;
  }

  void progress(int n) {
    bytes = n;
    _last = _clock.elapsedMilliseconds;
  }

  void finish(String outcome) {
    _ticker.cancel();
    mark('end');
    data['outcome'] = outcome;
    data['bytes'] = bytes;
    data['peakSample'] = _peak;
    data['peakProcess'] = ProcessInfo.maxRss;
    emit('result', data);
  }
}
