import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'account_storage.dart';
import 'database_constants.dart';
import 'database_owner.dart';
import 'database_key_provider.dart';

/// Opens one account's encrypted SQLite diary.
///
/// This file only creates tables and handles schema versions. Feature-specific
/// queries live in DiaryDatabase, TrackingDatabase, and SettingsDatabase.
class AppDatabase {
  AppDatabase(
    this.account, {
    DatabaseKeyProvider? keyProvider,
    this.singleInstance = true,
  }) : _keyProvider =
           keyProvider ?? DatabaseKeyProvider(account.databaseKeyName);

  final AccountStorage account;
  final DatabaseKeyProvider _keyProvider;

  /// False for the background worker's own short-lived connection.
  final bool singleInstance;
  Future<Database>? _databaseFuture;

  Future<Database> get database {
    final pending = _databaseFuture;
    if (pending != null) return pending;

    late final Future<Database> opening;
    opening = _open().onError((Object error, StackTrace stackTrace) {
      if (identical(_databaseFuture, opening)) _databaseFuture = null;
      Error.throwWithStackTrace(error, stackTrace);
    });
    return _databaseFuture = opening;
  }

  Future<String> get filePath => account.databasePath;

  Future<Database> _open() async {
    // The background worker opens the diary of whoever last used the app.
    if (singleInstance) {
      await waitForWorker();
      await AccountStorage.setActive(account.userId);
    }
    final fullPath = await filePath;
    final password = await _keyProvider.getOrCreateKey(
      hasExistingDatabase: await databaseExists(fullPath),
    );

    return openDatabase(
      fullPath,
      password: password,
      version: DatabaseConstants.version,
      singleInstance: singleInstance,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
    );
  }

