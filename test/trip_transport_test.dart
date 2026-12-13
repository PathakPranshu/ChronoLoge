import 'package:chronologe/core/database/database_constants.dart';
import 'package:chronologe/core/database/tracking_database.dart';
import 'package:chronologe/core/services/trip_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (pace, expected) in [
    (1.3, TripTransport.walking),
    (5.0, TripTransport.cycling),
    (18.0, TripTransport.driving),
    (9.0, TripTransport.moved),
  ]) {
    test('uses consistent movement evidence for ${expected.name}', () {
      expect(classifyTripTransport(_route([pace, pace, pace])), expected);
    });
  }

  test('defaults to Moved with sparse, inaccurate, or mixed GPS fixes', () {
    expect(classifyTripTransport(_route([18])), TripTransport.moved);
    expect(
      classifyTripTransport(_route([18, 18], step: 300)),
      TripTransport.moved,
    );
    expect(
      classifyTripTransport(_route([5, 5], accuracy: 80)),
      TripTransport.moved,
    );
    expect(classifyTripTransport(_route([1.3, 5, 18])), TripTransport.moved);
    expect(
      classifyTripTransport(_route([5, 5], reportedSpeed: 18)),
      TripTransport.moved,
    );
    expect(TripTransport.fromStorage('unknown'), TripTransport.moved);
    expect(TripTransport.fromStorage(null), isNull);
  });

  test('a few clear car speeds beat a slow trip at cycling pace', () {
    // Slow city traffic, then two stretches faster than a bike holds.
    expect(
      classifyTripTransport(_route([5, 5, 5, 5, 5, 5, 18, 18])),
      TripTransport.driving,
    );
    // One fast stretch (downhill) on a bike is not enough.
    expect(
      classifyTripTransport(_route([5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 12])),
      TripTransport.cycling,
    );
  });

  test('with cycling turned off, bike pace is Moved; cars still count', () {
    expect(
      classifyTripTransport(_route([5, 5, 5]), cycling: false),
      TripTransport.moved,
    );
    expect(
      classifyTripTransport(_route([5, 5, 5, 5, 5, 5, 18, 18]), cycling: false),
      TripTransport.driving,
    );
    expect(
      classifyTripTransport(_route([1.3, 1.3, 1.3]), cycling: false),
      TripTransport.walking,
    );
  });

  test('average speed decides when readings are rough but regular', () {
    expect(
      classifyTripTransport(_route([1.3, 1.3, 1.3], accuracy: 80)),
      TripTransport.walking,
    );
    expect(
      classifyTripTransport(_route([18, 18, 18], accuracy: 80)),
      TripTransport.driving,
    );
    // Cycling pace looks like slow traffic, so it stays Moved.
    expect(
      classifyTripTransport(_route([5, 5, 5], accuracy: 80)),
      TripTransport.moved,
    );
  });

  test('an airport, no data and a far jump is a flight', () {
    const hours5 = Duration(hours: 5);
    expect(
      classifyLongTrip(metres: 1700000, time: hours5, stops: ['airport', null]),
      TripTransport.flight,
    );
    expect(
      classifyLongTrip(metres: 1700000, time: hours5, stops: [null, 'airport']),
      TripTransport.flight,
    );
    // Too fast for the ground, even when the check couldn't run.
    expect(
      classifyLongTrip(
        metres: 1700000,
        time: const Duration(hours: 3),
        stops: [],
      ),
      TripTransport.flight,
    );
    // A long drive is not a flight.
    expect(
      classifyLongTrip(metres: 300000, time: hours5, stops: [null, null]),
      isNull,
    );
  });

  test('a jump faster than any plane is not a flight', () {
    // Bangalore airport to Paris in a minute: a simulated jump.
    expect(
      isLocationJump(metres: 7852000, time: const Duration(minutes: 1)),
      isTrue,
    );
    expect(
      classifyLongTrip(
        metres: 7852000,
        time: const Duration(minutes: 1),
        stops: ['airport', 'airport'],
      ),
      isNull,
    );
    // Bangalore to Chennai in 25 minutes is fast, but a plane can do it.
    expect(
      classifyLongTrip(
        metres: 290000,
        time: const Duration(minutes: 25),
        stops: ['airport', 'airport'],
      ),
      TripTransport.flight,
    );
  });

  test('a station, then more stations on the way, is a train', () {
    const time = Duration(hours: 2);
    expect(
      classifyLongTrip(
        metres: 90000,
        time: time,
        stops: ['station', 'station', 'station', null],
      ),
      TripTransport.train,
    );
    expect(
      classifyLongTrip(
        metres: 90000,
        time: time,
        stops: ['station', null, 'station', 'station'],
      ),
      TripTransport.train,
    );
    // Only one station on the way: not enough to tell.
    expect(
      classifyLongTrip(
        metres: 90000,
        time: time,
        stops: ['station', 'station', null, null],
      ),
      isNull,
    );
    // Stations on the way but neither end at one: probably a road by a track.
    expect(
      classifyLongTrip(
        metres: 90000,
        time: time,
        stops: [null, 'station', 'station', 'station', null],
      ),
      isNull,
    );
  });

  test('pauses are the slowest readings, 2 km apart', () {
    final samples = _route([20, 0, 20, 20, 0, 20, 20, 20]);
    final start = (latitude: 0.0, longitude: 0.0);
    final pauses = tripPauses(samples, [start]);
    // The two stops (at 2.4 km and 7.2 km) come first.
    expect(pauses[0].latitude, closeTo(2400 / 111195, 1e-9));
    expect(pauses[1].latitude, closeTo(7200 / 111195, 1e-9));
    expect(pauses.length, lessThanOrEqualTo(4));
    for (final (i, pause) in pauses.indexed) {
      for (final other in [start, ...pauses.skip(i + 1)]) {
        expect(
          (pause.latitude - other.latitude).abs() * 111195,
          greaterThanOrEqualTo(2000),
        );
      }
    }
  });

  test('a sustained motion label can classify a slow vehicle trip', () {
    final start = DateTime.utc(2026, 12, 1, 9);
    expect(
      classifyTripMotion(
        [
          (
            at: start.subtract(const Duration(minutes: 1)),
            mode: TripTransport.driving,
          ),
          (
            at: start.add(const Duration(minutes: 7)),
            mode: TripTransport.walking,
          ),
        ],
        from: start,
        to: start.add(const Duration(minutes: 8)),
      ),
      TripTransport.driving,
    );
  });

  test(
    'a mixed trip is Moved and a sparse motion history falls back to GPS',
    () {
      final start = DateTime.utc(2026, 12, 1, 9);
      final halfway = start.add(const Duration(minutes: 4));
      final end = start.add(const Duration(minutes: 8));
      expect(
        classifyTripMotion(
          [
            (at: start, mode: TripTransport.walking),
            (at: halfway, mode: TripTransport.cycling),
          ],
          from: start,
          to: end,
        ),
        TripTransport.moved,
      );
      expect(
        classifyTripMotion(
          [(at: halfway, mode: TripTransport.cycling)],
          from: start,
          to: end,
        ),
        isNull,
      );
      expect(classifyTripMotion([], from: start, to: end), isNull);
    },
  );
}

List<TrackingRow> _route(
  List<double> speeds, {
  int step = 120,
  double accuracy = 8,
  double? reportedSpeed,
}) {
  final start = DateTime.utc(2026, 12, 1, 9);
  var distance = 0.0;
  return [
    for (final (index, speed) in [0.0, ...speeds].indexed)
      {
        LocationSamplesTable.recordedAt: start
            .add(Duration(seconds: index * step))
            .toIso8601String(),
        LocationSamplesTable.latitude: (distance += speed * step) / 111195,
        LocationSamplesTable.longitude: 0.0,
        LocationSamplesTable.speedMetresSecond: reportedSpeed ?? speed,
        LocationSamplesTable.accuracyMetres: accuracy,
      },
  ];
}
