import 'package:chronologe/core/models/timeline_entry.dart';
import 'package:chronologe/core/models/timeline_item.dart';
import 'package:chronologe/core/widgets/day_route_map.dart';
import 'package:chronologe/core/widgets/journal_event_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

TimelineItem _move(int id, LatLng position) => TimelineItem(
  id: id,
  dateKey: '2027-01-02',
  occurredAt: DateTime(2027, 1, 2, 6, id),
  text: '',
  mood: '',
  imageLocations: const [],
  voiceMemoLocations: const [],
  source: 'automatic',
  locationLabel: 'Indiranagar',
  weatherLabel: '',
  isNearby: false,
  transport: null,
  neighbourhood: null,
  canLoadPlacePhoto: false,
  eventType: 'location_change',
  position: position,
);

void main() {
  testWidgets('the map on a trip card lets taps and swipes through', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var opened = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              controller: scroll,
              children: [
                TripCard(
                  trip: TripEntry(
                    items: [
                      _move(1, const LatLng(12.9700, 77.6387)),
                      _move(2, const LatLng(12.9784, 77.6408)),
                    ],
                  ),
                  use24Hour: true,
                  useMiles: false,
                  isLast: true,
                  onOpen: () => opened++,
                ),
                const SizedBox(height: 2000),
              ],
            ),
          ),
        ),
      ),
    );
    final map = find.byType(TripRouteMap);

    // A hard flick reaches the app as one big step.
    final finger = await tester.startGesture(tester.getCenter(map));
    await finger.moveBy(const Offset(0, -80));
    await finger.moveBy(const Offset(0, -80));
    await finger.up();
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));

    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(map));
    expect(opened, 1);

    await tester.tap(find.byTooltip('Map credits'));
    await tester.pumpAndSettle();
    expect(find.textContaining('OpenStreetMap'), findsOneWidget);
    expect(opened, 1);
  });
}
