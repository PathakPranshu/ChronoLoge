import 'package:geolocator/geolocator.dart';

import '../database/diary_database.dart';
import '../database/tracking_database.dart';
import '../utils/display_helpers.dart';
import 'neighbourhood.dart';
import 'open_meteo_weather_service.dart';
import 'trip_transport.dart';

/// A place on the sample days.
typedef _Spot = ({
  String name,
  String type,
  double latitude,
  double longitude,
  bool landmark,
});

/// One stop: where, from when to when (as 'HH:mm'), the weather there
/// (an Open-Meteo code and °C), how the user got there and the areas passed
/// on the way, and an optional note with a mood.
typedef _Stop = ({
  _Spot spot,
  String from,
  String to,
  int weatherCode,
  double temperature,
  TripTransport by,
  List<String> passing,
  String note,
  String mood,
});

/// Fills the last seven days with made-up Bangalore days, written straight
/// to the database the way tracking would have saved them, so the timeline,
/// trip cards, map and search can be shown without walking around for a week.
/// Days that already have something on them are left alone.
class SampleWeekSeeder {
  SampleWeekSeeder(this._diary, this._tracking);

  final DiaryDatabase _diary;
  final TrackingDatabase _tracking;
  final _placeIds = <String, int>{};

  /// Adds the days and returns the dates it filled and the ones it skipped.
  Future<({List<String> added, List<String> skipped})> addLastWeek() async {
    final today = DateTime.now();
    final added = <String>[];
    final skipped = <String>[];
    for (var daysAgo = 7; daysAgo >= 1; daysAgo--) {
      final day = DateTime(today.year, today.month, today.day - daysAgo);
      final date = formatDateKey(day);
      if ((await _diary.getTimelineItems(date)).isNotEmpty) {
        skipped.add(date);
        continue;
      }
      await _addDay(day, _plans[day.weekday % _plans.length]);
      added.add(date);
    }
    return (added: added, skipped: skipped);
  }

