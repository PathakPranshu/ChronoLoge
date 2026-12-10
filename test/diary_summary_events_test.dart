import 'package:chronologe/core/services/automatic_diary_summary_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, String> event(String type, [String location = '']) => {
    'eventType': type,
    if (location.isNotEmpty) 'location': location,
  };

  test('a long drive does not push the end of the day out', () {
    final events = AutomaticDiarySummaryService.pickSummaryEvents([
      event('day_baseline'),
      event('hourly_checkin'),
      event('hourly_checkin'),
      event('arrival', 'Toit'),
      for (var i = 0; i < 150; i++) event('location_change', 'Area $i'),
      event('arrival', 'Truffles'),
    ]);
    expect(events.length, lessThanOrEqualTo(120));
    expect(
      events.where((e) => e['eventType'] == 'hourly_checkin'),
      hasLength(1),
    );
    expect(events.last['location'], 'Truffles');
    expect(events.any((e) => e['eventType'] == 'location_change'), isFalse);
  });

  test('each area passed is kept once in a row', () {
    final events = AutomaticDiarySummaryService.pickSummaryEvents([
      event('location_change', 'Hebbal'),
      event('location_change', 'Hebbal'),
      event('location_change', 'Yelahanka'),
      event('arrival', 'Airport'),
    ]);
    expect(events.map((e) => e['location']), [
      'Hebbal',
      'Yelahanka',
      'Airport',
    ]);
  });
}
