import 'package:geolocator/geolocator.dart';

import '../database/database_constants.dart';
import '../database/tracking_database.dart';

enum TripTransport {
  moved('Moved'),
  walking('Walking'),
  cycling('Cycling'),
  driving('Driving');

  const TripTransport(this.label);

  final String label;

  static TripTransport? fromStorage(String? value) => switch (value) {
    null => null,
    'walking' => walking,
    'cycling' => cycling,
    'driving' => driving,
    _ => moved,
  };

  // Leave gaps between speed ranges where travel modes overlap.
  static TripTransport _forSpeed(double metresPerSecond) =>
      switch (metresPerSecond) {
        >= 0.6 && <= 2.2 => walking,
        >= 4 && <= 8.5 => cycling,
        >= 11 && <= 45 => driving,
        _ => moved,
      };
}

typedef TripMotionChange = ({DateTime at, TripTransport mode});

/// Picks the mode that covers most of the trip. Null lets GPS fill gaps.
TripTransport? classifyTripMotion(
  List<TripMotionChange> changes, {
  required DateTime from,
  required DateTime to,
}) {
  final tripMs = to.difference(from).inMilliseconds;
  if (tripMs < 60000) return null;

  final durationByMode = <TripTransport, int>{};
  var active = TripTransport.moved;
  var cursor = from;
  for (final change in changes) {
    if (change.at.isAfter(to)) break;
    if (change.at.isAfter(cursor)) {
      final duration = change.at.difference(cursor).inMilliseconds;
      durationByMode.update(
        active,
        (ms) => ms + duration,
        ifAbsent: () => duration,
      );
      cursor = change.at;
    }
    active = change.mode;
  }
  final remaining = to.difference(cursor).inMilliseconds;
  durationByMode.update(
    active,
    (ms) => ms + remaining,
    ifAbsent: () => remaining,
  );
  final knownMs = tripMs - (durationByMode[TripTransport.moved] ?? 0);
  if (knownMs < 60000 || knownMs * 5 < tripMs * 3) return null;

  for (final entry in durationByMode.entries) {
    if (entry.key != TripTransport.moved &&
        entry.value >= 60000 &&
        entry.value * 10 >= tripMs * 7) {
      return entry.key;
    }
  }
  return TripTransport.moved;
}

/// Estimates one travel mode from several consistent GPS observations.
TripTransport classifyTripTransport(Iterable<TrackingRow> samples) {
  final votes = <TripTransport, int>{};
  var segmentCount = 0;
  TrackingRow? previous;
  for (final sample in samples) {
    final accuracy = (sample[LocationSamplesTable.accuracyMetres]! as num)
        .toDouble();
    if (accuracy <= 0 || accuracy > 40 || !accuracy.isFinite) continue;
    final start = previous;
    previous = sample;
    if (start == null) continue;

    final timestamp = DateTime.parse(
      sample[LocationSamplesTable.recordedAt]! as String,
    );
    final startTime = DateTime.parse(
      start[LocationSamplesTable.recordedAt]! as String,
    );
    final seconds = timestamp.difference(startTime).inMilliseconds / 1000;
    if (seconds < 2 || seconds > 240) continue;

    final distance = Geolocator.distanceBetween(
      (start[LocationSamplesTable.latitude]! as num).toDouble(),
      (start[LocationSamplesTable.longitude]! as num).toDouble(),
      (sample[LocationSamplesTable.latitude]! as num).toDouble(),
      (sample[LocationSamplesTable.longitude]! as num).toDouble(),
    );
    final startAccuracy = (start[LocationSamplesTable.accuracyMetres]! as num)
        .toDouble();
    if (distance < 25 || distance <= startAccuracy + accuracy) continue;

    final speed = (sample[LocationSamplesTable.speedMetresSecond]! as num)
        .toDouble();
    if (speed < 0.6 || !speed.isFinite) continue;
    segmentCount++;
    final mode = TripTransport._forSpeed(speed);
    if (mode == TripTransport.moved ||
        mode != TripTransport._forSpeed(distance / seconds)) {
      continue;
    }
    votes.update(mode, (count) => count + 1, ifAbsent: () => 1);
  }

  for (final vote in votes.entries) {
    if (vote.value >= 2 && vote.value * 4 >= segmentCount * 3) return vote.key;
  }
  return TripTransport.moved;
}
