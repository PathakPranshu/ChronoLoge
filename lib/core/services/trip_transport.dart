import 'package:geolocator/geolocator.dart';

import '../database/database_constants.dart';
import '../database/tracking_database.dart';

enum TripTransport {
  moved('Moved'),
  walking('Walking'),
  cycling('Cycling'),
  driving('Driving'),
  train('Train'),
  flight('Flight');

  const TripTransport(this.label);

  final String label;

  static TripTransport? fromStorage(String? value) => switch (value) {
    null => null,
    'walking' => walking,
    'cycling' => cycling,
    'driving' => driving,
    'train' => train,
    'flight' => flight,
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

typedef TripPoint = ({double latitude, double longitude});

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
/// Without [cycling], bike pace doesn't count as a mode.
TripTransport classifyTripTransport(
  Iterable<TrackingRow> samples, {
  bool cycling = true,
}) {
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
        (!cycling && mode == TripTransport.cycling) ||
        mode != TripTransport._forSpeed(distance / seconds)) {
      continue;
    }
    votes.update(mode, (count) => count + 1, ifAbsent: () => 1);
  }

  // A bike rarely holds 40 km/h, so a few clear readings that fast mean a
  // car, even when slow traffic (cycling pace) took up most of the trip.
  final driving = votes[TripTransport.driving] ?? 0;
  if (driving >= 2 && driving * 5 >= segmentCount) return TripTransport.driving;
  for (final vote in votes.entries) {
    if (vote.value >= 2 && vote.value * 4 >= segmentCount * 3) return vote.key;
  }
  return _byAverageSpeed(samples.toList());
}

// Too few clear speed readings: the average speed decides, but only when
// there's a reading at least every 4 minutes. A big jump with no readings
// stays Moved, and so does cycling pace, which slow traffic also has.
TripTransport _byAverageSpeed(List<TrackingRow> samples) {
  final usable = samples
      .where(
        (sample) =>
            (sample[LocationSamplesTable.accuracyMetres]! as num) <= 100,
      )
      .toList();
  if (usable.length < 3) return TripTransport.moved;
  var metres = 0.0;
  for (var i = 1; i < usable.length; i++) {
    if (_time(usable[i]).difference(_time(usable[i - 1])).inSeconds > 240) {
      return TripTransport.moved;
    }
    metres += _metres(_point(usable[i - 1]), _point(usable[i]));
  }
  final seconds = _time(usable.last).difference(_time(usable.first)).inSeconds;
  final speed = metres / seconds;
  if (speed >= 0.6 && speed <= 2) return TripTransport.walking;
  if (speed >= 11 && speed <= 45) return TripTransport.driving;
  return TripTransport.moved;
}

/// Faster than any plane (airliners cruise at about 900 km/h): the location
/// jumped, e.g. a simulated jump or a GPS glitch, so the trip stays Moved.
bool isLocationJump({required double metres, required Duration time}) {
  final hours = time.inSeconds.clamp(1, 1 << 31) / 3600;
  return metres / 1000 / hours > 1100;
}

/// A flight or a train ride, from what Google found at the trip's points:
/// [stops] is the start, the places it paused, then the end, each
/// 'airport', 'station' or null. Empty when the check couldn't run.
TripTransport? classifyLongTrip({
  required double metres,
  required Duration time,
  required List<String?> stops,
}) {
  if (isLocationJump(metres: metres, time: time)) return null;
  final hours = time.inSeconds.clamp(1, 1 << 31) / 3600;
  final kmh = metres / 1000 / hours;
  final start = stops.firstOrNull;
  final end = stops.length > 1 ? stops.last : null;
  final onTheWay = stops.length > 2 ? stops.sublist(1, stops.length - 1) : [];
  // Airport, then no data, then far away: a flight. Nothing on the ground
  // averages 250 km/h either.
  final atAirport = start == 'airport' || end == 'airport';
  if (metres >= 100000 && ((atAirport && kmh >= 100) || kmh >= 250)) {
    return TripTransport.flight;
  }
  // From or to a station, stopping at more stations on the way: a train.
  final atEnds = [start, end].where((stop) => stop == 'station').length;
  final passed = onTheWay.where((stop) => stop == 'station').length;
  if (atEnds > 0 && atEnds + passed >= 3) return TripTransport.train;
  return null;
}

/// Up to four places a long trip paused at (slowest readings first), each
/// 2 km from the others and from [ends], to look for stations on the way.
List<TripPoint> tripPauses(
  Iterable<TrackingRow> samples,
  List<TripPoint> ends,
) {
  final sorted =
      samples
          .where(
            (sample) =>
                (sample[LocationSamplesTable.accuracyMetres]! as num) <= 100,
          )
          .toList()
        ..sort(
          (a, b) => (a[LocationSamplesTable.speedMetresSecond]! as num)
              .compareTo(b[LocationSamplesTable.speedMetresSecond]! as num),
        );
  final pauses = <TripPoint>[];
  for (final sample in sorted) {
    final point = _point(sample);
    if ([...ends, ...pauses].every((other) => _metres(other, point) >= 2000)) {
      pauses.add(point);
    }
    if (pauses.length == 4) break;
  }
  return pauses;
}

DateTime _time(TrackingRow sample) =>
    DateTime.parse(sample[LocationSamplesTable.recordedAt]! as String);

TripPoint _point(TrackingRow sample) => (
  latitude: (sample[LocationSamplesTable.latitude]! as num).toDouble(),
  longitude: (sample[LocationSamplesTable.longitude]! as num).toDouble(),
);

double _metres(TripPoint a, TripPoint b) => Geolocator.distanceBetween(
  a.latitude,
  a.longitude,
  b.latitude,
  b.longitude,
);