  // Creates a short-lived, closed copy that is safe to upload.
  Future<File> createBackupSnapshot() async {
    await database;
    await close();
    final source = File(await filePath);
    final temporaryDirectory = await getTemporaryDirectory();
    final snapshot = File(
      path.join(
        temporaryDirectory.path,
        'chronologe_backup_${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );
    try {
      if (!await source.exists()) {
        throw StateError('The diary database could not be found.');
      }
      await source.copy(snapshot.path);
      return snapshot;
    } catch (_) {
      if (await snapshot.exists()) await snapshot.delete();
      rethrow;
    } finally {
      await database;
    }
  }

  // Returns the database key for the signed-in user's cloud backup.
  Future<String> exportEncryptionKey() => _keyProvider.exportKey();

  // Replaces the local database and rewrites old media paths atomically.
  Future<void> restoreBackup({
    required File backupFile,
    required String databaseKey,
    required Map<String, String> mediaPaths,
  }) async {
    final destinationPath = await filePath;
    final destination = File(destinationPath);
    final temporaryDirectory = await getTemporaryDirectory();
    final rollback = File(
      path.join(
        temporaryDirectory.path,
        'chronologe_before_restore_${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );
    final oldKey = await _keyProvider.exportKey();

    await close();
    if (await destination.exists()) await destination.copy(rollback.path);

    try {
      await _keyProvider.importKey(databaseKey);
      await backupFile.copy(destinationPath);
      final restoredDatabase = await database;
      await restoredDatabase.transaction((transaction) async {
        for (final entry in mediaPaths.entries) {
          await transaction.update(
            DiaryMediaTable.name,
            {DiaryMediaTable.mediaLocation: entry.value},
            where: '${DiaryMediaTable.mediaLocation} = ?',
            whereArgs: [entry.key],
          );
        }
      });
    } catch (_) {
      await close();
      await _keyProvider.importKey(oldKey);
      if (await rollback.exists()) await rollback.copy(destinationPath);
      await database;
      rethrow;
    } finally {
      if (await rollback.exists()) await rollback.delete();
    }
  }

  Future<void> _createSchema(Database database, int version) async {
    await database.execute('''
      CREATE TABLE ${DiaryEntriesTable.name} (
        ${DiaryEntriesTable.date} TEXT PRIMARY KEY,
        ${DiaryEntriesTable.title} TEXT NOT NULL DEFAULT '',
        ${DiaryEntriesTable.textData} TEXT NOT NULL DEFAULT '',
        ${DiaryEntriesTable.richText} TEXT,
        ${DiaryEntriesTable.mood} TEXT NOT NULL DEFAULT '',
        ${DiaryEntriesTable.createdAt} TEXT NOT NULL,
        ${DiaryEntriesTable.updatedAt} TEXT NOT NULL,
        ${DiaryEntriesTable.deletedAt} TEXT,
        ${DiaryEntriesTable.summaryClaimedAt} TEXT,
        ${DiaryEntriesTable.summaryGeneratedAt} TEXT
      )
    ''');

    await database.execute('''
      CREATE INDEX diary_entries_deleted_at_idx
      ON ${DiaryEntriesTable.name} (${DiaryEntriesTable.deletedAt})
    ''');

    await _createSettingsTable(database);
    await _createTrackingCoreTables(database);
    await _createTimelineItemsTable(database);
    await _createDiaryMediaTable(database);
    await _createMemoryPromptsTable(database);
    await _seedTrackingSettings(database);
  }

  Future<void> _upgradeSchema(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 10) {
      await _addMissingTextColumns(database, DiaryEntriesTable.name, [
        DiaryEntriesTable.deletedAt,
      ]);
      await database.execute('''
        CREATE INDEX IF NOT EXISTS diary_entries_deleted_at_idx
        ON ${DiaryEntriesTable.name} (${DiaryEntriesTable.deletedAt})
      ''');
    }
    if (oldVersion < 11) {
      await _addMissingTextColumns(database, DiaryEntriesTable.name, [
        DiaryEntriesTable.summaryClaimedAt,
        DiaryEntriesTable.summaryGeneratedAt,
      ]);
    }
    if (oldVersion < 14) {
      await _addMissingTextColumns(database, LocationSnapshotsTable.name, [
        LocationSnapshotsTable.neighbourhood,
      ]);
    }
    if (oldVersion < 15) {
      await _addMissingColumns(database, LocationSnapshotsTable.name, {
        LocationSnapshotsTable.accuracyMetres: 'REAL',
        LocationSnapshotsTable.googlePlaceId: 'TEXT',
      });
    }
    if (oldVersion < 16) {
      await _addMissingTextColumns(database, DiaryEntriesTable.name, [
        DiaryEntriesTable.richText,
      ]);
    }
    if (oldVersion < 17) {
      await _addMissingTextColumns(database, DiaryTimelineItemsTable.name, [
        DiaryTimelineItemsTable.userNote,
      ]);
    }
    if (oldVersion < 18) {
      await _addMissingTextColumns(database, PlacesTable.name, [
        PlacesTable.address,
      ]);
    }
    if (oldVersion < 19) {
      // A stay's name moved from each visit to its place.
      await _addMissingTextColumns(database, PlacesTable.name, [
        PlacesTable.neighbourhood,
      ]);
      final visitColumns = await database.rawQuery('PRAGMA table_info(visits)');
      if (visitColumns.any((column) => column['name'] == 'neighbourhood')) {
        await database.execute('''
          UPDATE places SET neighbourhood = (
            SELECT neighbourhood FROM visits
            WHERE visits.place_id = places.id AND neighbourhood IS NOT NULL
            ORDER BY arrived_at DESC LIMIT 1
          ) WHERE is_user_named = 0
        ''');
      }
    }
  }

  Future<void> _addMissingTextColumns(
    Database database,
    String table,
    List<String> columns,
  ) => _addMissingColumns(database, table, {
    for (final column in columns) column: 'TEXT',
  });

  // Some earlier builds already have these columns at a lower schema version,
  // so every migration checks before adding a column.
  Future<void> _addMissingColumns(
    Database database,
    String table,
    Map<String, String> columnTypes,
  ) async {
    final existing = await database.rawQuery('PRAGMA table_info($table)');
    final names = existing.map((column) => column['name']).toSet();
    for (final entry in columnTypes.entries) {
      if (!names.contains(entry.key)) {
        await database.execute(
          'ALTER TABLE $table ADD COLUMN ${entry.key} ${entry.value}',
        );
      }
    }
  }

  Future<void> _createDiaryMediaTable(Database database) async {
    await database.execute('''
      CREATE TABLE ${DiaryMediaTable.name} (
        ${DiaryMediaTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${DiaryMediaTable.entryDate} TEXT NOT NULL,
        ${DiaryMediaTable.timelineItemId} INTEGER,
        ${DiaryMediaTable.mediaLocation} TEXT NOT NULL,
        ${DiaryMediaTable.mediaType} TEXT NOT NULL,
        ${DiaryMediaTable.sortOrder} INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (${DiaryMediaTable.entryDate})
          REFERENCES ${DiaryEntriesTable.name} (${DiaryEntriesTable.date})
          ON DELETE CASCADE,
        FOREIGN KEY (
          ${DiaryMediaTable.timelineItemId},
          ${DiaryMediaTable.entryDate}
        ) REFERENCES ${DiaryTimelineItemsTable.name} (
          ${DiaryTimelineItemsTable.id},
          ${DiaryTimelineItemsTable.entryDate}
        )
          ON DELETE CASCADE
      )
    ''');

    await database.execute('''
      CREATE INDEX diary_media_owner_type_order_idx
      ON ${DiaryMediaTable.name} (
        ${DiaryMediaTable.entryDate},
        ${DiaryMediaTable.timelineItemId},
        ${DiaryMediaTable.mediaType},
        ${DiaryMediaTable.sortOrder}
      )
    ''');

    await database.execute('''
      CREATE UNIQUE INDEX diary_media_entry_location_type_idx
      ON ${DiaryMediaTable.name} (
        ${DiaryMediaTable.entryDate},
        ${DiaryMediaTable.mediaLocation},
        ${DiaryMediaTable.mediaType}
      )
      WHERE ${DiaryMediaTable.timelineItemId} IS NULL
    ''');

    await database.execute('''
      CREATE UNIQUE INDEX diary_media_timeline_location_type_idx
      ON ${DiaryMediaTable.name} (
        ${DiaryMediaTable.timelineItemId},
        ${DiaryMediaTable.mediaLocation},
        ${DiaryMediaTable.mediaType}
      )
      WHERE ${DiaryMediaTable.timelineItemId} IS NOT NULL
    ''');
  }

  Future<void> _createTimelineItemsTable(Database database) async {
    await database.execute('''
      CREATE TABLE ${DiaryTimelineItemsTable.name} (
        ${DiaryTimelineItemsTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${DiaryTimelineItemsTable.entryDate} TEXT NOT NULL,
        ${DiaryTimelineItemsTable.occurredAt} TEXT NOT NULL,
        ${DiaryTimelineItemsTable.textData} TEXT NOT NULL DEFAULT '',
        ${DiaryTimelineItemsTable.userNote} TEXT,
        ${DiaryTimelineItemsTable.mood} TEXT NOT NULL DEFAULT '',
        ${DiaryTimelineItemsTable.source} TEXT NOT NULL DEFAULT 'snippet',
        ${DiaryTimelineItemsTable.eventType} TEXT NOT NULL DEFAULT 'note',
        ${DiaryTimelineItemsTable.locationSnapshotId} INTEGER,
        ${DiaryTimelineItemsTable.placeId} INTEGER,
        ${DiaryTimelineItemsTable.visitId} INTEGER,
        ${DiaryTimelineItemsTable.tripId} INTEGER,
        ${DiaryTimelineItemsTable.weatherSnapshotId} INTEGER,
        ${DiaryTimelineItemsTable.confidence} REAL NOT NULL DEFAULT 1.0,
        FOREIGN KEY (${DiaryTimelineItemsTable.entryDate})
          REFERENCES ${DiaryEntriesTable.name} (${DiaryEntriesTable.date})
          ON DELETE CASCADE,
        FOREIGN KEY (${DiaryTimelineItemsTable.locationSnapshotId})
          REFERENCES ${LocationSnapshotsTable.name} (${LocationSnapshotsTable.id})
          ON DELETE SET NULL,
        FOREIGN KEY (${DiaryTimelineItemsTable.placeId})
          REFERENCES ${PlacesTable.name} (${PlacesTable.id})
          ON DELETE SET NULL,
        FOREIGN KEY (${DiaryTimelineItemsTable.visitId})
          REFERENCES ${VisitsTable.name} (${VisitsTable.id})
          ON DELETE SET NULL,
        FOREIGN KEY (${DiaryTimelineItemsTable.tripId})
          REFERENCES ${TripsTable.name} (${TripsTable.id})
          ON DELETE SET NULL,
        FOREIGN KEY (${DiaryTimelineItemsTable.weatherSnapshotId})
          REFERENCES ${WeatherSnapshotsTable.name} (${WeatherSnapshotsTable.id})
          ON DELETE SET NULL,
        UNIQUE (
          ${DiaryTimelineItemsTable.id},
          ${DiaryTimelineItemsTable.entryDate}
        )
      )
    ''');

    await database.execute('''
      CREATE INDEX diary_timeline_items_date_time_idx
      ON ${DiaryTimelineItemsTable.name} (
        ${DiaryTimelineItemsTable.entryDate},
        ${DiaryTimelineItemsTable.occurredAt}
      )
    ''');
  }

  Future<void> _createTrackingCoreTables(Database database) async {
    await database.execute('''
      CREATE TABLE ${LocationSamplesTable.name} (
        ${LocationSamplesTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${LocationSamplesTable.recordedAt} TEXT NOT NULL,
        ${LocationSamplesTable.latitude} REAL NOT NULL,
        ${LocationSamplesTable.longitude} REAL NOT NULL,
        ${LocationSamplesTable.accuracyMetres} REAL NOT NULL,
        ${LocationSamplesTable.speedMetresSecond} REAL NOT NULL DEFAULT 0
      )
    ''');

    await database.execute('''
      CREATE INDEX location_samples_recorded_at_idx
      ON ${LocationSamplesTable.name} (${LocationSamplesTable.recordedAt})
    ''');

    await database.execute('''
      CREATE TABLE ${LocationSnapshotsTable.name} (
        ${LocationSnapshotsTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${LocationSnapshotsTable.recordedAt} TEXT NOT NULL,
        ${LocationSnapshotsTable.latitude} REAL NOT NULL,
        ${LocationSnapshotsTable.longitude} REAL NOT NULL,
        ${LocationSnapshotsTable.locationLabel} TEXT NOT NULL DEFAULT '',
        ${LocationSnapshotsTable.neighbourhood} TEXT,
        ${LocationSnapshotsTable.accuracyMetres} REAL,
        ${LocationSnapshotsTable.googlePlaceId} TEXT
      )
    ''');

    await database.execute('''
      CREATE INDEX location_snapshots_recorded_at_idx
      ON ${LocationSnapshotsTable.name} (${LocationSnapshotsTable.recordedAt})
    ''');

    await database.execute('''
      CREATE TABLE ${PlacesTable.name} (
        ${PlacesTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${PlacesTable.nameColumn} TEXT NOT NULL DEFAULT '',
        ${PlacesTable.latitude} REAL NOT NULL,
        ${PlacesTable.longitude} REAL NOT NULL,
        ${PlacesTable.radiusMetres} REAL NOT NULL DEFAULT 100,
        ${PlacesTable.category} TEXT NOT NULL DEFAULT 'unknown',
        ${PlacesTable.isUserNamed} INTEGER NOT NULL DEFAULT 0,
        ${PlacesTable.firstVisitedAt} TEXT NOT NULL,
        ${PlacesTable.lastVisitedAt} TEXT NOT NULL,
        ${PlacesTable.visitCount} INTEGER NOT NULL DEFAULT 0,
        ${PlacesTable.isConfirmed} INTEGER NOT NULL DEFAULT 0,
        ${PlacesTable.isIgnored} INTEGER NOT NULL DEFAULT 0,
        ${PlacesTable.address} TEXT,
        ${PlacesTable.neighbourhood} TEXT
      )
    ''');

    await database.execute('''
      CREATE INDEX places_location_idx
      ON ${PlacesTable.name} (
        ${PlacesTable.latitude},
        ${PlacesTable.longitude}
      )
    ''');

    await database.execute('''
      CREATE TABLE ${VisitsTable.name} (
        ${VisitsTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${VisitsTable.placeId} INTEGER,
        ${VisitsTable.arrivedAt} TEXT NOT NULL,
        ${VisitsTable.departedAt} TEXT,
        ${VisitsTable.latitude} REAL NOT NULL,
        ${VisitsTable.longitude} REAL NOT NULL,
        ${VisitsTable.confidence} REAL NOT NULL DEFAULT 0,
        ${VisitsTable.isFirstVisit} INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (${VisitsTable.placeId})
          REFERENCES ${PlacesTable.name} (${PlacesTable.id})
          ON DELETE SET NULL
      )
    ''');

    await database.execute('''
      CREATE INDEX visits_arrived_at_idx
      ON ${VisitsTable.name} (${VisitsTable.arrivedAt})
    ''');

    await database.execute('''
      CREATE TABLE ${TripsTable.name} (
        ${TripsTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${TripsTable.startedAt} TEXT NOT NULL,
        ${TripsTable.endedAt} TEXT,
        ${TripsTable.startVisitId} INTEGER,
        ${TripsTable.endVisitId} INTEGER,
        ${TripsTable.transportMode} TEXT NOT NULL DEFAULT 'unknown',
        ${TripsTable.distanceMetres} REAL NOT NULL DEFAULT 0,
        ${TripsTable.confidence} REAL NOT NULL DEFAULT 0,
        FOREIGN KEY (${TripsTable.startVisitId})
          REFERENCES ${VisitsTable.name} (${VisitsTable.id})
          ON DELETE SET NULL,
        FOREIGN KEY (${TripsTable.endVisitId})
          REFERENCES ${VisitsTable.name} (${VisitsTable.id})
          ON DELETE SET NULL
      )
    ''');

    await database.execute('''
      CREATE INDEX trips_started_at_idx
      ON ${TripsTable.name} (${TripsTable.startedAt})
    ''');

    await database.execute('''
      CREATE TABLE ${WeatherSnapshotsTable.name} (
        ${WeatherSnapshotsTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${WeatherSnapshotsTable.observedAt} TEXT NOT NULL,
        ${WeatherSnapshotsTable.retrievedAt} TEXT NOT NULL,
        ${WeatherSnapshotsTable.latitude} REAL NOT NULL,
        ${WeatherSnapshotsTable.longitude} REAL NOT NULL,
        ${WeatherSnapshotsTable.temperatureCelsius} REAL NOT NULL,
        ${WeatherSnapshotsTable.apparentTemperatureCelsius} REAL NOT NULL,
        ${WeatherSnapshotsTable.precipitationMm} REAL NOT NULL DEFAULT 0,
        ${WeatherSnapshotsTable.cloudCoverPercent} REAL NOT NULL DEFAULT 0,
        ${WeatherSnapshotsTable.windSpeedKph} REAL NOT NULL DEFAULT 0,
        ${WeatherSnapshotsTable.weatherCode} INTEGER NOT NULL,
        ${WeatherSnapshotsTable.weatherLabel} TEXT NOT NULL DEFAULT '',
        ${WeatherSnapshotsTable.provider} TEXT NOT NULL DEFAULT 'open_meteo',
        ${WeatherSnapshotsTable.isHistorical} INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await database.execute('''
      CREATE INDEX weather_snapshots_time_location_idx
      ON ${WeatherSnapshotsTable.name} (
        ${WeatherSnapshotsTable.observedAt},
        ${WeatherSnapshotsTable.latitude},
        ${WeatherSnapshotsTable.longitude}
      )
    ''');
  }

  Future<void> _createMemoryPromptsTable(Database database) async {
    await database.execute('''
      CREATE TABLE ${MemoryPromptsTable.name} (
        ${MemoryPromptsTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${MemoryPromptsTable.visitId} INTEGER NOT NULL,
        ${MemoryPromptsTable.timelineItemId} INTEGER,
        ${MemoryPromptsTable.promptType} TEXT NOT NULL DEFAULT 'photo',
        ${MemoryPromptsTable.createdAt} TEXT NOT NULL,
        ${MemoryPromptsTable.shownAt} TEXT,
        ${MemoryPromptsTable.respondedAt} TEXT,
        ${MemoryPromptsTable.status} TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (${MemoryPromptsTable.visitId})
          REFERENCES ${VisitsTable.name} (${VisitsTable.id})
          ON DELETE CASCADE,
        FOREIGN KEY (${MemoryPromptsTable.timelineItemId})
          REFERENCES ${DiaryTimelineItemsTable.name} (${DiaryTimelineItemsTable.id})
          ON DELETE SET NULL,
        UNIQUE (
          ${MemoryPromptsTable.visitId},
          ${MemoryPromptsTable.promptType}
        )
      )
    ''');

    await database.execute('''
      CREATE INDEX memory_prompts_status_idx
      ON ${MemoryPromptsTable.name} (${MemoryPromptsTable.status})
    ''');
  }

  Future<void> _seedTrackingSettings(Database database) async {
    await database.insert(SettingsTable.name, {
      SettingsTable.setting: DiarySettingsKeys.automaticTracking,
      SettingsTable.value: 'true',
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> _createSettingsTable(Database database) async {
    await database.execute('''
      CREATE TABLE ${SettingsTable.name} (
        ${SettingsTable.setting} TEXT PRIMARY KEY,
        ${SettingsTable.value} TEXT NOT NULL
      )
    ''');
  }

  Future<void> close() async {
    final databaseFuture = _databaseFuture;
    _databaseFuture = null;
    if (databaseFuture != null) {
      await (await databaseFuture).close();
    }
  }
}
