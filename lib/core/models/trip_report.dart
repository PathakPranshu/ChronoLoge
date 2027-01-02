import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../database/database_constants.dart';
import '../database/tracking_database.dart';

/// One stretch of a trip between two GPS readings and its speed.
typedef TripStretch = ({LatLng from, LatLng to, double kmh});

/// Below this a car is queueing, at lights or stuck in traffic.
const slowKmh = 10.0;

/// The numbers behind a trip's report, worked out from the raw GPS readings
/// saved while moving (those are kept for 14 days).
class TripReport {
  const TripReport({
    required this.time,
    required this.metres,
    required this.topKmh,
    required this.slow,
    required this.stretches,
  });

  factory TripReport.fromSamples(
    List<TrackingRow> samples, {
    required DateTime start,
    required DateTime end,
    LatLng? from,
    LatLng? to,
    double routeMetres = 0,
  }) {
    final usable = [
      for (final sample in samples)
        if ((sample[LocationSamplesTable.accuracyMetres]! as num) <= 100)
          sample,
    ];
    var metres = 0.0;
    var top = 0.0;
    var slow = Duration.zero;
    final stretches = <TripStretch>[];
    final seconds = <int>[];
    for (var i = 1; i < usable.length; i++) {
      final gap = _time(usable[i]).difference(_time(usable[i - 1]));
      if (gap.inSeconds <= 0) continue;
      final from = _point(usable[i - 1]);
      final to = _point(usable[i]);
      final kmh =
          const Distance().as(LengthUnit.Meter, from, to) / gap.inSeconds * 3.6;
      if (kmh > 250) continue; // A GPS jump, not real movement.
      metres += kmh / 3.6 * gap.inSeconds;
      stretches.add((from: from, to: to, kmh: kmh));
      seconds.add(gap.inSeconds);
      if (kmh < slowKmh) slow += gap;
    }
    // The walk from the place to the first reading, and from the last
    // reading to where the user stopped.
    if (usable.isNotEmpty && metres > 0) {
      if (from != null) {
        metres += const Distance().as(
          LengthUnit.Meter,
          from,
          _point(usable.first),
        );
      }
      if (to != null) {
        metres += const Distance().as(
          LengthUnit.Meter,
          _point(usable.last),
          to,
        );
      }
    }
    // Top speed over at least 30 seconds, as a few seconds of GPS wobble
    // can look like a burst of speed.
    for (var last = 0; last < stretches.length; last++) {
      var time = 0;
      var distance = 0.0;
      for (var i = last; i >= 0 && time < 30; i--) {
        time += seconds[i];
        distance += stretches[i].kmh * seconds[i];
      }
      if (time >= 30) top = math.max(top, distance / time);
    }
    // The phone's own speed reading, when it's precise enough.
    for (final sample in usable) {
      final kmh =
          (sample[LocationSamplesTable.speedMetresSecond]! as num) * 3.6;
      if ((sample[LocationSamplesTable.accuracyMetres]! as num) <= 30 &&
          kmh < 250) {
        top = math.max(top, kmh.toDouble());
      }
    }
    return TripReport(
      time: end.difference(start),
      // Readings can be missing (a flight, or older than 14 days), but the
      // trip was never shorter than its line on the map.
      metres: math.max(metres, routeMetres),
      topKmh: top,
      slow: slow,
      stretches: stretches,
    );
  }

  final Duration time;
  final double metres;
  final double topKmh;

  /// Time spent below [slowKmh].
  final Duration slow;
  final List<TripStretch> stretches;

  double get averageKmh =>
      time.inSeconds <= 0 ? 0 : metres / time.inSeconds * 3.6;

  /// At least 5 minutes, and a quarter of the trip, spent crawling.
  bool get heavyTraffic =>
      slow >= const Duration(minutes: 5) &&
      slow.inSeconds * 4 >= time.inSeconds;
}

DateTime _time(TrackingRow sample) =>
    DateTime.parse(sample[LocationSamplesTable.recordedAt]! as String);

LatLng _point(TrackingRow sample) => LatLng(
  (sample[LocationSamplesTable.latitude]! as num).toDouble(),
  (sample[LocationSamplesTable.longitude]! as num).toDouble(),
);