  Future<void> _addDay(DateTime day, List<_Stop> stops) async {
    final date = formatDateKey(day);
    DateTime at(String time) {
      final [hour, minute] = time.split(':').map(int.parse).toList();
      return DateTime(day.year, day.month, day.day, hour, minute);
    }

    // The night at home: the visit runs from midnight, so the day opens
    // with "Day started" there.
    final home = stops.first;
    final homeId = await _placeId(home.spot, day);
    var visitId = await _tracking.addVisit(
      arrivedAt: DateTime(day.year, day.month, day.day),
      latitude: home.spot.latitude,
      longitude: home.spot.longitude,
      confidence: 1,
      placeId: homeId,
      isFirstVisit: false,
    );
    await _diary.addTimelineItem(
      date,
      occurredAt: at(home.from),
      textData: 'Recording your diary for today',
      mood: '',
      source: 'automatic',
      eventType: 'day_baseline',
      locationSnapshotId: await _snapshot(home.spot, at(home.from)),
      placeId: homeId,
      visitId: visitId,
      weatherSnapshotId: await _weather(home, at(home.from)),
    );
    await _addNote(date, home, at(home.from).add(const Duration(minutes: 20)));
    var previous = home;
    var previousPlaceId = homeId;

    for (final stop in stops.skip(1)) {
      final leftAt = at(previous.to);
      final arrivedAt = at(stop.from);
      // Leaving the last stop.
      await _tracking.endVisit(visitId, leftAt);
      final tripId = await _tracking.addTrip(
        startedAt: leftAt,
        startVisitId: visitId,
      );
      await _diary.addTimelineItem(
        date,
        occurredAt: leftAt,
        textData: 'Left ${previous.spot.name}',
        mood: '',
        source: 'automatic',
        eventType: 'departure',
        locationSnapshotId: await _snapshot(previous.spot, leftAt),
        placeId: previousPlaceId,
        visitId: visitId,
        tripId: tripId,
        weatherSnapshotId: await _weather(previous, leftAt),
      );

      // The areas passed on the way, evenly along the trip.
      for (var i = 0; i < stop.passing.length; i++) {
        final share = (i + 1) / (stop.passing.length + 1);
        await _diary.saveAutomaticLocation(
          date,
          TimelineLocation(
            recordedAt: leftAt
                .add(arrivedAt.difference(leftAt) * share)
                .toUtc(),
            latitude: _between(
              previous.spot.latitude,
              stop.spot.latitude,
              share,
            ),
            longitude: _between(
              previous.spot.longitude,
              stop.spot.longitude,
              share,
            ),
            label: '${stop.passing[i]}, Bengaluru',
          ),
          minimumMetres: 0,
        );
      }
      final metres = Geolocator.distanceBetween(
        previous.spot.latitude,
        previous.spot.longitude,
        stop.spot.latitude,
        stop.spot.longitude,
      );
      // Roads wind: about a third longer than a straight line.
      await _tracking.addTripDistance(tripId, metres * 1.35);

      // Arriving.
      final isFirstVisit = !_placeIds.containsKey(stop.spot.name);
      final placeId = await _placeId(stop.spot, arrivedAt);
      visitId = await _tracking.addVisit(
        arrivedAt: arrivedAt,
        latitude: stop.spot.latitude,
        longitude: stop.spot.longitude,
        confidence: 1,
        placeId: placeId,
        isFirstVisit: isFirstVisit,
      );
      await _tracking.endTrip(
        tripId,
        endedAt: arrivedAt,
        endVisitId: visitId,
        transportMode: stop.by.name,
      );
      await _diary.addTimelineItem(
        date,
        occurredAt: arrivedAt,
        textData: isFirstVisit
            ? 'Visited a new place near ${stop.spot.name}'
            : 'Arrived at ${stop.spot.name}',
        mood: '',
        source: 'automatic',
        eventType: isFirstVisit ? 'new_place' : 'arrival',
        locationSnapshotId: await _snapshot(stop.spot, arrivedAt),
        placeId: placeId,
        visitId: visitId,
        tripId: tripId,
        weatherSnapshotId: await _weather(stop, arrivedAt),
      );
      await _addNote(date, stop, arrivedAt.add(const Duration(minutes: 25)));
      previous = stop;
      previousPlaceId = placeId;
    }
    // Home for the night; the next day starts a visit of its own.
    await _tracking.endVisit(
      visitId,
      DateTime(day.year, day.month, day.day, 23, 59),
    );
  }

  Future<void> _addNote(String date, _Stop stop, DateTime at) async {
    if (stop.note.isEmpty) return;
    await _diary.addTimelineItem(
      date,
      occurredAt: at,
      textData: stop.note,
      mood: stop.mood,
      locationSnapshotId: await _snapshot(stop.spot, at),
      weatherSnapshotId: await _weather(stop, at),
    );
  }

  // Each place is saved once with its Google-style name, like a stop that
  // tracking has named.
  Future<int> _placeId(_Spot spot, DateTime firstVisit) async {
    final known = _placeIds[spot.name];
    if (known != null) return known;
    final id = await _tracking.addPlace(
      latitude: spot.latitude,
      longitude: spot.longitude,
      firstVisitedAt: firstVisit,
      name: spot.name,
    );
    await _tracking.savePlaceName(
      id,
      Neighbourhood(
        name: spot.name,
        level: spot.landmark
            ? NeighbourhoodLevel.landmark
            : NeighbourhoodLevel.neighbourhood,
        description: spot.type,
      ),
    );
    return _placeIds[spot.name] = id;
  }

  // A precise fix (20 m), so the card looks for the place's photo.
  Future<int> _snapshot(_Spot spot, DateTime at) =>
      _tracking.addLocationSnapshot(
        recordedAt: at,
        latitude: spot.latitude,
        longitude: spot.longitude,
        locationLabel: spot.name,
        accuracyMetres: 20,
      );

