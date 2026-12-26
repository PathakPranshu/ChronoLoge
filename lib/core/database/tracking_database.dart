import 'app_database.dart';
import 'database_constants.dart';

typedef TrackingRow = Map<String, Object?>;

class TrackingDatabase {
  const TrackingDatabase(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<int> insertLocation({
    required String entryDate,
    required String placeName,
    String areaName = '',
    required double latitude,
    required double longitude,
    double? accuracyM,
    String? googlePlaceId,
    required DateTime arrivedAt,
    DateTime? departedAt,
    bool isConfirmed = false,
  }) async {
    final db = await _appDatabase.database;
    return db.insert(DiaryLocationsTable.name, {
      DiaryLocationsTable.entryDate: entryDate,
      DiaryLocationsTable.placeName: placeName,
      DiaryLocationsTable.areaName: areaName,
      DiaryLocationsTable.latitude: latitude,
      DiaryLocationsTable.longitude: longitude,
      DiaryLocationsTable.accuracyM: accuracyM,
      DiaryLocationsTable.googlePlaceId: googlePlaceId,
      DiaryLocationsTable.arrivedAt: arrivedAt.toUtc().toIso8601String(),
      DiaryLocationsTable.departedAt: departedAt?.toUtc().toIso8601String(),
      DiaryLocationsTable.isConfirmed: isConfirmed ? 1 : 0,
    });
  }

  Future<List<TrackingRow>> getLocationsForDate(String entryDate) async {
    final db = await _appDatabase.database;
    return db.query(
      DiaryLocationsTable.name,
      where:
          '${DiaryLocationsTable.entryDate} = ? AND '
          '${DiaryLocationsTable.deletedAt} IS NULL',
      whereArgs: [entryDate],
      orderBy: '${DiaryLocationsTable.arrivedAt} ASC',
    );
  }

  Future<void> updateLocationName({
    required int locationId,
    required String placeName,
    String? googlePlaceId,
    bool markConfirmed = false,
  }) async {
    final db = await _appDatabase.database;
    await db.update(
      DiaryLocationsTable.name,
      {
        DiaryLocationsTable.placeName: placeName,
        DiaryLocationsTable.googlePlaceId: ?googlePlaceId,
        if (markConfirmed) DiaryLocationsTable.isConfirmed: 1,
      },
      where: '${DiaryLocationsTable.id} = ?',
      whereArgs: [locationId],
    );
  }

  /// Soft-deletes a tracked location and cascades soft-delete to its linked
  /// weather snapshots.
  Future<void> softDeleteLocation(int locationId) async {
    final db = await _appDatabase.database;
    final now = _timestamp();

    await db.transaction((txn) async {
      await txn.update(
        DiaryLocationsTable.name,
        {DiaryLocationsTable.deletedAt: now},
        where: '${DiaryLocationsTable.id} = ?',
        whereArgs: [locationId],
      );
      await txn.update(
        WeatherSnapshotsTable.name,
        {WeatherSnapshotsTable.deletedAt: now},
        where: '${WeatherSnapshotsTable.locationId} = ?',
        whereArgs: [locationId],
      );
    });
  }

  /// Restores a soft-deleted location and its linked weather snapshots.
  Future<void> restoreLocation(int locationId) async {
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      await txn.update(
        DiaryLocationsTable.name,
        {DiaryLocationsTable.deletedAt: null},
        where: '${DiaryLocationsTable.id} = ?',
        whereArgs: [locationId],
      );
      await txn.update(
        WeatherSnapshotsTable.name,
        {WeatherSnapshotsTable.deletedAt: null},
        where: '${WeatherSnapshotsTable.locationId} = ?',
        whereArgs: [locationId],
      );
    });
  }

  Future<List<TrackingRow>> getTrashedLocations() async {
    final db = await _appDatabase.database;
    return db.query(
      DiaryLocationsTable.name,
      where: '${DiaryLocationsTable.deletedAt} IS NOT NULL',
      orderBy: '${DiaryLocationsTable.deletedAt} DESC',
    );
  }

  Future<void> permanentlyDeleteLocation(int locationId) async {
    final db = await _appDatabase.database;
    await db.delete(
      DiaryLocationsTable.name,
      where:
          '${DiaryLocationsTable.id} = ? AND '
          '${DiaryLocationsTable.deletedAt} IS NOT NULL',
      whereArgs: [locationId],
    );
  }

  Future<int> permanentlyDeleteExpiredLocations({
    int retentionDays = 30,
  }) async {
    final db = await _appDatabase.database;
    final cutoff = DateTime.now()
        .toUtc()
        .subtract(Duration(days: retentionDays))
        .toIso8601String();
    return db.delete(
      DiaryLocationsTable.name,
      where:
          '${DiaryLocationsTable.deletedAt} IS NOT NULL AND '
          '${DiaryLocationsTable.deletedAt} < ?',
      whereArgs: [cutoff],
    );
  }

  Future<int> insertWeatherSnapshot({
    required String entryDate,
    int? locationId,
    required DateTime observedAt,
    required double temperatureC,
    required int weatherCode,
    required String weatherLabel,
  }) async {
    final db = await _appDatabase.database;
    return db.insert(WeatherSnapshotsTable.name, {
      WeatherSnapshotsTable.entryDate: entryDate,
      WeatherSnapshotsTable.locationId: locationId,
      WeatherSnapshotsTable.observedAt: observedAt.toUtc().toIso8601String(),
      WeatherSnapshotsTable.temperatureC: temperatureC,
      WeatherSnapshotsTable.weatherCode: weatherCode,
      WeatherSnapshotsTable.weatherLabel: weatherLabel,
    });
  }

  Future<List<TrackingRow>> getWeatherForDate(String entryDate) async {
    final db = await _appDatabase.database;
    return db.query(
      WeatherSnapshotsTable.name,
      where:
          '${WeatherSnapshotsTable.entryDate} = ? AND '
          '${WeatherSnapshotsTable.deletedAt} IS NULL',
      whereArgs: [entryDate],
      orderBy: '${WeatherSnapshotsTable.observedAt} ASC',
    );
  }

  Future<int> insertLocationSample({
    required DateTime recordedAt,
    required double latitude,
    required double longitude,
    double? accuracyM,
    double? speedMps,
  }) async {
    final db = await _appDatabase.database;
    return db.insert(LocationSamplesTable.name, {
      LocationSamplesTable.recordedAt: recordedAt.toUtc().toIso8601String(),
      LocationSamplesTable.latitude: latitude,
      LocationSamplesTable.longitude: longitude,
      LocationSamplesTable.accuracyM: accuracyM,
      LocationSamplesTable.speedMps: speedMps,
    });
  }

  /// Prunes raw GPS samples older than [retentionDays] (default 14 days).
  Future<int> pruneOldSamples({int retentionDays = 14}) async {
    final db = await _appDatabase.database;
    final cutoff = DateTime.now()
        .toUtc()
        .subtract(Duration(days: retentionDays))
        .toIso8601String();
    return db.delete(
      LocationSamplesTable.name,
      where: '${LocationSamplesTable.recordedAt} < ?',
      whereArgs: [cutoff],
    );
  }

  String _timestamp() => DateTime.now().toUtc().toIso8601String();
}