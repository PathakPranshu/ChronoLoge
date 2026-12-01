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