  Future<int> _weather(_Stop stop, DateTime at) {
    final weather = OpenMeteoWeather(
      observedAt: at,
      temperature: stop.temperature,
      apparentTemperature: stop.temperature,
      precipitation: stop.weatherCode >= 51 ? 1.2 : 0,
      cloudCover: stop.weatherCode == 0 ? 5 : 60,
      windSpeed: 8,
      weatherCode: stop.weatherCode,
      temperatureUnit: '°C',
    );
    return _tracking.addWeatherSnapshot(
      weather,
      latitude: stop.spot.latitude,
      longitude: stop.spot.longitude,
      label: '${weather.condition}, ${stop.temperature.round()}°C',
    );
  }

  static double _between(double from, double to, double share) =>
      from + (to - from) * share;
}

// ---- The sample places and days ----

_Spot _spot(
  String name,
  String type,
  double latitude,
  double longitude, {
  bool landmark = true,
}) => (
  name: name,
  type: type,
  latitude: latitude,
  longitude: longitude,
  landmark: landmark,
);

_Stop _stop(
  _Spot spot,
  String from,
  String to, {
  int weather = 1,
  double temperature = 24,
  TripTransport by = TripTransport.driving,
  List<String> passing = const [],
  String note = '',
  String mood = '',
}) => (
  spot: spot,
  from: from,
  to: to,
  weatherCode: weather,
  temperature: temperature,
  by: by,
  passing: passing,
  note: note,
  mood: mood,
);

final _home = _spot('HSR Layout', '', 12.9116, 77.6474, landmark: false);
final _office = _spot('Embassy TechVillage', 'Business park', 12.9312, 77.6936);
final _coffeeHsr = _spot('Third Wave Coffee', 'Coffee shop', 12.9121, 77.6446);
final _gym = _spot('Cult HSR Layout', 'Gym', 12.9142, 77.6385);
final _cubbon = _spot('Cubbon Park', 'Park', 12.9763, 77.5929);
final _library = _spot('State Central Library', 'Library', 12.9745, 77.5950);
final _lalbagh = _spot(
  'Lalbagh Botanical Garden',
  'Botanical garden',
  12.9507,
  77.5848,
);
final _mtr = _spot(
  'Mavalli Tiffin Rooms',
  'South Indian restaurant',
  12.9551,
  77.5855,
);
final _nexus = _spot('Nexus Koramangala', 'Shopping mall', 12.9346, 77.6113);
final _phoenix = _spot('Phoenix Marketcity', 'Shopping mall', 12.9970, 77.6963);
final _toit = _spot('Toit', 'Brewpub', 12.9791, 77.6408);
final _churchStreet = _spot(
  'Blossom Book House',
  'Book store',
  12.9755,
  77.6047,
);
final _nandi = _spot('Nandi Hills', 'Hill station', 13.3702, 77.6835);
final _brahmins = _spot(
  "Brahmin's Coffee Bar",
  'South Indian restaurant',
  12.9536,
  77.5690,
);

const _walk = TripTransport.walking;

