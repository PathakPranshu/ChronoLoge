import 'package:chronologe/core/models/timeline_entry.dart';
import 'package:chronologe/core/models/timeline_item.dart';
import 'package:chronologe/core/services/trip_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

var _nextId = 1;

TimelineItem _item(
  String eventType, {
  int? visitId = 7,
  String source = 'automatic',
  String label = 'White House',
  String mood = '',
  LatLng? position,
  DateTime? at,
  TripTransport? transport,
  double tripMetres = 0,
}) => TimelineItem(
  id: _nextId++,
  dateKey: '2026-12-04',
  occurredAt:
      at ?? DateTime(2026, 12, 4, 7).add(Duration(minutes: _nextId * 10)),
  text: '',
  mood: mood,
  imageLocations: const [],
  voiceMemoLocations: const [],
  source: source,
  locationLabel: label,
  weatherLabel: 'Clear, 6°C',
  isNearby: false,
  transport: transport,
  tripMetres: tripMetres,
  neighbourhood: null,
  canLoadPlacePhoto: false,
  eventType: eventType,
  visitId: visitId,
  position: position,
);

const _paris = LatLng(48.8584, 2.2945);
const _whiteHouse = LatLng(38.8977, -77.0365);

List<String> _shape(List<TimelineEntry> entries) => [
  for (final entry in entries)
    switch (entry) {
      StayEntry(:final head?, :final updates, :final merged) =>
        '${[...merged.map((item) => '${item.eventType}>'), head.eventType].join()}'
            '+${updates.length}',
      StayEntry(:final items) => 'stay(${items.length})',
      SingleEntry(:final item) => item.eventType,
      TripEntry(:final items) => 'trip(${items.length})',
    },
];

