import 'package:chronologe/core/models/timeline_item.dart';
import 'package:chronologe/core/widgets/day_route_map.dart';
import 'package:chronologe/core/widgets/journal_event_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TimelineItem _moment(
  int id,
  String type, {
  Object? lat = 36,
  Object? lon = -119,
  String source = 'automatic',
}) => TimelineItem.fromRow({
  'id': id,
  'event_type': type,
  'map_latitude': lat,
  'map_longitude': lon,
  'location_label': 'The museum',
  'source': source,
  'occurred_at': '2026-11-29T13:00:00',
});

void main() {
  test('route preserves return visits and personal stops without repeating hourly check-ins', () {
    final items = [
      _moment(1, 'day_baseline'),
      _moment(2, 'hourly_checkin'),
      _moment(3, 'departure'),
      _moment(4, 'location_change', lat: 37),
      _moment(5, 'arrival'),
      _moment(6, '', source: 'snippet'),
      _moment(7, 'new_place', lat: null),
    ];
    expect(routeEvents(items).map((item) => item.id), [1, 3, 4, 5, 6]);
    expect(eventAppearance(items[3]).label, 'Location update');
    expect(eventAppearance(items[4]).label, 'Arrived');
  });

  test('older days can display a recorded fix without inventing a visit', () {
    final weather = _moment(4, 'weather');
    expect(
      routeEvents([
        _moment(1, 'arrival', lat: double.nan),
        _moment(2, 'arrival', lon: 181),
        _moment(3, 'departure', lat: null),
        weather,
      ]),
      [weather],
    );
    expect(TimelineItem.mapPoint(0, 0), isNotNull);
    expect(routeEvents([TimelineItem.fromRow({})]), isEmpty);
  });

  testWidgets('unmapped historic days keep an accessible empty state', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: DayRouteMap(items: [], use24Hour: true)),
      ),
    );
    expect(find.text('No mapped locations yet'), findsOneWidget);
    expect(find.byTooltip('Center on current location'), findsNothing);
  });

  testWidgets(
    'place event retains its time, edit action and separate delete control',
    (tester) async {
      var edits = 0;
      var deletes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JournalEventCard(
              item: _moment(1, 'location_change'),
              use24Hour: false,
              showPhoto: false,
              isLast: true,
              onEdit: () => edits++,
              onDelete: () => deletes++,
            ),
          ),
        ),
      );
      expect(find.text('1:00 pm'), findsOneWidget);
      await tester.tap(find.text('Near The museum'));
      await tester.tap(find.byTooltip('Delete snippet'));
      expect((edits, deletes), (1, 1));
    },
  );
}