/// One plan per weekday, indexed by DateTime.weekday % 7 (Sunday is 0).
final _plans = <List<_Stop>>[
  // Sunday: Nandi Hills sunrise drive and a lazy afternoon.
  [
    _stop(_home, '04:10', '04:30', weather: 45, temperature: 16),
    _stop(
      _nandi,
      '05:55',
      '09:10',
      weather: 45,
      temperature: 13,
      passing: ['Hebbal', 'Yelahanka', 'Devanahalli'],
      note: 'Above the clouds at sunrise. Worth the 4 am alarm.',
      mood: 'Great',
    ),
    _stop(
      _home,
      '10:45',
      '23:00',
      temperature: 26,
      passing: ['Yelahanka', 'Hebbal', 'Koramangala'],
    ),
  ],
  // Monday: office day with a gym session.
  [
    _stop(_home, '07:05', '08:40', temperature: 19),
    _stop(
      _office,
      '09:20',
      '18:05',
      temperature: 27,
      passing: ['Agara', 'Bellandur'],
      note: 'Sprint planning ran long. Two tickets on the place picker.',
      mood: 'Stressed',
    ),
    _stop(
      _gym,
      '18:50',
      '19:55',
      temperature: 23,
      passing: ['Bellandur', 'Agara'],
    ),
    _stop(_home, '20:10', '23:00', temperature: 21, by: _walk),
  ],
  // Tuesday: coffee on foot, then office.
  [
    _stop(_home, '07:20', '08:05', weather: 45, temperature: 18),
    _stop(
      _coffeeHsr,
      '08:15',
      '08:50',
      weather: 45,
      temperature: 19,
      by: _walk,
      note: 'Cold brew and a quick read before work.',
      mood: 'Calm',
    ),
    _stop(
      _office,
      '09:30',
      '18:20',
      temperature: 28,
      passing: ['Agara', 'Bellandur'],
    ),
    _stop(
      _home,
      '19:05',
      '23:00',
      weather: 61,
      temperature: 22,
      passing: ['Bellandur', 'Agara'],
    ),
  ],
  // Wednesday: city centre, library and Cubbon Park.
  [
    _stop(_home, '07:40', '09:15', temperature: 19),
    _stop(
      _library,
      '10:00',
      '13:10',
      temperature: 25,
      passing: ['Koramangala', 'Richmond Town'],
      note: 'Finished the testing chapter of the report.',
      mood: 'Happy',
    ),
    _stop(_cubbon, '13:20', '14:30', temperature: 27, by: _walk),
    _stop(
      _churchStreet,
      '14:50',
      '15:40',
      temperature: 27,
      by: _walk,
      passing: ['MG Road'],
    ),
    _stop(
      _home,
      '16:30',
      '23:00',
      temperature: 24,
      passing: ['Richmond Town', 'Koramangala'],
    ),
  ],
  // Thursday: office, then dinner at a brewpub.
  [
    _stop(_home, '07:10', '08:45', temperature: 18),
    _stop(
      _office,
      '09:25',
      '17:40',
      temperature: 28,
      passing: ['Agara', 'Bellandur'],
    ),
    _stop(
      _toit,
      '18:35',
      '21:15',
      temperature: 23,
      passing: ['Marathahalli', 'HAL'],
      note: "Team dinner for Priya's farewell.",
      mood: 'Happy',
    ),
    _stop(
      _home,
      '21:55',
      '23:00',
      temperature: 21,
      passing: ['Domlur', 'Koramangala'],
    ),
  ],
  // Friday: work from home, evening at the mall.
  [
    _stop(_home, '08:00', '17:30', temperature: 22),
    _stop(
      _nexus,
      '17:55',
      '20:40',
      weather: 3,
      temperature: 24,
      passing: ['Koramangala 5th Block'],
      note: 'New running shoes, finally.',
      mood: 'Great',
    ),
    _stop(_home, '21:05', '23:00', temperature: 21),
  ],
  // Saturday: Lalbagh walk, MTR breakfast, Basavanagudi, Phoenix.
  [
    _stop(_home, '06:15', '06:30', weather: 45, temperature: 16),
    _stop(
      _lalbagh,
      '07:00',
      '08:30',
      weather: 45,
      temperature: 17,
      passing: ['Koramangala', 'Wilson Garden'],
      note: 'Morning walk around the lake. The flower show stalls are up.',
      mood: 'Calm',
    ),
    _stop(_mtr, '08:45', '09:40', temperature: 20, by: _walk),
    _stop(
      _home,
      '10:20',
      '14:40',
      temperature: 27,
      passing: ['Wilson Garden', 'Koramangala'],
    ),
    _stop(_brahmins, '15:10', '15:40', temperature: 28, passing: ['Jayanagar']),
    _stop(
      _phoenix,
      '16:50',
      '20:30',
      temperature: 26,
      passing: ['Shanthi Nagar', 'Indiranagar', 'KR Puram'],
    ),
    _stop(
      _home,
      '21:30',
      '23:00',
      temperature: 22,
      passing: ['Marathahalli', 'Bellandur'],
    ),
  ],
];