void main() {
  test(
    'collects same-place weather, check-ins and day start into one stay',
    () {
      final entries = groupTimeline([
        _item('day_baseline'),
        _item('weather'),
        _item('hourly_checkin'),
        _item('weather'),
      ]);
      expect(_shape(entries), ['stay(4)']);
      expect((entries.single as StayEntry).placeName, 'White House');
    },
  );

  test('updates join the arrival they follow; notes break the stay', () {
    final entries = groupTimeline([
      _item('arrival'),
      _item('weather'),
      _item('weather'),
      _item('note', source: 'snippet'),
      _item('weather'),
      _item('departure'),
      _item('location_change', visitId: null),
    ]);
    expect(_shape(entries), [
      'arrival+2',
      'note',
      'weather',
      'departure',
      'trip(1)',
    ]);
  });

  test('weather after a move joins that location update by distance', () {
    final entries = groupTimeline([
      _item('weather', visitId: 7, position: _whiteHouse),
      _item('departure', visitId: 7, position: _paris),
      _item(
        'location_change',
        visitId: null,
        label: 'Eiffel Tower',
        position: _paris,
      ),
      _item(
        'weather',
        visitId: null,
        label: 'Paris',
        position: const LatLng(48.8590, 2.2950),
      ),
    ]);
    expect(_shape(entries), ['weather', 'departure', 'trip(2)']);
  });

  test('a first visit at the spot just moved to takes over that card', () {
    final entries = groupTimeline([
      _item('departure', visitId: 7, position: _whiteHouse),
      _item('location_change', visitId: null, position: _paris),
      _item('weather', visitId: null, position: _paris),
      _item('new_place', visitId: 8, position: _paris),
      _item('weather', visitId: 8, position: _paris),
    ]);
    expect(_shape(entries), ['departure', 'location_change>new_place+2']);
    final stay = entries.last as StayEntry;
    expect(stay.startedAt, stay.merged.single.occurredAt);
  });

  test('an arrival somewhere else does not take over a location update', () {
    final entries = groupTimeline([
      _item('location_change', visitId: null, position: _paris),
      _item('arrival', visitId: 8, position: _whiteHouse),
    ]);
    expect(_shape(entries), ['location_change', 'arrival']);
  });

  test('location updates between leaving and arriving become one trip', () {
    final entries = groupTimeline([
      _item('departure', visitId: 7, position: _whiteHouse),
      _item('location_change', visitId: null, position: const LatLng(39, -77)),
      _item('weather', visitId: null, position: const LatLng(39.5, -77)),
      _item('location_change', visitId: null, position: const LatLng(40, -77)),
      _item('location_change', visitId: null, position: const LatLng(41, -77)),
      _item('arrival', visitId: 8, position: const LatLng(42, -77)),
    ]);
    expect(_shape(entries), ['departure', 'trip(4)', 'arrival']);
    final trip = entries[1] as TripEntry;
    expect(trip.from, entries.first.items.single);
    expect(trip.to?.eventType, 'arrival');
    expect(trip.points, hasLength(3));
    expect(trip.route, hasLength(5));
    expect(trip.metres, greaterThan(300000));
  });

  test('a trip shows its measured distance, not its line on the map', () {
    const home = LatLng(12.9700, 77.6387);
    const corner = LatLng(12.9724, 77.6409);
    const shop = LatLng(12.9784, 77.6408);
    final walk = [
      _item('departure', visitId: 7, position: home),
      _item('location_change', visitId: null, position: corner),
      _item('arrival', visitId: 8, position: shop, tripMetres: 1310),
    ];
    final whole = groupTimeline(walk)[1] as TripEntry;
    expect(whole.metres, 1310);

    // With a note in the middle, each half only has its own line.
    final split = groupTimeline([
      ...walk.take(2),
      _item('snippet', visitId: null, source: 'snippet'),
      _item(
        'location_change',
        visitId: null,
        position: const LatLng(12.9740, 77.6410),
      ),
      _item(
        'location_change',
        visitId: null,
        position: const LatLng(12.9755, 77.6409),
      ),
      walk.last,
    ]).whereType<TripEntry>();
    expect(split, hasLength(2));
    for (final half in split) {
      expect(half.metres, lessThan(1000));
    }
  });

  test('weather right after leaving stays inside the trip', () {
    final entries = groupTimeline([
      _item('departure', visitId: 7, position: _whiteHouse),
      _item('weather', visitId: 7, position: _whiteHouse),
      _item('location_change', visitId: null, position: const LatLng(39, -77)),
      _item('arrival', visitId: 8, position: const LatLng(40, -77)),
    ]);
    expect(_shape(entries), ['departure', 'trip(2)', 'arrival']);
    expect((entries[1] as TripEntry).from?.eventType, 'departure');
    // Leaving with no move after it keeps the weather card on its own.
    expect(
      _shape(
        groupTimeline([
          _item('departure', position: _whiteHouse),
          _item('weather', position: _whiteHouse),
        ]),
      ),
      ['departure', 'weather'],
    );
  });

  test('two location updates in a row are a trip; one is not', () {
    expect(
      _shape(
        groupTimeline([
          _item('location_change', visitId: null, position: _paris),
          _item('location_change', visitId: null, position: _whiteHouse),
        ]),
      ),
      ['trip(2)'],
    );
    expect(_shape(groupTimeline([_item('location_change', visitId: null)])), [
      'location_change',
    ]);
  });

  test('a trip lists one place every 5 minutes but maps them all', () {
    final start = DateTime(2026, 12, 4, 9);
    final trip = TripEntry(
      items: [
        for (var minute = 0; minute < 12; minute++)
          _item(
            'location_change',
            visitId: null,
            position: LatLng(48.85 + minute / 100, 2.29),
            at: start.add(Duration(minutes: minute)),
          ),
      ],
    );
    expect(trip.points, hasLength(12));
    expect(trip.route, hasLength(12));
    expect(
      [for (final item in trip.listed) item.occurredAt.minute],
      [0, 5, 10],
    );
  });

  test('a note on the way splits the trip; trailing weather stays out', () {
    final entries = groupTimeline([
      _item('departure', position: _whiteHouse),
      _item('location_change', visitId: null, position: _paris),
      _item('note', source: 'snippet'),
      _item('location_change', visitId: null, position: _whiteHouse),
      _item('location_change', visitId: null, position: _paris),
      _item('weather', visitId: null, position: const LatLng(0, 0)),
    ]);
    expect(_shape(entries), [
      'departure',
      'trip(1)',
      'note',
      'trip(2)',
      'weather',
    ]);
  });

  test('both parts of a trip split by a note show how the user travelled', () {
    final entries = groupTimeline([
      _item('departure', position: _whiteHouse),
      _item('location_change', visitId: null, position: _paris),
      _item('note', source: 'snippet'),
      _item('location_change', visitId: null, position: _whiteHouse),
      _item('location_change', visitId: null, position: _whiteHouse),
      _item('arrival', position: _paris, transport: TripTransport.driving),
      _item('departure', position: _paris),
      _item('location_change', visitId: null, position: _whiteHouse),
    ]);
    expect(
      [for (final trip in entries.whereType<TripEntry>()) trip.transport],
      [TripTransport.driving, TripTransport.driving, null],
    );
  });

  test('weather far from the location update gets its own card', () {
    final entries = groupTimeline([
      _item('location_change', visitId: null, position: _paris),
      _item('weather', visitId: null, position: _whiteHouse),
    ]);
    expect(_shape(entries), ['location_change', 'weather']);
  });

  test('starts a new stay when the place changes', () {
    final entries = groupTimeline([
      _item('weather', visitId: 1),
      _item('weather', visitId: 1),
      _item('weather', visitId: 2),
      _item('weather', visitId: 2),
    ]);
    expect(_shape(entries), ['stay(2)', 'stay(2)']);
  });

  test('groups by place name when there is no visit', () {
    final entries = groupTimeline([
      _item('weather', visitId: null, label: 'Santa Monica'),
      _item('weather', visitId: null, label: 'santa monica'),
      _item('weather', visitId: null, label: ''),
      _item('weather', visitId: null, label: ''),
    ]);
    expect(_shape(entries), ['stay(2)', 'weather', 'weather']);
  });

  test('updates the user added to stay inside their stay card', () {
    final entries = groupTimeline([
      _item('weather'),
      _item('weather', mood: 'Happy'),
      _item('weather'),
    ]);
    expect(_shape(entries), ['stay(3)']);
    expect(entries.single.items[1].hasUserAdditions, isTrue);
  });

  test('a user note on an automatic item counts as an addition', () {
    final note = TimelineItem(
      id: 99,
      dateKey: '2026-12-04',
      occurredAt: DateTime(2026, 12, 4, 9),
      text: 'Weather changed from 7°C to 6°C',
      userNote: 'Coffee on the lawn',
      mood: '',
      imageLocations: const [],
      voiceMemoLocations: const [],
      source: 'automatic',
      locationLabel: 'White House',
      weatherLabel: 'Clear, 6°C',
      isNearby: false,
      transport: null,
      neighbourhood: null,
      canLoadPlacePhoto: false,
      eventType: 'weather',
    );
    expect(note.hasUserAdditions, isTrue);
    expect(note.isPersonal, isTrue);
  });
}
