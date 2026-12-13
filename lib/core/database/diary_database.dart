import 'package:geolocator/geolocator.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../models/journal_document.dart';
import '../services/neighbourhood.dart';
import '../utils/display_helpers.dart';
import 'app_database.dart';
import 'database_constants.dart';

typedef PlacePhotoLocation = ({
  int snapshotId,
  String recordedAt,
  double latitude,
  double longitude,
  double? accuracyMetres,
  String? placeId,
});

typedef DiaryEntryMap = Map<String, Object?>;

class TimelineLocation {
  const TimelineLocation({
    required this.recordedAt,
    required this.latitude,
    required this.longitude,
    this.label = '',
    this.snapshotId,
  });

  final DateTime recordedAt;
  final double latitude;
  final double longitude;
  final String label;
  final int? snapshotId;

  bool isNewerMoveFrom(TimelineLocation previous, double minimumMetres) =>
      recordedAt.isAfter(previous.recordedAt) &&
      Geolocator.distanceBetween(
            previous.latitude,
            previous.longitude,
            latitude,
            longitude,
          ) >=
          minimumMetres;
}

class DiaryMediaInput {
  const DiaryMediaInput({required this.location, required this.type});

  final String location;
  final String type;
}

/// Contains all SQLite queries for diary entries, timeline events, and media.
///
/// Views never run SQL directly. They call a view model, which calls this class.
class DiaryDatabase {
  static const _placePhotoAccuracy =
      'location.${LocationSnapshotsTable.accuracyMetres}';

  // "Day started" counts too: on a day spent where the last one ended, it is
  // the only card at the place, and the Today banner uses its photo.
  // An item's location. "Day started" at a place reached the day before has
  // none of its own: it uses the one saved on arriving there, and so shows
  // the arrival card's photo without looking it up again.
  static const _itemSnapshotId =
      '''
    COALESCE(
      timeline.${DiaryTimelineItemsTable.locationSnapshotId},
      CASE WHEN timeline.${DiaryTimelineItemsTable.eventType} = 'day_baseline' THEN (
        SELECT arrival.${DiaryTimelineItemsTable.locationSnapshotId}
        FROM ${DiaryTimelineItemsTable.name} arrival
        WHERE arrival.${DiaryTimelineItemsTable.visitId} = timeline.${DiaryTimelineItemsTable.visitId}
          AND arrival.${DiaryTimelineItemsTable.locationSnapshotId} IS NOT NULL
        ORDER BY arrival.${DiaryTimelineItemsTable.occurredAt}
        LIMIT 1
      ) END
    )
  ''';

  static const _placePhotoStop =
      '''
    timeline.${DiaryTimelineItemsTable.source} = 'automatic'
    AND timeline.${DiaryTimelineItemsTable.eventType} IN ('arrival', 'new_place', 'location_change', 'day_baseline')
    AND COALESCE(place.${PlacesTable.isUserNamed}, 0) = 0
  ''';
  // Creates a diary data-access layer backed by the shared app database.
  const DiaryDatabase(this._appDatabase);

  final AppDatabase _appDatabase;

  static const _emptySummary =
      '${DiaryEntriesTable.deletedAt} IS NULL AND '
      '${DiaryEntriesTable.summaryGeneratedAt} IS NULL AND ${DiaryEntriesTable.richText} IS NULL AND '
      "${DiaryEntriesTable.title} = '' AND ${DiaryEntriesTable.textData} = ''";

  // Reserves a completed day for one worker, with a lease for interrupted runs.
  Future<String?> claimSummaryDay({
    required String firstDate,
    required String today,
    required DateTime claimedAt,
  }) async {
    final database = await _appDatabase.database;
    final expired = claimedAt.subtract(const Duration(minutes: 10));
    return database.transaction((transaction) async {
      final days = await transaction.query(
        DiaryEntriesTable.name,
        columns: [DiaryEntriesTable.date],
        where:
            '$_emptySummary AND ${DiaryEntriesTable.date} >= ? AND '
            '${DiaryEntriesTable.date} < ? AND '
            '(${DiaryEntriesTable.summaryClaimedAt} IS NULL OR '
            '${DiaryEntriesTable.summaryClaimedAt} < ?) AND EXISTS ('
            'SELECT 1 FROM ${DiaryTimelineItemsTable.name} timeline WHERE '
            'timeline.${DiaryTimelineItemsTable.entryDate} = '
            '${DiaryEntriesTable.name}.${DiaryEntriesTable.date})',
        whereArgs: [firstDate, today, expired.toUtc().toIso8601String()],
        orderBy: '${DiaryEntriesTable.date} DESC',
        limit: 1,
      );
      if (days.isEmpty) return null;
      final date = days.single[DiaryEntriesTable.date]! as String;
      await transaction.update(
        DiaryEntriesTable.name,
        {
          DiaryEntriesTable.summaryClaimedAt: claimedAt
              .toUtc()
              .toIso8601String(),
        },
        where: '${DiaryEntriesTable.date} = ?',
        whereArgs: [date],
      );
      return date;
    });
  }

  // Saves a generated draft only if the user left the summary blank.
  Future<bool> saveAutomaticSummary({
    required String date,
    required DateTime claimedAt,
    required String title,
    required String summary,
  }) async {
    final database = await _appDatabase.database;
    final now = _timestamp();
    final updated = await database.update(
      DiaryEntriesTable.name,
      {
        DiaryEntriesTable.title: title,
        DiaryEntriesTable.textData: summary,
        DiaryEntriesTable.summaryGeneratedAt: now,
        DiaryEntriesTable.summaryClaimedAt: null,
        DiaryEntriesTable.updatedAt: now,
      },
      where:
          '$_emptySummary AND ${DiaryEntriesTable.date} = ? AND '
          '${DiaryEntriesTable.summaryClaimedAt} = ?',
      whereArgs: [date, claimedAt.toUtc().toIso8601String()],
    );
    return updated == 1;
  }

  // Releases only this worker's lease after a failed or cancelled request.
  Future<void> releaseSummaryDay(String date, DateTime claimedAt) async {
    final database = await _appDatabase.database;
    await database.update(
      DiaryEntriesTable.name,
      {DiaryEntriesTable.summaryClaimedAt: null},
      where:
          '${DiaryEntriesTable.date} = ? AND '
          '${DiaryEntriesTable.summaryClaimedAt} = ?',
      whereArgs: [date, claimedAt.toUtc().toIso8601String()],
    );
  }

  // Returns a saved entry or an empty editable entry when one does not exist.
  Future<DiaryEntryMap?> getEntry(String date, {bool readOnly = false}) async {
    final entry = await readEntry(date);
    if (entry != null || readOnly) return entry;
    return _emptyEntry(date);
  }

