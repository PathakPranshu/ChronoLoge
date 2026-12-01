import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'diagnostic_log_service.dart';
import 'trip_transport.dart';

/// Reads system activity labels. Only the trip's final label is saved.
class TripMotionService {
  const TripMotionService();

  static const _channel = MethodChannel('chronologe/trip_motion');

  // Calls the platform permission prompt only from Settings.
  Future<bool> requestAccess() async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    try {
      if (Platform.isAndroid) await Permission.activityRecognition.request();
      return await _channel.invokeMethod<bool>('requestAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  // Android delivers transitions to a receiver even when the app is hidden.
  Future<void> setCollecting(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      final active = await _channel
          .invokeMethod<bool>('setCollecting', {'enabled': enabled})
          .timeout(const Duration(seconds: 3));
      if (enabled && active != true) {
        await DiagnosticLogService.record(
          'tracking',
          'Android motion updates unavailable',
        );
      }
    } catch (_) {
      await DiagnosticLogService.record(
        'tracking',
        'Could not change Android motion updates',
      );
    }
  }

  Future<TripTransport?> transportForTrip({
    required DateTime from,
    required DateTime to,
    required DateTime enabledAt,
  }) async {
    if (to.difference(from) < const Duration(minutes: 1) ||
        enabledAt.isAfter(to)) {
      return null;
    }
    final lookback = from.subtract(const Duration(minutes: 15));
    final first = enabledAt.isAfter(lookback) ? enabledAt : lookback;
    try {
      final rows = await _channel
          .invokeListMethod<Map<Object?, Object?>>('getChanges', {
            'fromMs': first.millisecondsSinceEpoch,
            'toMs': to.millisecondsSinceEpoch,
          })
          .timeout(const Duration(seconds: 3));
      final changes = <TripMotionChange>[
        for (final row in rows ?? const [])
          if (row['atMs'] case final int time
              when time >= first.millisecondsSinceEpoch)
            (
              at: DateTime.fromMillisecondsSinceEpoch(time, isUtc: true),
              mode:
                  TripTransport.fromStorage(row['mode'] as String?) ??
                  TripTransport.moved,
            ),
      ];
      return classifyTripMotion(changes, from: from, to: to);
    } catch (error) {
      await DiagnosticLogService.record(
        'tracking',
        'Motion history unavailable (${error.runtimeType})',
      );
      return null;
    }
  }
}
