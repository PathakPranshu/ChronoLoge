import 'package:sqflite_sqlcipher/sqflite.dart';

import '../services/neighbourhood.dart';
import '../services/open_meteo_weather_service.dart';
import 'app_database.dart';
import 'database_constants.dart';

typedef TrackingRow = Map<String, Object?>;

/// The SQL used by location tracking: raw points, places, visits, trips,
/// weather readings and the photo prompts.
class TrackingDatabase {
  const TrackingDatabase(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<Database> get _db => _appDatabase.database;

  static String _time(DateTime time) => time.toUtc().toIso8601String();

  Future<TrackingRow?> _first(
    String table, {
    String? where,
    List<Object?>? args,
    String? orderBy,
  }) async {
    final rows = await (await _db).query(
      table,
      where: where,
      whereArgs: args,
      orderBy: orderBy,
      limit: 1,
    );
    return rows.firstOrNull;
  }

  // ---- Raw location points (kept for 14 days, used to work out trips) ----

  Future<void> addLocationSample({
    required DateTime recordedAt,
    required double latitude,
    required double longitude,
    required double accuracyMetres,
    required double speedMetresSecond,
  }) async {
    await (await _db).insert(LocationSamplesTable.name, {
      LocationSamplesTable.recordedAt: _time(recordedAt),
      LocationSamplesTable.latitude: latitude,
      LocationSamplesTable.longitude: longitude,
      LocationSamplesTable.accuracyMetres: accuracyMetres,
      LocationSamplesTable.speedMetresSecond: speedMetresSecond,
    });
  }

  Future<List<TrackingRow>> getLocationSamples({
    required DateTime from,
    required DateTime to,
  }) async {
    return (await _db).query(
      LocationSamplesTable.name,
      where: '${LocationSamplesTable.recordedAt} BETWEEN ? AND ?',
      whereArgs: [_time(from), _time(to)],
      orderBy: LocationSamplesTable.recordedAt,
    );
  }

  Future<TrackingRow?> getLatestLocationSample() async {
    final rows = await (await _db).query(
      LocationSamplesTable.name,
      orderBy: '${LocationSamplesTable.recordedAt} DESC',
      limit: 1,
    );
    return rows.firstOrNull;
  }

  Future<void> deleteLocationSamplesBefore(DateTime cutoff) async {
    await (await _db).delete(
      LocationSamplesTable.name,
      where: '${LocationSamplesTable.recordedAt} < ?',
      whereArgs: [_time(cutoff)],
    );
  }

  // ---- Location snapshots: where a diary bubble happened ----

  Future<int> addLocationSnapshot({
    required DateTime recordedAt,
    required double latitude,
    required double longitude,
    required String locationLabel,
    double? accuracyMetres,
    Neighbourhood? neighbourhood,
    String? googlePlaceId,
  }) async {
    return (await _db).insert(LocationSnapshotsTable.name, {
      LocationSnapshotsTable.recordedAt: _time(recordedAt),
      LocationSnapshotsTable.latitude: latitude,
      LocationSnapshotsTable.longitude: longitude,
      LocationSnapshotsTable.locationLabel: locationLabel.trim(),
      LocationSnapshotsTable.accuracyMetres: accuracyMetres,
      LocationSnapshotsTable.neighbourhood: neighbourhood?.encode(),
      LocationSnapshotsTable.googlePlaceId: googlePlaceId,
    });
  }

  // ---- Places: spots the user stayed at, and the ones they saved ----

  Future<int> addPlace({
    required double latitude,
    required double longitude,
    required DateTime firstVisitedAt,
    required String name,
  }) async {
    return (await _db).insert(PlacesTable.name, {
      PlacesTable.nameColumn: name.trim(),
      PlacesTable.latitude: latitude,
      PlacesTable.longitude: longitude,
      PlacesTable.firstVisitedAt: _time(firstVisitedAt),
      PlacesTable.lastVisitedAt: _time(firstVisitedAt),
    });
  }

  Future<TrackingRow?> getPlace(int placeId) =>
      _first(PlacesTable.name, where: '${PlacesTable.id} = ?', args: [placeId]);

  /// Places within about a kilometre, so the tracker only checks a few.
  Future<List<TrackingRow>> getPlacesNear(
    double latitude,
    double longitude,
  ) async {
    return (await _db).query(
      PlacesTable.name,
      where:
          '${PlacesTable.isIgnored} = 0 AND '
          '${PlacesTable.latitude} BETWEEN ? AND ? AND '
          '${PlacesTable.longitude} BETWEEN ? AND ?',
      whereArgs: [
        latitude - .01,
        latitude + .01,
        longitude - .01,
        longitude + .01,
      ],
    );
  }

  /// Saves a stay's name, unless the user named or corrected the place
  /// themselves or it already has Google's name and this one is only an area.
  Future<bool> savePlaceName(int placeId, Neighbourhood name) async {
    final db = await _db;
    final updated = await db.update(
      PlacesTable.name,
      {PlacesTable.neighbourhood: name.encode()},
      where:
          '${PlacesTable.id} = ? AND ${PlacesTable.isUserNamed} = 0 AND '
          '${PlacesTable.isConfirmed} = 0 AND '
          '(${PlacesTable.neighbourhood} IS NULL OR ?)',
      whereArgs: [placeId, name.isLandmark ? 1 : 0],
    );
    if (updated == 0) return false;
    // A photo found under the old name (e.g. the area's) is looked up again.
    await db.rawUpdate(
      'UPDATE ${LocationSnapshotsTable.name} '
      'SET ${LocationSnapshotsTable.googlePlaceId} = NULL '
      'WHERE ${LocationSnapshotsTable.id} IN ('
      'SELECT ${DiaryTimelineItemsTable.locationSnapshotId} '
      'FROM ${DiaryTimelineItemsTable.name} '
      'WHERE ${DiaryTimelineItemsTable.placeId} = ?)',
      [placeId],
    );
    return true;
  }

  /// The user picked where a stop really was: the place takes that name and
  /// spot, and its cards show that place's photo. Confirmed places keep the
  /// user's choice when Google names the stop again. False for a saved place
  /// (Home, Work…), which is edited in Saved places instead.
  Future<bool> correctPlace(
    int placeId, {
    required Neighbourhood name,
    required double latitude,
    required double longitude,
    required String? googlePlaceId,
  }) async {
    final db = await _db;
    return db.transaction((txn) async {
      final updated = await txn.update(
        PlacesTable.name,
        {
          PlacesTable.neighbourhood: name.encode(),
          PlacesTable.latitude: latitude,
          PlacesTable.longitude: longitude,
          PlacesTable.isConfirmed: 1,
        },
        where: '${PlacesTable.id} = ? AND ${PlacesTable.isUserNamed} = 0',
        whereArgs: [placeId],
      );
      if (updated == 0) return false;
      await txn.rawUpdate(
        'UPDATE ${LocationSnapshotsTable.name} SET '
        '${LocationSnapshotsTable.googlePlaceId} = ?, '
        '${LocationSnapshotsTable.latitude} = ?, '
        '${LocationSnapshotsTable.longitude} = ? '
        'WHERE ${LocationSnapshotsTable.id} IN ('
        'SELECT ${DiaryTimelineItemsTable.locationSnapshotId} '
        'FROM ${DiaryTimelineItemsTable.name} '
        'WHERE ${DiaryTimelineItemsTable.placeId} = ?)',
        [googlePlaceId, latitude, longitude, placeId],
      );
      return true;
    });
  }

  Future<bool> saveSnapshotName(int snapshotId, Neighbourhood name) async {
    final updated = await (await _db).update(
      LocationSnapshotsTable.name,
      {LocationSnapshotsTable.neighbourhood: name.encode()},
      where:
          '${LocationSnapshotsTable.id} = ? AND ${LocationSnapshotsTable.neighbourhood} IS NULL',
      whereArgs: [snapshotId],
    );
    return updated > 0;
  }

  /// The day's stays, still-standing location updates and "Day started"
  /// spots with no name yet.
  Future<List<TrackingRow>> getUnnamedStops(String date) async {
    return (await _db).rawQuery(
      '''
      SELECT DISTINCT place.id AS place_id, NULL AS snapshot_id,
        visit.latitude, visit.longitude, 30.0 AS accuracy
      FROM ${DiaryTimelineItemsTable.name} timeline
      JOIN ${VisitsTable.name} visit ON visit.id = timeline.visit_id
      JOIN ${PlacesTable.name} place ON place.id = visit.place_id
      WHERE timeline.entry_date = ? AND timeline.event_type IN ('arrival', 'new_place')
        AND place.is_user_named = 0 AND place.neighbourhood IS NULL
      UNION ALL
      SELECT NULL, location.id, location.latitude, location.longitude, location.accuracy_m
      FROM ${DiaryTimelineItemsTable.name} timeline
      JOIN ${LocationSnapshotsTable.name} location ON location.id = timeline.location_snapshot_id
      WHERE timeline.entry_date = ?
        AND timeline.event_type IN ('location_change', 'day_baseline')
        AND timeline.place_id IS NULL AND location.neighbourhood IS NULL
        AND location.accuracy_m IS NOT NULL
      LIMIT 6
      ''',
      [date, date],
    );
  }

  Future<List<TrackingRow>> getUserPlaces() async {
    return (await _db).query(
      PlacesTable.name,
      where: '${PlacesTable.isUserNamed} = 1',
      orderBy: PlacesTable.id,
    );
  }

  /// Adds a place the user saved (Home, Work…), or updates it when [id] is given.
  Future<int> saveUserPlace({
    int? id,
    required String name,
    required String category,
    required double latitude,
    required double longitude,
    required double radiusMetres,
    required String address,
  }) async {
    final now = _time(DateTime.now());
    final values = {
      PlacesTable.nameColumn: name.trim(),
      PlacesTable.category: category,
      PlacesTable.latitude: latitude,
      PlacesTable.longitude: longitude,
      PlacesTable.radiusMetres: radiusMetres,
      PlacesTable.address: address.trim(),
      PlacesTable.isUserNamed: 1,
      PlacesTable.isConfirmed: 1,
    };
    final database = await _db;
    if (id == null) {
      return database.insert(PlacesTable.name, {
        ...values,
        PlacesTable.firstVisitedAt: now,
        PlacesTable.lastVisitedAt: now,
      });
    }
    await database.update(
      PlacesTable.name,
      values,
      where: '${PlacesTable.id} = ?',
      whereArgs: [id],
    );
    return id;
  }

  /// Past visits keep their entries; they just lose the saved name.
  Future<void> deleteUserPlace(int id) async {
    await (await _db).delete(
      PlacesTable.name,
      where: '${PlacesTable.id} = ? AND ${PlacesTable.isUserNamed} = 1',
      whereArgs: [id],
    );
  }

  // ---- Visits: one stay at a place ----

  Future<int> addVisit({
    required DateTime arrivedAt,
    required double latitude,
    required double longitude,
    required double confidence,
    required int placeId,
    required bool isFirstVisit,
  }) async {
    final database = await _db;
    await database.rawUpdate(
      'UPDATE ${PlacesTable.name} SET ${PlacesTable.lastVisitedAt} = ?, '
      '${PlacesTable.visitCount} = ${PlacesTable.visitCount} + 1 WHERE ${PlacesTable.id} = ?',
      [_time(arrivedAt), placeId],
    );
    return database.insert(VisitsTable.name, {
      VisitsTable.placeId: placeId,
      VisitsTable.arrivedAt: _time(arrivedAt),
      VisitsTable.latitude: latitude,
      VisitsTable.longitude: longitude,
      VisitsTable.confidence: confidence,
      VisitsTable.isFirstVisit: isFirstVisit ? 1 : 0,
    });
  }

  Future<void> endVisit(int visitId, DateTime departedAt) async {
    await (await _db).update(
      VisitsTable.name,
      {VisitsTable.departedAt: _time(departedAt)},
      where: '${VisitsTable.id} = ?',
      whereArgs: [visitId],
    );
  }

  Future<TrackingRow?> getVisit(int visitId) =>
      _first(VisitsTable.name, where: '${VisitsTable.id} = ?', args: [visitId]);

  Future<TrackingRow?> getActiveVisit() => _first(
    VisitsTable.name,
    where: '${VisitsTable.departedAt} IS NULL',
    orderBy: '${VisitsTable.arrivedAt} DESC',
  );

  // ---- Trips: travelling between two visits ----

  Future<int> addTrip({
    required DateTime startedAt,
    required int startVisitId,
  }) async {
    return (await _db).insert(TripsTable.name, {
      TripsTable.startedAt: _time(startedAt),
      TripsTable.startVisitId: startVisitId,
      TripsTable.transportMode: 'moved',
    });
  }

  Future<TrackingRow?> getActiveTrip() => _first(
    TripsTable.name,
    where: '${TripsTable.endedAt} IS NULL',
    orderBy: '${TripsTable.startedAt} DESC',
  );

  Future<void> endTrip(
    int tripId, {
    required DateTime endedAt,
    required int endVisitId,
    required String transportMode,
    required double distanceMetres,
  }) async {
    await (await _db).update(
      TripsTable.name,
      {
        TripsTable.endedAt: _time(endedAt),
        TripsTable.endVisitId: endVisitId,
        TripsTable.transportMode: transportMode,
        TripsTable.distanceMetres: distanceMetres,
      },
      where: '${TripsTable.id} = ?',
      whereArgs: [tripId],
    );
  }

  // ---- Weather readings ----

  Future<int> addWeatherSnapshot(
    OpenMeteoWeather weather, {
    required double latitude,
    required double longitude,
    required String label,
  }) async {
    return (await _db).insert(WeatherSnapshotsTable.name, {
      WeatherSnapshotsTable.observedAt: _time(weather.observedAt),
      WeatherSnapshotsTable.retrievedAt: _time(DateTime.now()),
      WeatherSnapshotsTable.latitude: latitude,
      WeatherSnapshotsTable.longitude: longitude,
      WeatherSnapshotsTable.temperatureCelsius: weather.temperature,
      WeatherSnapshotsTable.apparentTemperatureCelsius:
          weather.apparentTemperature,
      WeatherSnapshotsTable.precipitationMm: weather.precipitation,
      WeatherSnapshotsTable.cloudCoverPercent: weather.cloudCover,
      WeatherSnapshotsTable.windSpeedKph: weather.windSpeed,
      WeatherSnapshotsTable.weatherCode: weather.weatherCode,
      WeatherSnapshotsTable.weatherLabel: label,
    });
  }

  Future<TrackingRow?> getLatestWeatherSnapshot() => _first(
    WeatherSnapshotsTable.name,
    orderBy: '${WeatherSnapshotsTable.retrievedAt} DESC',
  );

  // ---- Photo prompts ----

  /// What decides whether to ask for a photo of a visit: its card and place,
  /// the visit before it, and the prompts shown since [today] began. Null when
  /// it was asked about already or the user has added a photo since arriving.
  Future<TrackingRow?> getPhotoPromptInfo(int visitId, DateTime today) async {
    final rows = await (await _db).rawQuery(
      '''
      SELECT card.id AS card_id, card.entry_date, visit.arrived_at,
        place.is_user_named, place.neighbourhood,
        (SELECT MAX(COALESCE(earlier.departed_at, earlier.arrived_at))
          FROM ${VisitsTable.name} earlier
          WHERE earlier.place_id = visit.place_id AND earlier.id <> visit.id
        ) AS last_visit,
        (SELECT MAX(created_at) FROM ${MemoryPromptsTable.name}) AS last_asked,
        (SELECT COUNT(*) FROM ${MemoryPromptsTable.name}
          WHERE created_at >= ?) AS asked_today
      FROM ${VisitsTable.name} visit
      JOIN ${PlacesTable.name} place ON place.id = visit.place_id
      JOIN ${DiaryTimelineItemsTable.name} card ON card.visit_id = visit.id
        AND card.event_type IN ('arrival', 'new_place')
      WHERE visit.id = ?
        AND NOT EXISTS (SELECT 1 FROM ${MemoryPromptsTable.name} prompt
          WHERE prompt.visit_id = visit.id)
        AND NOT EXISTS (SELECT 1 FROM ${DiaryMediaTable.name} media
          JOIN ${DiaryTimelineItemsTable.name} item
            ON item.id = media.timeline_item_id
          WHERE media.media_type = '${DiaryMediaTable.imageType}'
            AND item.occurred_at >= visit.arrived_at)
      LIMIT 1
      ''',
      [_time(DateTime(today.year, today.month, today.day)), visitId],
    );
    return rows.firstOrNull;
  }

  Future<void> addPhotoPrompt({
    required int visitId,
    required int timelineItemId,
    required DateTime shownAt,
  }) async {
    await (await _db).insert(MemoryPromptsTable.name, {
      MemoryPromptsTable.visitId: visitId,
      MemoryPromptsTable.timelineItemId: timelineItemId,
      MemoryPromptsTable.createdAt: _time(shownAt),
      MemoryPromptsTable.shownAt: _time(shownAt),
      MemoryPromptsTable.status: 'shown',
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }
}