  // Reads a saved entry for a date without creating a default entry.
  Future<DiaryEntryMap?> readEntry(String date) async {
    final database = await _appDatabase.database;
    final rows = await database.query(
      DiaryEntriesTable.name,
      where:
          '${DiaryEntriesTable.date} = ? AND '
          '${DiaryEntriesTable.deletedAt} IS NULL',
      whereArgs: [date],
      limit: 1,
    );

    if (rows.isEmpty) return null;

    final media = await _getEntryMedia(database, date);
    return {
      ..._entryFromRow(rows.single, media),
      'rich_text': mapJournalImages(
        rows.single[DiaryEntriesTable.richText] as String?,
        media,
        forStorage: false,
      ),
    };
  }

  // Updates the diary text for a date, creating the entry when necessary.
  Future<void> changeText(String date, String textData) {
    return _changeValue(date, DiaryEntriesTable.textData, textData);
  }

  // Updates the diary title for a date, creating the entry when necessary.
  Future<void> changeTitle(String date, String title) {
    return _changeValue(date, DiaryEntriesTable.title, title);
  }

  // Updates the diary mood for a date, creating the entry when necessary.
  Future<void> changeMood(String date, String mood) {
    return _changeValue(date, DiaryEntriesTable.mood, mood);
  }

  // Updates the manual title and text together, creating the entry if needed.
  Future<void> changeManualContent(
    String date, {
    required String title,
    required String textData,
    String? richText,
    String? mood,
    List<DiaryMediaInput> attachments = const [],
  }) async {
    final database = await _appDatabase.database;
    await database.transaction((transaction) async {
      await _ensureEntry(transaction, date);
      for (final item in attachments) {
        await _addSummaryMedia(transaction, date, item.location, item.type);
      }
      final stored = richText == null
          ? null
          : mapJournalImages(
              richText,
              await _getEntryMedia(transaction, date),
              forStorage: true,
            );
      await transaction.update(
        DiaryEntriesTable.name,
        {
          DiaryEntriesTable.title: title,
          DiaryEntriesTable.textData: textData,
          DiaryEntriesTable.richText: stored,
          DiaryEntriesTable.mood: ?mood,
          DiaryEntriesTable.updatedAt: _timestamp(),
          DiaryEntriesTable.deletedAt: null,
        },
        where: '${DiaryEntriesTable.date} = ?',
        whereArgs: [date],
      );
    });
  }

  // Adds one timestamped item to the automatic diary timeline.
  Future<int> addTimelineItem(
    String date, {
    required DateTime occurredAt,
    required String textData,
    required String mood,
    List<DiaryMediaInput> media = const [],
    String source = 'snippet',
    String eventType = 'note',
    int? locationSnapshotId,
    int? placeId,
    int? visitId,
    int? tripId,
    int? weatherSnapshotId,
    double confidence = 1,
  }) async {
    final database = await _appDatabase.database;
    return database.transaction((transaction) async {
      await _ensureEntry(transaction, date);
      final id = await transaction.insert(DiaryTimelineItemsTable.name, {
        DiaryTimelineItemsTable.entryDate: date,
        DiaryTimelineItemsTable.occurredAt: occurredAt
            .toUtc()
            .toIso8601String(),
        DiaryTimelineItemsTable.textData: textData,
        DiaryTimelineItemsTable.mood: mood,
        DiaryTimelineItemsTable.source: source,
        DiaryTimelineItemsTable.eventType: eventType,
        DiaryTimelineItemsTable.locationSnapshotId: locationSnapshotId,
        DiaryTimelineItemsTable.placeId: placeId,
        DiaryTimelineItemsTable.visitId: visitId,
        DiaryTimelineItemsTable.tripId: tripId,
        DiaryTimelineItemsTable.weatherSnapshotId: weatherSnapshotId,
        DiaryTimelineItemsTable.confidence: confidence,
      });
      await _insertMediaRows(
        transaction,
        date: date,
        timelineItemId: id,
        media: media,
      );
      await _touchEntry(transaction, date);
      return id;
    });
  }

  // The newest location and weather recorded on [date] at or before [at], so
  // a note added for an earlier time can show where the user was then.
  // [skipId] leaves out the note being moved.
  Future<({int? locationSnapshotId, int? weatherSnapshotId})> timelineContextAt(
    String date,
    DateTime at, {
    int skipId = 0,
  }) async {
    final database = await _appDatabase.database;
    Future<int?> latest(String column) async {
      final rows = await database.query(
        DiaryTimelineItemsTable.name,
        columns: [column],
        where:
            '${DiaryTimelineItemsTable.entryDate} = ? AND '
            '${DiaryTimelineItemsTable.occurredAt} <= ? AND '
            '${DiaryTimelineItemsTable.id} != ? AND $column IS NOT NULL',
        whereArgs: [date, at.toUtc().toIso8601String(), skipId],
        orderBy:
            '${DiaryTimelineItemsTable.occurredAt} DESC, '
            '${DiaryTimelineItemsTable.id} DESC',
        limit: 1,
      );
      return rows.isEmpty ? null : rows.single[column] as int?;
    }

    return (
      locationSnapshotId: await latest(
        DiaryTimelineItemsTable.locationSnapshotId,
      ),
      weatherSnapshotId: await latest(
        DiaryTimelineItemsTable.weatherSnapshotId,
      ),
    );
  }

