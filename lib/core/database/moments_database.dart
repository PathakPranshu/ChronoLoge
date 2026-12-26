import 'app_database.dart';
import 'database_constants.dart';

typedef MomentRow = Map<String, Object?>;

class MomentsDatabase {
  const MomentsDatabase(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<int> insertMoment({
    required String entryDate,
    String? mood,
    String? note,
    int? locationId,
    DateTime? capturedAt,
  }) async {
    final db = await _appDatabase.database;
    return db.insert(DiaryMomentsTable.name, {
      DiaryMomentsTable.entryDate: entryDate,
      DiaryMomentsTable.mood: mood,
      DiaryMomentsTable.note: note,
      DiaryMomentsTable.locationId: locationId,
      DiaryMomentsTable.capturedAt:
          (capturedAt ?? DateTime.now()).toUtc().toIso8601String(),
    });
  }

  Future<int> addMomentMedia({
    required int momentId,
    required String entryDate,
    required String mediaType,
    required String filePath,
    int? durationMs,
    String? transcriptLanguage,
    String? waveformData,
  }) async {
    final db = await _appDatabase.database;
    return db.insert(DiaryMomentMediaTable.name, {
      DiaryMomentMediaTable.momentId: momentId,
      DiaryMomentMediaTable.entryDate: entryDate,
      DiaryMomentMediaTable.mediaType: mediaType,
      DiaryMomentMediaTable.filePath: filePath,
      DiaryMomentMediaTable.durationMs: durationMs,
      DiaryMomentMediaTable.transcriptLanguage: transcriptLanguage,
      DiaryMomentMediaTable.waveformData: waveformData,
      DiaryMomentMediaTable.createdAt: _timestamp(),
    });
  }

  Future<List<MomentRow>> getMomentsForDate(String entryDate) async {
    final db = await _appDatabase.database;
    return db.query(
      DiaryMomentsTable.name,
      where:
          '${DiaryMomentsTable.entryDate} = ? AND '
          '${DiaryMomentsTable.deletedAt} IS NULL',
      whereArgs: [entryDate],
      orderBy: '${DiaryMomentsTable.capturedAt} ASC',
    );
  }

  /// Active media rows whose parent moment is also active.
  Future<List<MomentRow>> getActiveMediaForDate(String entryDate) async {
    final db = await _appDatabase.database;
    return db.rawQuery(
      '''
      SELECT media.*
      FROM ${DiaryMomentMediaTable.name} AS media
      INNER JOIN ${DiaryMomentsTable.name} AS moments
        ON moments.${DiaryMomentsTable.id} = media.${DiaryMomentMediaTable.momentId}
      WHERE media.${DiaryMomentMediaTable.entryDate} = ?
        AND media.${DiaryMomentMediaTable.deletedAt} IS NULL
        AND moments.${DiaryMomentsTable.deletedAt} IS NULL
      ORDER BY media.${DiaryMomentMediaTable.createdAt} ASC
      ''',
      [entryDate],
    );
  }

  Future<void> softDeleteMoment(int momentId) async {
    final db = await _appDatabase.database;
    await db.update(
      DiaryMomentsTable.name,
      {DiaryMomentsTable.deletedAt: _timestamp()},
      where:
          '${DiaryMomentsTable.id} = ? AND '
          '${DiaryMomentsTable.deletedAt} IS NULL',
      whereArgs: [momentId],
    );
  }

  Future<void> restoreMoment(int momentId) async {
    final db = await _appDatabase.database;
    await db.update(
      DiaryMomentsTable.name,
      {DiaryMomentsTable.deletedAt: null},
      where:
          '${DiaryMomentsTable.id} = ? AND '
          '${DiaryMomentsTable.deletedAt} IS NOT NULL',
      whereArgs: [momentId],
    );
  }

  Future<void> softDeleteMomentMedia(int mediaId) async {
    final db = await _appDatabase.database;
    await db.update(
      DiaryMomentMediaTable.name,
      {DiaryMomentMediaTable.deletedAt: _timestamp()},
      where:
          '${DiaryMomentMediaTable.id} = ? AND '
          '${DiaryMomentMediaTable.deletedAt} IS NULL',
      whereArgs: [mediaId],
    );
  }

  Future<void> restoreMomentMedia(int mediaId) async {
    final db = await _appDatabase.database;
    await db.update(
      DiaryMomentMediaTable.name,
      {DiaryMomentMediaTable.deletedAt: null},
      where:
          '${DiaryMomentMediaTable.id} = ? AND '
          '${DiaryMomentMediaTable.deletedAt} IS NOT NULL',
      whereArgs: [mediaId],
    );
  }

  Future<void> updateMomentMediaTranscriptLanguage(
    int mediaId,
    String language,
  ) async {
    final db = await _appDatabase.database;
    await db.update(
      DiaryMomentMediaTable.name,
      {DiaryMomentMediaTable.transcriptLanguage: language},
      where: '${DiaryMomentMediaTable.id} = ?',
      whereArgs: [mediaId],
    );
  }

  Future<List<MomentRow>> getTrashedMoments() async {
    final db = await _appDatabase.database;
    return db.query(
      DiaryMomentsTable.name,
      where: '${DiaryMomentsTable.deletedAt} IS NOT NULL',
      orderBy: '${DiaryMomentsTable.deletedAt} DESC',
    );
  }

  Future<int> permanentlyDeleteExpiredMoments({int retentionDays = 30}) async {
    final db = await _appDatabase.database;
    final cutoff = DateTime.now()
        .toUtc()
        .subtract(Duration(days: retentionDays))
        .toIso8601String();
    return db.delete(
      DiaryMomentsTable.name,
      where:
          '${DiaryMomentsTable.deletedAt} IS NOT NULL AND '
          '${DiaryMomentsTable.deletedAt} < ?',
      whereArgs: [cutoff],
    );
  }

  String _timestamp() => DateTime.now().toUtc().toIso8601String();
}