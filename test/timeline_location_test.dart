import 'package:chronologe/core/database/diary_database.dart';
import 'package:chronologe/core/utils/display_helpers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final previous = TimelineLocation(
    recordedAt: DateTime.utc(2026, 12, 1, 7),
    latitude: 34.0088,
    longitude: -118.4987,
    label: 'Santa Monica',
  );

  test('a new geocoder label at the same spot does not count as movement', () {
    final jitter = TimelineLocation(
      recordedAt: previous.recordedAt.add(const Duration(minutes: 1)),
      latitude: 34.0089,
      longitude: -118.4986,
      label: 'Santa Monica Pier',
    );
    expect(jitter.isNewerMoveFrom(previous, 220), isFalse);
  });

  test('a fresh distant fix counts and an older one cannot overwrite it', () {
    final moved = TimelineLocation(
      recordedAt: previous.recordedAt.add(const Duration(minutes: 1)),
      latitude: 34.0195,
      longitude: -118.4912,
      label: 'Santa Monica',
    );
    expect(moved.isNewerMoveFrom(previous, 1000), isTrue);
    expect(previous.isNewerMoveFrom(moved, 220), isFalse);
  });

  test('raw fixes stay out of displayed place labels', () {
    expect(namedLocationLabel('48.8584, 2.2945'), isEmpty);
    expect(namedLocationLabel(' 34, -118.4987 '), isEmpty);
    expect(namedLocationLabel('Santa Monica'), 'Santa Monica');
  });
}
