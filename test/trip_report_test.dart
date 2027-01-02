import 'package:chronologe/core/database/database_constants.dart';
import 'package:chronologe/core/models/trip_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

final _start = DateTime.utc(2026, 12, 8, 9);

// A reading [minute] minutes in, [km] kilometres north of the start.
Map<String, Object?> _sample(
  double minute,
  double km, {
  double accuracy = 10,
  double speed = 0,
}) => {
  LocationSamplesTable.recordedAt: _start
      .add(Duration(seconds: (minute * 60).round()))
      .toIso8601String(),
  LocationSamplesTable.latitude: 12.9 + km / 111.2,
  LocationSamplesTable.longitude: 77.6,
  LocationSamplesTable.accuracyMetres: accuracy,
  LocationSamplesTable.speedMetresSecond: speed,
};

void main() {
  test('works out distance, speeds and the time spent crawling', () {
    final report = TripReport.fromSamples(
      [
        _sample(0, 0),
        _sample(5, 5), // 60 km/h
        _sample(15, 5.5), // 3 km/h: stuck in traffic for 10 minutes
        _sample(20, 10.5, speed: 20), // 60 km/h, phone says 72 km/h
        _sample(21, 50, accuracy: 500), // too rough, skipped
      ],
      start: _start,
      end: _start.add(const Duration(minutes: 20)),
    );
    expect(report.metres, closeTo(10500, 150));
    expect(report.time, const Duration(minutes: 20));
    expect(report.averageKmh, closeTo(31.5, 1));
    expect(report.topKmh, closeTo(72, 1));
    expect(report.slow, const Duration(minutes: 10));
    expect(report.heavyTraffic, isTrue);
    expect(report.stretches, hasLength(3));
  });

  test('top speed comes from 30 seconds of readings, not one', () {
    final report = TripReport.fromSamples(
      [
        for (var i = 0; i <= 12; i++) _sample(i / 12, i * 0.1), // 72 km/h
        _sample(65 / 60, 1.4), // 5 s at 144 km/h: GPS wobble
      ],
      start: _start,
      end: _start.add(const Duration(minutes: 2)),
    );
    // The burst is averaged with the 25 s before it: 700 m in 30 s.
    expect(report.topKmh, closeTo(84, 2));
  });

  test('a short stop at lights is not heavy traffic', () {
    final report = TripReport.fromSamples(
      [_sample(0, 0), _sample(10, 10), _sample(12, 10.1), _sample(20, 18)],
      start: _start,
      end: _start.add(const Duration(minutes: 20)),
    );
    expect(report.slow, const Duration(minutes: 2));
    expect(report.heavyTraffic, isFalse);
  });

  test('counts the way from the place and on to where the user stopped', () {
    final report = TripReport.fromSamples(
      [_sample(1, 0.1), _sample(5, 0.4)],
      start: _start,
      end: _start.add(const Duration(minutes: 7)),
      from: const LatLng(12.9, 77.6),
      to: LatLng(12.9 + 0.5 / 111.2, 77.6),
    );
    expect(report.metres, closeTo(500, 5));
  });

  test('a flight without readings is as long as its line on the map', () {
    final report = TripReport.fromSamples(
      [_sample(0, 0), _sample(2, 1), _sample(52, 270), _sample(55, 271)],
      start: _start,
      end: _start.add(const Duration(minutes: 55)),
      routeMetres: 268000,
    );
    expect(report.metres, 268000);
  });

  test('uses the route on the map once readings are gone', () {
    final report = TripReport.fromSamples(
      const [],
      start: _start,
      end: _start.add(const Duration(minutes: 30)),
      routeMetres: 15000,
    );
    expect(report.metres, 15000);
    expect(report.averageKmh, closeTo(30, .1));
    expect(report.stretches, isEmpty);
  });
}
