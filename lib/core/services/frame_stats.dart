import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Profile builds only: every few seconds of drawing, logs how long frames
/// took (build = Dart UI thread, raster = GPU thread) so jank can be measured
/// on a real phone with `adb logcat -s flutter`.
abstract final class FrameStats {
  static final _build = <int>[];
  static final _raster = <int>[];

  static void start() {
    if (!kProfileMode) return;
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final timing in timings) {
        _build.add(timing.buildDuration.inMicroseconds);
        _raster.add(timing.rasterDuration.inMicroseconds);
      }
      if (_build.length >= 300) _report();
    });
  }

  static void _report() {
    String stats(List<int> micros) {
      final sorted = [...micros]..sort();
      String ms(double fraction) {
        final index = ((sorted.length - 1) * fraction).round();
        return (sorted[index] / 1000).toStringAsFixed(1);
      }

      return 'p50 ${ms(.5)} p90 ${ms(.9)} p99 ${ms(.99)} max ${ms(1)} ms';
    }

    // 8.3 ms is one frame at 120 Hz, 16.7 ms at 60 Hz.
    int over(int limit) => [
      for (var i = 0; i < _build.length; i++)
        if (_build[i] > limit || _raster[i] > limit) i,
    ].length;
    debugPrint(
      'FRAMES ${_build.length}: over 8.3ms ${over(8333)}, '
      'over 16.7ms ${over(16667)} | build ${stats(_build)} | '
      'raster ${stats(_raster)}',
    );
    _build.clear();
    _raster.clear();
  }
}