  // Checks whether a particular automatic event was already saved today.
  Future<bool> hasTimelineEvent(String date, String eventType) async {
    final database = await _appDatabase.database;
    final rows = await database.query(
      DiaryTimelineItemsTable.name,
      columns: [DiaryTimelineItemsTable.id],
      where:
          '${DiaryTimelineItemsTable.entryDate} = ? AND '
          '${DiaryTimelineItemsTable.eventType} = ?',
      whereArgs: [date, eventType],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<TimelineLocation?> getLatestTimelineLocation(String date) async =>
      _latestTimelineLocation(await _appDatabase.database, date);

  // A fresh location can be recorded without waiting for a weather result.
  Future<int?> saveAutomaticLocation(
    String date,
    TimelineLocation location, {
    required double minimumMetres,
    double? accuracyMetres,
    int? savedPlaceId,
  }) async {
    final database = await _appDatabase.database;
    return database.transaction((transaction) async {
      // Every 220 m, even within one area: a walk around the block still
      // gets its route. Trip cards list only one place every 5 minutes.
      final previous = await _latestTimelineLocation(transaction, date);
      if (previous != null &&
          !location.isNewerMoveFrom(previous, minimumMetres)) {
        return null;
      }

      final trashed = await transaction.query(
        DiaryEntriesTable.name,
        columns: [DiaryEntriesTable.date],
        where:
            '${DiaryEntriesTable.date} = ? AND ${DiaryEntriesTable.deletedAt} IS NOT NULL',
        whereArgs: [date],
        limit: 1,
      );
      if (trashed.isNotEmpty) return null;

      final occurredAt = location.recordedAt.toUtc().toIso8601String();
      final snapshotId = await transaction.insert(LocationSnapshotsTable.name, {
        LocationSnapshotsTable.recordedAt: occurredAt,
        LocationSnapshotsTable.latitude: location.latitude,
        LocationSnapshotsTable.longitude: location.longitude,
        LocationSnapshotsTable.locationLabel: location.label,
        LocationSnapshotsTable.accuracyMetres: accuracyMetres,
      });
      await _ensureEntry(transaction, date);
      final hasName = namedLocationLabel(location.label).isNotEmpty;
      // Inside a place the user saved, they're *at* it ("At Home"), not near.
      final text = savedPlaceId != null
          ? 'At ${location.label}'
          : hasName
          ? previous == null
                ? 'Near ${location.label}'
                : 'Moved near ${location.label}'
          : previous == null
          ? 'Location recorded'
          : 'Location changed';
      await transaction.insert(DiaryTimelineItemsTable.name, {
        DiaryTimelineItemsTable.entryDate: date,
        DiaryTimelineItemsTable.occurredAt: occurredAt,
        DiaryTimelineItemsTable.textData: text,
        DiaryTimelineItemsTable.source: 'automatic',
        DiaryTimelineItemsTable.eventType:
            DiaryTimelineItemsTable.locationChangeEvent,
        DiaryTimelineItemsTable.locationSnapshotId: snapshotId,
        DiaryTimelineItemsTable.placeId: savedPlaceId,
      });
      await _touchEntry(transaction, date);
      return snapshotId;
    });
  }

  Future<TimelineLocation?> _latestTimelineLocation(
    DatabaseExecutor database,
    String date,
  ) async {
    final rows = await database.rawQuery(
      '''
      SELECT timeline.${DiaryTimelineItemsTable.occurredAt},
        location.${LocationSnapshotsTable.latitude},
        location.${LocationSnapshotsTable.longitude},
        location.${LocationSnapshotsTable.locationLabel},
        location.${LocationSnapshotsTable.neighbourhood},
        location.${LocationSnapshotsTable.id} AS snapshot_id
      FROM ${DiaryTimelineItemsTable.name} timeline
      JOIN ${LocationSnapshotsTable.name} location
        ON location.${LocationSnapshotsTable.id} = timeline.${DiaryTimelineItemsTable.locationSnapshotId}
      WHERE timeline.${DiaryTimelineItemsTable.entryDate} = ?
        AND timeline.${DiaryTimelineItemsTable.source} = 'automatic'
        AND timeline.${DiaryTimelineItemsTable.eventType} IN ('day_baseline', 'location_change', 'new_place', 'arrival')
      ORDER BY timeline.${DiaryTimelineItemsTable.occurredAt} DESC,
        timeline.${DiaryTimelineItemsTable.id} DESC
      LIMIT 1
      ''',
      [date],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final occurredAt = DateTime.tryParse(
      row[DiaryTimelineItemsTable.occurredAt]! as String,
    );
    if (occurredAt == null) return null;
    return TimelineLocation(
      recordedAt: occurredAt,
      latitude: (row[LocationSnapshotsTable.latitude]! as num).toDouble(),
      longitude: (row[LocationSnapshotsTable.longitude]! as num).toDouble(),
      label:
          Neighbourhood.decode(row[LocationSnapshotsTable.neighbourhood])
              ?.name ??
          row[LocationSnapshotsTable.locationLabel]! as String,
      snapshotId: row['snapshot_id'] as int?,
    );
  }

  // Adds an imported event once, or refreshes it when the same source is seen again.
  Future<int> saveImportedTimelineItem(
    String date, {
    required DateTime occurredAt,
    required String textData,
    required String source,
    required String eventType,
  }) async {
    final database = await _appDatabase.database;
    return database.transaction((transaction) async {
      await _ensureEntry(transaction, date);
      final rows = await transaction.query(
        DiaryTimelineItemsTable.name,
        columns: [DiaryTimelineItemsTable.id],
        where:
            '${DiaryTimelineItemsTable.entryDate} = ? AND '
            '${DiaryTimelineItemsTable.source} = ?',
        whereArgs: [date, source],
        limit: 1,
      );
      final values = <String, Object?>{
        DiaryTimelineItemsTable.entryDate: date,
        DiaryTimelineItemsTable.occurredAt: occurredAt
            .toUtc()
            .toIso8601String(),
        DiaryTimelineItemsTable.textData: textData,
        DiaryTimelineItemsTable.mood: '',
        DiaryTimelineItemsTable.source: source,
        DiaryTimelineItemsTable.eventType: eventType,
        DiaryTimelineItemsTable.confidence: 1.0,
      };

      late final int id;
      if (rows.isEmpty) {
        id = await transaction.insert(DiaryTimelineItemsTable.name, values);
      } else {
        id = rows.single[DiaryTimelineItemsTable.id]! as int;
        await transaction.update(
          DiaryTimelineItemsTable.name,
          values,
          where: '${DiaryTimelineItemsTable.id} = ?',
          whereArgs: [id],
        );
      }
      await _touchEntry(transaction, date);
      return id;
    });
  }

  // Replaces the editable content and media for one timeline item. A note's
  // text lives in text_data; on an automatic item the user's words go to
  // user_note so the automatic text is kept. A note given a new time
  // ([movedTo]) also takes the place and weather recorded at that time.
  /// Points one note or automatic update at a location the user picked.
  Future<void> setTimelineItemLocation(
    int itemId,
    int locationSnapshotId,
  ) async {
    final database = await _appDatabase.database;
    await database.update(
      DiaryTimelineItemsTable.name,
      {DiaryTimelineItemsTable.locationSnapshotId: locationSnapshotId},
      where: '${DiaryTimelineItemsTable.id} = ?',
      whereArgs: [itemId],
    );
  }

  Future<void> updateTimelineItem(
    int id, {
    required String date,
    required String text,
    required bool isAutomatic,
    required String mood,
    required List<DiaryMediaInput> media,
    DateTime? movedTo,
  }) async {
    final context = movedTo == null
        ? null
        : await timelineContextAt(date, movedTo, skipId: id);
    final database = await _appDatabase.database;
    await database.transaction((transaction) async {
      final updated = await transaction.update(
        DiaryTimelineItemsTable.name,
        {
          if (isAutomatic)
            DiaryTimelineItemsTable.userNote: text.isEmpty ? null : text
          else
            DiaryTimelineItemsTable.textData: text,
          DiaryTimelineItemsTable.mood: mood,
          if (context != null) ...{
            DiaryTimelineItemsTable.occurredAt: movedTo!
                .toUtc()
                .toIso8601String(),
            DiaryTimelineItemsTable.locationSnapshotId:
                context.locationSnapshotId,
            DiaryTimelineItemsTable.weatherSnapshotId:
                context.weatherSnapshotId,
          },
        },
        where:
            '${DiaryTimelineItemsTable.id} = ? AND '
            '${DiaryTimelineItemsTable.entryDate} = ? AND EXISTS ('
            'SELECT 1 FROM ${DiaryEntriesTable.name} '
            'WHERE ${DiaryEntriesTable.date} = ? AND '
            '${DiaryEntriesTable.deletedAt} IS NULL)',
        whereArgs: [id, date, date],
      );
      if (updated == 0) {
        throw StateError('The timeline item does not exist.');
      }
      await transaction.delete(
        DiaryMediaTable.name,
        where:
            '${DiaryMediaTable.entryDate} = ? AND '
            '${DiaryMediaTable.timelineItemId} = ?',
        whereArgs: [date, id],
      );
      await _insertMediaRows(
        transaction,
        date: date,
        timelineItemId: id,
        media: media,
      );
      await _touchEntry(transaction, date);
    });
  }

  // Deletes one timeline item belonging to the requested diary date.
  Future<void> deleteTimelineItem(int id, String date) async {
    final database = await _appDatabase.database;
    await database.transaction((transaction) async {
      await transaction.delete(
        DiaryTimelineItemsTable.name,
        where:
            '${DiaryTimelineItemsTable.id} = ? AND '
            '${DiaryTimelineItemsTable.entryDate} = ?',
        whereArgs: [id, date],
      );
      await _touchEntry(transaction, date);
    });
  }

  // Deletes the automatic location updates since [since] that the user hasn't
  // added to. An arrival is dated from the start of the stay, so updates
  // saved while it was being confirmed are really the arriving.
  Future<void> deleteAutomaticLocationsSince(
    String date,
    DateTime since,
  ) async {
    final database = await _appDatabase.database;
    await database.delete(
      DiaryTimelineItemsTable.name,
      where:
          '${DiaryTimelineItemsTable.entryDate} = ? AND '
          '${DiaryTimelineItemsTable.occurredAt} >= ? AND '
          "${DiaryTimelineItemsTable.source} = 'automatic' AND "
          '${DiaryTimelineItemsTable.eventType} = ? AND '
          "COALESCE(${DiaryTimelineItemsTable.userNote}, '') = '' AND "
          "COALESCE(${DiaryTimelineItemsTable.mood}, '') = '' AND "
          '${DiaryTimelineItemsTable.id} NOT IN (SELECT '
          '${DiaryMediaTable.timelineItemId} FROM ${DiaryMediaTable.name} '
          'WHERE ${DiaryMediaTable.timelineItemId} IS NOT NULL)',
      whereArgs: [
        date,
        since.toUtc().toIso8601String(),
        DiaryTimelineItemsTable.locationChangeEvent,
      ],
    );
  }

  // Returns a day's active timeline, or just the requested item and its media.
  Future<List<DiaryEntryMap>> getTimelineItems(
    String date, {
    int? itemId,
  }) async {
    final database = await _appDatabase.database;
    final rows = await database.rawQuery(
      '''
      SELECT
        timeline.*,
        COALESCE(
          NULLIF(location.${LocationSnapshotsTable.locationLabel}, ''),
          NULLIF(place.${PlacesTable.nameColumn}, ''),
          ''
        ) AS location_label,
        COALESCE(location.${LocationSnapshotsTable.latitude}, visit.${VisitsTable.latitude}, place.${PlacesTable.latitude}) AS map_latitude,
        COALESCE(location.${LocationSnapshotsTable.longitude}, visit.${VisitsTable.longitude}, place.${PlacesTable.longitude}) AS map_longitude,
        CASE WHEN timeline.${DiaryTimelineItemsTable.source} = 'automatic'
          AND COALESCE(place.${PlacesTable.isUserNamed}, 0) = 0
          THEN COALESCE(place.${PlacesTable.neighbourhood}, location.${LocationSnapshotsTable.neighbourhood})
        END AS neighbourhood,
        CASE WHEN place.${PlacesTable.isUserNamed} = 1
          THEN place.${PlacesTable.nameColumn}
        END AS saved_name,
        COALESCE(place.${PlacesTable.isUserNamed}, 0) AS at_saved_place,
        -- Every stop with a location tries for a photo; the card shows none
        -- only when Google has nothing. A visit waits for its name: until
        -- Google answers, the card only has the area's name, and the photo
        -- would be of the area.
        CASE WHEN $_placePhotoStop AND (
          timeline.${DiaryTimelineItemsTable.placeId} IS NULL OR
          place.${PlacesTable.neighbourhood} IS NOT NULL
        ) THEN location.${LocationSnapshotsTable.id} IS NOT NULL
        END AS can_load_place_photo,
        trip.${TripsTable.transportMode} AS transport_mode,
        COALESCE(weather.${WeatherSnapshotsTable.weatherLabel}, '')
          AS weather_label
      FROM ${DiaryTimelineItemsTable.name} timeline
      INNER JOIN ${DiaryEntriesTable.name} entry
        ON entry.${DiaryEntriesTable.date} =
           timeline.${DiaryTimelineItemsTable.entryDate}
      LEFT JOIN ${LocationSnapshotsTable.name} location
        ON location.${LocationSnapshotsTable.id} = $_itemSnapshotId
      LEFT JOIN ${PlacesTable.name} place
        ON place.${PlacesTable.id} = timeline.${DiaryTimelineItemsTable.placeId}
      LEFT JOIN ${VisitsTable.name} visit
        ON visit.${VisitsTable.id} = timeline.${DiaryTimelineItemsTable.visitId}
      LEFT JOIN ${TripsTable.name} trip
        ON trip.${TripsTable.id} = timeline.${DiaryTimelineItemsTable.tripId}
        AND trip.${TripsTable.endVisitId} = timeline.${DiaryTimelineItemsTable.visitId}
        AND trip.${TripsTable.endedAt} IS NOT NULL
        AND timeline.${DiaryTimelineItemsTable.eventType} IN ('arrival', 'new_place')
      LEFT JOIN ${WeatherSnapshotsTable.name} weather
        ON weather.${WeatherSnapshotsTable.id} =
           timeline.${DiaryTimelineItemsTable.weatherSnapshotId}
      WHERE timeline.${DiaryTimelineItemsTable.entryDate} = ?
        AND entry.${DiaryEntriesTable.deletedAt} IS NULL
        ${itemId == null ? '' : 'AND timeline.${DiaryTimelineItemsTable.id} = ?'}
      ORDER BY timeline.${DiaryTimelineItemsTable.occurredAt} ASC,
        -- Same time: Day started, left, moved, then arrived.
        CASE timeline.${DiaryTimelineItemsTable.eventType}
          WHEN 'day_baseline' THEN 0 WHEN 'departure' THEN 1
          WHEN 'location_change' THEN 2 WHEN 'arrival' THEN 3
          WHEN 'new_place' THEN 3 ELSE 4
        END,
        timeline.${DiaryTimelineItemsTable.id} ASC
      ''',
      [date, ?itemId],
    );
    if (rows.isEmpty) return const [];

    final timelineIds = rows
        .map((row) => row[DiaryTimelineItemsTable.id]! as int)
        .toList(growable: false);
    final placeholders = List.filled(timelineIds.length, '?').join(', ');
    final mediaRows = await database.query(
      DiaryMediaTable.name,
      where: '${DiaryMediaTable.timelineItemId} IN ($placeholders)',
      whereArgs: timelineIds,
      orderBy:
          '${DiaryMediaTable.timelineItemId} ASC, '
          '${DiaryMediaTable.mediaType} ASC, '
          '${DiaryMediaTable.sortOrder} ASC',
    );
    final mediaByTimelineId = <int, List<DiaryEntryMap>>{};
    for (final mediaRow in mediaRows) {
      final timelineItemId = mediaRow[DiaryMediaTable.timelineItemId]! as int;
      mediaByTimelineId
          .putIfAbsent(timelineItemId, () => [])
          .add(_mediaFromRow(mediaRow));
    }

    return rows
        .map((row) {
          final id = row[DiaryTimelineItemsTable.id]! as int;
          final neighbourhood = Neighbourhood.decode(row['neighbourhood']);
          final savedName = row['saved_name'] as String?;
          final placeName = savedName ?? neighbourhood?.name;
          // Stay updates show it too, so a day spent at a place reached on an
          // earlier day still gets its photo (the timeline shows each photo
          // once per day, on the first bubble that has it).
          final showsNeighbourhood = const {
            'new_place',
            'arrival',
            DiaryTimelineItemsTable.locationChangeEvent,
            'day_baseline',
            'weather',
            'hourly_checkin',
          }.contains(row[DiaryTimelineItemsTable.eventType]);
          return {
            'id': row[DiaryTimelineItemsTable.id],
            'date': row[DiaryTimelineItemsTable.entryDate],
            'occurred_at': row[DiaryTimelineItemsTable.occurredAt],
            'text_data': _visitText(
              row,
              placeName,
              isLandmark:
                  savedName != null || neighbourhood?.isLandmark == true,
            ),
            'user_note': row[DiaryTimelineItemsTable.userNote] ?? '',
            'mood': row[DiaryTimelineItemsTable.mood],
            'media': mediaByTimelineId[id] ?? const <DiaryEntryMap>[],
            'source': row[DiaryTimelineItemsTable.source],
            'location_label':
                placeName ??
                namedLocationLabel(row['location_label'] as String? ?? ''),
            'neighbourhood': showsNeighbourhood ? neighbourhood : null,
            'can_load_place_photo': row['can_load_place_photo'] == 1,
            'weather_label': row['weather_label'],
            'map_latitude': row['map_latitude'],
            'map_longitude': row['map_longitude'],
            'transport_mode': row['transport_mode'],
            'event_type': row[DiaryTimelineItemsTable.eventType],
            'at_saved_place': row['at_saved_place'] == 1,
            'location_snapshot_id':
                row[DiaryTimelineItemsTable.locationSnapshotId],
            'place_id': row[DiaryTimelineItemsTable.placeId],
            'visit_id': row[DiaryTimelineItemsTable.visitId],
            'trip_id': row[DiaryTimelineItemsTable.tripId],
            'weather_snapshot_id':
                row[DiaryTimelineItemsTable.weatherSnapshotId],
            'confidence': row[DiaryTimelineItemsTable.confidence],
          };
        })
        .toList(growable: false);
  }

  // Reads precise location data only when the user opens a photo preview.
  Future<PlacePhotoLocation?> getPlacePhotoLocation(int itemId) async {
    final database = await _appDatabase.database;
    final rows = await database.rawQuery(
      '''
      SELECT location.*, $_placePhotoAccuracy AS photo_accuracy
      FROM ${DiaryTimelineItemsTable.name} timeline
      JOIN ${DiaryEntriesTable.name} entry
        ON entry.${DiaryEntriesTable.date} = timeline.${DiaryTimelineItemsTable.entryDate}
      JOIN ${LocationSnapshotsTable.name} location
        ON location.${LocationSnapshotsTable.id} = $_itemSnapshotId
      LEFT JOIN ${PlacesTable.name} place
        ON place.${PlacesTable.id} = timeline.${DiaryTimelineItemsTable.placeId}
      WHERE timeline.${DiaryTimelineItemsTable.id} = ?
        AND entry.${DiaryEntriesTable.deletedAt} IS NULL
        AND $_placePhotoStop
      ''',
      [itemId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      snapshotId: row[LocationSnapshotsTable.id]! as int,
      recordedAt: row[LocationSnapshotsTable.recordedAt]! as String,
      latitude: (row[LocationSnapshotsTable.latitude]! as num).toDouble(),
      longitude: (row[LocationSnapshotsTable.longitude]! as num).toDouble(),
      accuracyMetres: (row['photo_accuracy'] as num?)?.toDouble(),
      placeId: row[LocationSnapshotsTable.googlePlaceId] as String?,
    );
  }

  // Keeps only the reusable ID and makes sure the source snapshot still exists.
  Future<void> savePlacePhotoId(PlacePhotoLocation location, String id) async {
    final database = await _appDatabase.database;
    await database.update(
      LocationSnapshotsTable.name,
      {LocationSnapshotsTable.googlePlaceId: id},
      where:
          '${LocationSnapshotsTable.id} = ? AND '
          '${LocationSnapshotsTable.recordedAt} = ? AND '
          '${LocationSnapshotsTable.latitude} = ? AND '
          '${LocationSnapshotsTable.longitude} = ? AND '
          '${LocationSnapshotsTable.googlePlaceId} IS NULL',
      whereArgs: [
        location.snapshotId,
        location.recordedAt,
        location.latitude,
        location.longitude,
      ],
    );
  }

  // Once a stop has a name, its automatic sentence uses it. A landmark or a
  // saved place is "at"; an area is only "near".
  String _visitText(
    DiaryEntryMap row,
    String? name, {
    required bool isLandmark,
  }) {
    final text = row[DiaryTimelineItemsTable.textData]! as String;
    if (name == null) return text;
    final moved = text.startsWith('Moved') || text == 'Location changed';
    return switch (row[DiaryTimelineItemsTable.eventType]) {
      DiaryTimelineItemsTable.locationChangeEvent =>
        row['at_saved_place'] == 1
            ? 'At $name'
            : moved
            ? 'Moved near $name'
            : 'Near $name',
      'new_place' => isLandmark ? 'Visited $name' : 'Stopped near $name',
      'arrival' => isLandmark ? 'Arrived at $name' : 'Stopped near $name',
      'departure' => isLandmark ? 'Left $name' : 'Left the area near $name',
      _ => text,
    };
  }

  // Writes one supported entry column inside a transaction.
  Future<void> _changeValue(String date, String column, String value) async {
    final database = await _appDatabase.database;
    await database.transaction((transaction) async {
      await _ensureEntry(transaction, date);
      await transaction.update(
        DiaryEntriesTable.name,
        {
          column: value,
          if (column == DiaryEntriesTable.textData)
            DiaryEntriesTable.richText: null,
          DiaryEntriesTable.updatedAt: _timestamp(),
          DiaryEntriesTable.deletedAt: null,
        },
        where: '${DiaryEntriesTable.date} = ?',
        whereArgs: [date],
      );
    });
  }

  // Adds an ordered image location to the entry for a date.
  Future<void> addImage(String date, String imageLocation) async {
    return addEntryMedia(
      date,
      location: imageLocation,
      mediaType: DiaryMediaTable.imageType,
    );
  }

  // Removes an image location from the entry for a date.
  Future<void> deleteImage(String date, String imageLocation) async {
    return deleteEntryMedia(
      date,
      location: imageLocation,
      mediaType: DiaryMediaTable.imageType,
    );
  }

  // Adds an ordered voice memo location to the entry for a date.
  Future<void> addVoiceMemo(String date, String audioLocation) async {
    return addEntryMedia(
      date,
      location: audioLocation,
      mediaType: DiaryMediaTable.voiceMemoType,
    );
  }

  // Removes a voice memo location from the entry for a date.
  Future<void> deleteVoiceMemo(String date, String audioLocation) async {
    return deleteEntryMedia(
      date,
      location: audioLocation,
      mediaType: DiaryMediaTable.voiceMemoType,
    );
  }

  // Adds one ordered media file of any type to a diary summary.
  Future<void> addEntryMedia(
    String date, {
    required String location,
    required String mediaType,
  }) async {
    if (location.isEmpty || mediaType.isEmpty) {
      throw ArgumentError('Media location and type must not be empty.');
    }
    final database = await _appDatabase.database;
    await database.transaction((transaction) async {
      await _ensureEntry(transaction, date);
      await _addSummaryMedia(transaction, date, location, mediaType);
      await _touchEntry(transaction, date);
    });
  }

  // Registers a summary attachment in the same transaction as its document.
  Future<void> _addSummaryMedia(
    DatabaseExecutor transaction,
    String date,
    String location,
    String mediaType,
  ) async {
    final result = await transaction.rawQuery(
      '''
        SELECT COALESCE(MAX(${DiaryMediaTable.sortOrder}), -1) + 1
          AS next_order
        FROM ${DiaryMediaTable.name}
        WHERE ${DiaryMediaTable.entryDate} = ?
          AND ${DiaryMediaTable.timelineItemId} IS NULL
          AND ${DiaryMediaTable.mediaType} = ?
        ''',
      [date, mediaType],
    );
    final nextOrder = result.single['next_order'] as int;
    await transaction.insert(DiaryMediaTable.name, {
      DiaryMediaTable.entryDate: date,
      DiaryMediaTable.timelineItemId: null,
      DiaryMediaTable.mediaLocation: location,
      DiaryMediaTable.mediaType: mediaType,
      DiaryMediaTable.sortOrder: nextOrder,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  // Deletes one media file of any type from a diary summary.
  Future<void> deleteEntryMedia(
    String date, {
    required String location,
    required String mediaType,
  }) async {
    final database = await _appDatabase.database;
    await database.transaction((transaction) async {
      final deleted = await transaction.delete(
        DiaryMediaTable.name,
        where:
            '${DiaryMediaTable.entryDate} = ? AND '
            '${DiaryMediaTable.timelineItemId} IS NULL AND '
            '${DiaryMediaTable.mediaLocation} = ? AND '
            '${DiaryMediaTable.mediaType} = ?',
        whereArgs: [date, location, mediaType],
      );
      if (deleted > 0) {
        await _touchEntry(transaction, date);
      }
    });
  }

  // Returns every saved diary entry ordered from newest to oldest.
  Future<List<DiaryEntryMap>> getAllEntriesNewestFirst() async {
    final database = await _appDatabase.database;
    final rows = await database.query(
      DiaryEntriesTable.name,
      where: '${DiaryEntriesTable.deletedAt} IS NULL',
      orderBy: '${DiaryEntriesTable.date} DESC',
    );
    return _attachMedia(database, rows);
  }

  // Returns every persisted media path for encryption migration.
  Future<List<String>> getAllMediaLocations() async {
    final database = await _appDatabase.database;
    final mediaRows = await database.query(
      DiaryMediaTable.name,
      columns: [DiaryMediaTable.mediaLocation],
    );
    return <String>{
      ...mediaRows
          .map((row) => row[DiaryMediaTable.mediaLocation])
          .whereType<String>(),
    }.toList(growable: false);
  }

  // Checks for any local diary, including timeline-only and trashed entries.
  Future<bool> hasAnyEntries() async {
    final database = await _appDatabase.database;
    final rows = await database.query(
      DiaryEntriesTable.name,
      columns: [DiaryEntriesTable.date],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  // Searches manual and automatic diary content using a case-insensitive match.
  Future<List<DiaryEntryMap>> searchDiary(String text) async {
    final searchText = text.trim();
    if (searchText.isEmpty) return [];

    final database = await _appDatabase.database;
    final rows = await database.query(
      DiaryEntriesTable.name,
      where:
          '''
        ${DiaryEntriesTable.deletedAt} IS NULL AND (
          INSTR(LOWER(${DiaryEntriesTable.date}), LOWER(?)) > 0 OR
          INSTR(LOWER(${DiaryEntriesTable.title}), LOWER(?)) > 0 OR
          INSTR(LOWER(${DiaryEntriesTable.textData}), LOWER(?)) > 0 OR
          INSTR(LOWER(${DiaryEntriesTable.mood}), LOWER(?)) > 0 OR
          EXISTS (
            SELECT 1
            FROM ${DiaryTimelineItemsTable.name} timeline
            LEFT JOIN ${LocationSnapshotsTable.name} location
              ON location.id = timeline.${DiaryTimelineItemsTable.locationSnapshotId}
            LEFT JOIN ${PlacesTable.name} place
              ON place.id = timeline.${DiaryTimelineItemsTable.placeId}
            WHERE timeline.${DiaryTimelineItemsTable.entryDate} =
                  ${DiaryEntriesTable.name}.${DiaryEntriesTable.date}
              AND (
                INSTR(
                  LOWER(timeline.${DiaryTimelineItemsTable.textData}), LOWER(?)
                ) > 0 OR
                INSTR(
                  LOWER(COALESCE(timeline.${DiaryTimelineItemsTable.userNote}, '')),
                  LOWER(?)
                ) > 0 OR
                INSTR(
                  LOWER(timeline.${DiaryTimelineItemsTable.mood}), LOWER(?)
                ) > 0 OR
                INSTR(LOWER(location.${LocationSnapshotsTable.locationLabel}), LOWER(?)) > 0 OR
                INSTR(LOWER(place.${PlacesTable.nameColumn}), LOWER(?)) > 0 OR
                INSTR(LOWER(COALESCE(
                  CASE WHEN json_valid(place.${PlacesTable.neighbourhood})
                    THEN json_extract(place.${PlacesTable.neighbourhood}, '\$.name') END,
                  CASE WHEN json_valid(location.${LocationSnapshotsTable.neighbourhood})
                    THEN json_extract(location.${LocationSnapshotsTable.neighbourhood}, '\$.name') END
                )), LOWER(?)) > 0
              )
          )
        )
      ''',
      whereArgs: List.filled(10, searchText),
      orderBy: '${DiaryEntriesTable.date} DESC',
    );
    return _attachMedia(database, rows);
  }

  // Returns one calendar item per day for the requested month.
  Future<List<DiaryEntryMap>> getMonthData(int year, int month) async {
    final firstDate = DateTime(year, month);
    final lastDate = DateTime(year, month + 1, 0);
    final firstDateKey = formatDateKey(firstDate);
    final lastDateKey = formatDateKey(lastDate);
    final database = await _appDatabase.database;
    final rows = await database.query(
      DiaryEntriesTable.name,
      where:
          '${DiaryEntriesTable.date} BETWEEN ? AND ? AND '
          '${DiaryEntriesTable.deletedAt} IS NULL',
      whereArgs: [firstDateKey, lastDateKey],
    );
    final entries = await _attachMedia(database, rows);
    final entriesByDate = {
      for (final entry in entries) entry['date']! as String: entry,
    };

    return List.generate(lastDate.day, (index) {
      final date = formatDateKey(DateTime(year, month, index + 1));
      return {'date': date, 'entry': entriesByDate[date]};
    });
  }

  // Moves an entry to Trash, where it remains recoverable for 30 days.
  Future<void> deleteEntry(String date) async {
    final database = await _appDatabase.database;
    final timestamp = _timestamp();
    final changedRows = await database.update(
      DiaryEntriesTable.name,
      {
        DiaryEntriesTable.deletedAt: timestamp,
        DiaryEntriesTable.updatedAt: timestamp,
      },
      where:
          '${DiaryEntriesTable.date} = ? AND '
          '${DiaryEntriesTable.deletedAt} IS NULL',
      whereArgs: [date],
    );
    if (changedRows == 0) {
      throw StateError('No active diary entry exists for $date.');
    }
  }

  // Returns trashed entries with the most recently deleted item first.
  Future<List<DiaryEntryMap>> getTrashedEntriesNewestFirst() async {
    final database = await _appDatabase.database;
    final rows = await database.query(
      DiaryEntriesTable.name,
      where: '${DiaryEntriesTable.deletedAt} IS NOT NULL',
      orderBy: '${DiaryEntriesTable.deletedAt} DESC',
    );
    return _attachMedia(database, rows);
  }

  // Restores one entry to the calendar, lists, and search results.
  Future<void> restoreEntry(String date) async {
    final database = await _appDatabase.database;
    await database.update(
      DiaryEntriesTable.name,
      {
        DiaryEntriesTable.deletedAt: null,
        DiaryEntriesTable.updatedAt: _timestamp(),
      },
      where: '${DiaryEntriesTable.date} = ?',
      whereArgs: [date],
    );
  }

  // Permanently deletes one entry and returns its media files for cleanup.
  Future<List<String>> permanentlyDeleteEntry(String date) async {
    final database = await _appDatabase.database;
    return database.transaction((transaction) async {
      final rows = await transaction.query(
        DiaryEntriesTable.name,
        columns: [DiaryEntriesTable.date],
        where:
            '${DiaryEntriesTable.date} = ? AND '
            '${DiaryEntriesTable.deletedAt} IS NOT NULL',
        whereArgs: [date],
        limit: 1,
      );
      if (rows.isEmpty) return <String>[];
      return _permanentlyDeleteDates(transaction, [date]);
    });
  }

  // Permanently deletes trash older than 30 days and returns its media files.
  Future<List<String>> deleteExpiredTrash() async {
    final cutoff = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 30))
        .toIso8601String();
    final database = await _appDatabase.database;
    return database.transaction((transaction) async {
      final rows = await transaction.query(
        DiaryEntriesTable.name,
        columns: [DiaryEntriesTable.date],
        where:
            '${DiaryEntriesTable.deletedAt} IS NOT NULL AND '
            '${DiaryEntriesTable.deletedAt} <= ?',
        whereArgs: [cutoff],
      );
      return _permanentlyDeleteDates(
        transaction,
        rows
            .map((row) => row[DiaryEntriesTable.date])
            .whereType<String>()
            .toList(growable: false),
      );
    });
  }

  // Permanently deletes every entry currently in Trash.
  Future<List<String>> emptyTrash() async {
    final database = await _appDatabase.database;
    return database.transaction((transaction) async {
      final rows = await transaction.query(
        DiaryEntriesTable.name,
        columns: [DiaryEntriesTable.date],
        where: '${DiaryEntriesTable.deletedAt} IS NOT NULL',
      );
      return _permanentlyDeleteDates(
        transaction,
        rows
            .map((row) => row[DiaryEntriesTable.date])
            .whereType<String>()
            .toList(growable: false),
      );
    });
  }

  // Removes entry rows in one transaction and gathers their local media paths.
  Future<List<String>> _permanentlyDeleteDates(
    DatabaseExecutor database,
    List<String> dates,
  ) async {
    if (dates.isEmpty) return [];
    final placeholders = List.filled(dates.length, '?').join(', ');
    final mediaRows = await database.query(
      DiaryMediaTable.name,
      columns: [DiaryMediaTable.mediaLocation],
      where: '${DiaryMediaTable.entryDate} IN ($placeholders)',
      whereArgs: dates,
    );
    final timelineRows = await database.query(
      DiaryTimelineItemsTable.name,
      columns: [
        DiaryTimelineItemsTable.id,
        DiaryTimelineItemsTable.locationSnapshotId,
        DiaryTimelineItemsTable.weatherSnapshotId,
      ],
      where: '${DiaryTimelineItemsTable.entryDate} IN ($placeholders)',
      whereArgs: dates,
    );
    final timelineIds = timelineRows
        .map((row) => row[DiaryTimelineItemsTable.id])
        .whereType<int>()
        .toList(growable: false);
    final locationSnapshotIds = timelineRows
        .map((row) => row[DiaryTimelineItemsTable.locationSnapshotId])
        .whereType<int>()
        .toSet();
    final weatherSnapshotIds = timelineRows
        .map((row) => row[DiaryTimelineItemsTable.weatherSnapshotId])
        .whereType<int>()
        .toSet();

    if (timelineIds.isNotEmpty) {
      final timelinePlaceholders = List.filled(
        timelineIds.length,
        '?',
      ).join(', ');
      await database.delete(
        MemoryPromptsTable.name,
        where:
            '${MemoryPromptsTable.timelineItemId} '
            'IN ($timelinePlaceholders)',
        whereArgs: timelineIds,
      );
    }
    await database.delete(
      DiaryEntriesTable.name,
      where: '${DiaryEntriesTable.date} IN ($placeholders)',
      whereArgs: dates,
    );

    await _deleteOrphanSnapshots(
      database,
      table: LocationSnapshotsTable.name,
      idColumn: LocationSnapshotsTable.id,
      timelineColumn: DiaryTimelineItemsTable.locationSnapshotId,
      ids: locationSnapshotIds,
    );
    await _deleteOrphanSnapshots(
      database,
      table: WeatherSnapshotsTable.name,
      idColumn: WeatherSnapshotsTable.id,
      timelineColumn: DiaryTimelineItemsTable.weatherSnapshotId,
      ids: weatherSnapshotIds,
    );

    return mediaRows
        .map((row) => row[DiaryMediaTable.mediaLocation])
        .whereType<String>()
        .toSet()
        .toList(growable: false);
  }

  // Removes location or weather snapshots no remaining timeline item uses.
  Future<void> _deleteOrphanSnapshots(
    DatabaseExecutor database, {
    required String table,
    required String idColumn,
    required String timelineColumn,
    required Set<int> ids,
  }) async {
    if (ids.isEmpty) return;
    final placeholders = List.filled(ids.length, '?').join(', ');
    await database.delete(
      table,
      where:
          '$idColumn IN ($placeholders) AND NOT EXISTS ('
          'SELECT 1 FROM ${DiaryTimelineItemsTable.name} timeline '
          'WHERE timeline.$timelineColumn = $table.$idColumn)',
      whereArgs: ids.toList(growable: false),
    );
  }

  // Combines entry rows with their ordered image and voice memo locations.
  Future<List<DiaryEntryMap>> _attachMedia(
    DatabaseExecutor database,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return [];

    final dates =
        rows.map((row) => row[DiaryEntriesTable.date]! as String).toList()
          ..sort();
    final mediaRows = await database.query(
      DiaryMediaTable.name,
      where:
          '${DiaryMediaTable.entryDate} BETWEEN ? AND ? AND '
          '${DiaryMediaTable.timelineItemId} IS NULL',
      whereArgs: [dates.first, dates.last],
      orderBy:
          '''
        ${DiaryMediaTable.entryDate} DESC,
        ${DiaryMediaTable.mediaType} ASC,
        ${DiaryMediaTable.sortOrder} ASC
      ''',
    );
    final mediaByDate = <String, List<DiaryEntryMap>>{};
    for (final mediaRow in mediaRows) {
      final date = mediaRow[DiaryMediaTable.entryDate]! as String;
      mediaByDate.putIfAbsent(date, () => []).add(_mediaFromRow(mediaRow));
    }

    return rows
        .map((row) {
          final date = row[DiaryEntriesTable.date]! as String;
          return _entryFromRow(row, mediaByDate[date] ?? const []);
        })
        .toList(growable: false);
  }

  // Loads all ordered media belonging directly to one diary summary.
  Future<List<DiaryEntryMap>> _getEntryMedia(
    DatabaseExecutor database,
    String date,
  ) async {
    final rows = await database.query(
      DiaryMediaTable.name,
      where:
          '${DiaryMediaTable.entryDate} = ? AND '
          '${DiaryMediaTable.timelineItemId} IS NULL',
      whereArgs: [date],
      orderBy:
          '${DiaryMediaTable.mediaType} ASC, '
          '${DiaryMediaTable.sortOrder} ASC',
    );
    return rows.map(_mediaFromRow).toList(growable: false);
  }

  // Inserts a blank entry when the requested date does not exist.
  Future<void> _ensureEntry(DatabaseExecutor database, String date) async {
    final now = _timestamp();
    await database.insert(DiaryEntriesTable.name, {
      DiaryEntriesTable.date: date,
      DiaryEntriesTable.createdAt: now,
      DiaryEntriesTable.updatedAt: now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  // Refreshes the updated timestamp after an entry-related change.
  Future<void> _touchEntry(DatabaseExecutor database, String date) async {
    await database.update(
      DiaryEntriesTable.name,
      {DiaryEntriesTable.updatedAt: _timestamp()},
      where: '${DiaryEntriesTable.date} = ?',
      whereArgs: [date],
    );
  }

  // Inserts ordered media rows for one timeline item using extensible types.
  Future<void> _insertMediaRows(
    DatabaseExecutor database, {
    required String date,
    required int timelineItemId,
    required List<DiaryMediaInput> media,
  }) async {
    final nextOrderByType = <String, int>{};
    for (final item in media) {
      if (item.location.isEmpty || item.type.isEmpty) {
        throw ArgumentError('Media location and type must not be empty.');
      }
      final sortOrder = nextOrderByType[item.type] ?? 0;
      await database.insert(DiaryMediaTable.name, {
        DiaryMediaTable.entryDate: date,
        DiaryMediaTable.timelineItemId: timelineItemId,
        DiaryMediaTable.mediaLocation: item.location,
        DiaryMediaTable.mediaType: item.type,
        DiaryMediaTable.sortOrder: sortOrder,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      nextOrderByType[item.type] = sortOrder + 1;
    }
  }

  // Converts a database media row into its public representation.
  DiaryEntryMap _mediaFromRow(Map<String, Object?> row) {
    return {
      'id': row[DiaryMediaTable.id],
      'location': row[DiaryMediaTable.mediaLocation],
      'type': row[DiaryMediaTable.mediaType],
      'sort_order': row[DiaryMediaTable.sortOrder],
    };
  }

  // Combines a diary row with all media attached directly to its summary.
  DiaryEntryMap _entryFromRow(
    Map<String, Object?> row,
    List<DiaryEntryMap> media,
  ) {
    final imageLocations = media
        .where((item) => item['type'] == DiaryMediaTable.imageType)
        .map((item) => item['location'])
        .whereType<String>()
        .toList(growable: false);
    final voiceMemoLocations = media
        .where((item) => item['type'] == DiaryMediaTable.voiceMemoType)
        .map((item) => item['location'])
        .whereType<String>()
        .toList(growable: false);
    return {
      'date': row[DiaryEntriesTable.date],
      'title': row[DiaryEntriesTable.title],
      'text_data': row[DiaryEntriesTable.textData],
      'media': media,
      'images_loc': imageLocations,
      'voice_memos_loc': voiceMemoLocations,
      'mood': row[DiaryEntriesTable.mood],
      'deleted_at': row[DiaryEntriesTable.deletedAt],
    };
  }

  // Builds an unsaved blank entry for the requested date.
  DiaryEntryMap _emptyEntry(String date) {
    return {
      'date': date,
      'title': '',
      'text_data': '',
      'media': <DiaryEntryMap>[],
      'images_loc': <String>[],
      'voice_memos_loc': <String>[],
      'mood': '',
      'deleted_at': null,
    };
  }

  // Produces a UTC ISO-8601 timestamp for database audit columns.
  String _timestamp() => DateTime.now().toUtc().toIso8601String();
}
