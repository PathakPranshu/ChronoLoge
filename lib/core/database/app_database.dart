import 'package:path/path.dart' as path;
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'database_constants.dart';
import 'database_key_provider.dart';

class AppDatabase {
  AppDatabase({DatabaseKeyProvider? keyProvider})
    : _keyProvider = keyProvider ?? DatabaseKeyProvider();

  final DatabaseKeyProvider _keyProvider;
  Future<Database>? _databaseFuture;

  Future<Database> get database => _databaseFuture ??= _open();

  Future<Database> _open() async {
    final databasePath = await getDatabasesPath();
    final fullPath = path.join(databasePath, DatabaseConstants.name);
    final password = await _keyProvider.getOrCreateKey(
      hasExistingDatabase: await databaseExists(fullPath),
    );

    return openDatabase(
      fullPath,
      password: password,
      version: DatabaseConstants.version,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
    );
  }

  Future<void> _createSchema(Database database, int version) async {
    await database.execute('''
      CREATE TABLE ${DiaryEntriesTable.name} (
        ${DiaryEntriesTable.date} TEXT PRIMARY KEY,
        ${DiaryEntriesTable.title} TEXT NOT NULL DEFAULT '',
        ${DiaryEntriesTable.textData} TEXT NOT NULL DEFAULT '',
        ${DiaryEntriesTable.mood} TEXT NOT NULL DEFAULT '',
        ${DiaryEntriesTable.createdAt} TEXT NOT NULL,
        ${DiaryEntriesTable.updatedAt} TEXT NOT NULL,
        ${DiaryEntriesTable.deletedAt} TEXT
      )
    ''');

    await database.execute('''
      CREATE TABLE ${DiaryImagesTable.name} (
        ${DiaryImagesTable.id} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${DiaryImagesTable.entryDate} TEXT NOT NULL,
        ${DiaryImagesTable.imageLocation} TEXT NOT NULL,
        ${DiaryImagesTable.sortOrder} INTEGER NOT NULL DEFAULT 0,
        ${DiaryImagesTable.deletedAt} TEXT,
        FOREIGN KEY (${DiaryImagesTable.entryDate})
          REFERENCES ${DiaryEntriesTable.name} (${DiaryEntriesTable.date})
          ON DELETE CASCADE,
        UNIQUE (
          ${DiaryImagesTable.entryDate},
          ${DiaryImagesTable.imageLocation}
        )
      )
    ''');

    await database.execute('''
      CREATE INDEX diary_images_entry_date_idx
      ON ${DiaryImagesTable.name} (${DiaryImagesTable.entryDate})
    ''');

    await database.execute('''
      CREATE TABLE ${UserTable.name} (
        ${UserTable.userId} TEXT PRIMARY KEY,
        ${UserTable.nameCol} TEXT NOT NULL,
        ${UserTable.email} TEXT NOT NULL
      )
    ''');

    await _createSettingsTable(database);
    await _createDraftsTable(database);
  }

  Future<void> _upgradeSchema(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await _createSettingsTable(database);
    }
    if (oldVersion < 3) {
      await database.execute('''
       ALTER TABLE ${DiaryEntriesTable.name}
       ADD COLUMN ${DiaryEntriesTable.deletedAt} TEXT
  ''');

      await _createDraftsTable(database);
    }

    if (oldVersion < 4) {
      await database.execute('''
        ALTER TABLE ${DiaryImagesTable.name}
        ADD COLUMN ${DiaryImagesTable.deletedAt} TEXT
      ''');
    }
  }

  Future<void> _createSettingsTable(Database database) async {
    await database.execute('''
      CREATE TABLE ${SettingsTable.name} (
        ${SettingsTable.setting} TEXT PRIMARY KEY,
        ${SettingsTable.value} TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createDraftsTable(Database database) async {
    await database.execute('''
      CREATE TABLE ${DiaryDraftsTable.name} (
        ${DiaryDraftsTable.date} TEXT PRIMARY KEY,
        ${DiaryDraftsTable.title} TEXT NOT NULL DEFAULT '',
        ${DiaryDraftsTable.textData} TEXT NOT NULL DEFAULT '',
        ${DiaryDraftsTable.mood} TEXT NOT NULL DEFAULT '',
        ${DiaryDraftsTable.imagesData} TEXT NOT NULL DEFAULT '[]',
        ${DiaryDraftsTable.status} TEXT NOT NULL
          CHECK (
            ${DiaryDraftsTable.status} IN (
              '${DiaryDraftsTable.unfinished}',
              '${DiaryDraftsTable.unsaved}'
            )
          ),
        ${DiaryDraftsTable.failureReason} TEXT,
        ${DiaryDraftsTable.createdAt} TEXT NOT NULL,
        ${DiaryDraftsTable.updatedAt} TEXT NOT NULL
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

  // Wipes all sensitive user data from the local database during sign-out
  /* Future<void> clearAllData() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(DiaryImagesTable.name);
      await txn.delete(DiaryEntriesTable.name);
      await txn.delete(SettingsTable.name);
      await txn.delete(UserTable.name);
    });
  } */
}
