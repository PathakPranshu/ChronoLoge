import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/database/database_constants.dart';
import '../../../../core/database/diary_database.dart';
import '../../../../core/database/moments_database.dart';
import '../../../../core/database/tracking_database.dart';
import '../../../../core/services/media_encryption_service.dart';
import '../../data/models/diary_mood.dart';
import '../models/create_diary_models.dart';

enum EntryDateStatus { none, active, trashed }

class CreateDiaryRepository {
  const CreateDiaryRepository({
    required this._appDatabase,
    required this._diaryDatabase,
    required this._trackingDatabase,
    required this._momentsDatabase,
    required this._mediaEncryption,
  });

  final AppDatabase _appDatabase;
  final DiaryDatabase _diaryDatabase;
  final TrackingDatabase _trackingDatabase;
  final MomentsDatabase _momentsDatabase;
  final MediaEncryptionService _mediaEncryption;

  Future<CreateDiarySnapshot> loadDaySnapshot({
    required String date,
    required DiaryMood fallbackMood,
  }) async {
    final db = await _appDatabase.database;

    final draftRows = await db.query(
      DiaryDraftsTable.name,
      where: '${DiaryDraftsTable.date} = ?',
      whereArgs: [date],
      limit: 1,
    );
    final draft = draftRows.isNotEmpty ? draftRows.first : null;

    final personalNote = (draft?[DiaryDraftsTable.textData] as String?) ?? '';
    final draftMoodRaw = draft?[DiaryDraftsTable.mood] as String?;
    final resolvedMood = (draftMoodRaw != null && draftMoodRaw.isNotEmpty)
        ? DiaryMood.fromStorageKey(draftMoodRaw)
        : fallbackMood;
    final pendingDayPhotoPaths = _parsePendingPhotos(
      draft?[DiaryDraftsTable.imagesData] as String?,
    );

    final tags = await _diaryDatabase.getTagsForDate(date);
    final dayAudioRows = await _diaryDatabase.getAudioForDate(date);
    final locationRows = await _trackingDatabase.getLocationsForDate(date);
    final weatherRows = await _trackingDatabase.getWeatherForDate(date);
    final momentRows = await _momentsDatabase.getMomentsForDate(date);
    final momentMediaRows = await _momentsDatabase.getActiveMediaForDate(date);

    final locations = locationRows.map(_mapLocation).toList(growable: false);
    final weatherSnapshots = weatherRows
        .map(_mapWeather)
        .toList(growable: false);

    final mediaByMoment = <int, List<MomentMediaItem>>{};
    for (final row in momentMediaRows) {
      final item = _mapMomentMedia(row);
      mediaByMoment.putIfAbsent(item.momentId, () => []).add(item);
    }

    final moments = momentRows
        .map((row) {
          final id = row[DiaryMomentsTable.id]! as int;
          final rawMood = row[DiaryMomentsTable.mood] as String?;
          return DayMomentItem(
            id: id,
            entryDate: row[DiaryMomentsTable.entryDate]! as String,
            mood: (rawMood == null || rawMood.isEmpty)
                ? null
                : DiaryMood.fromStorageKey(rawMood),
            note: row[DiaryMomentsTable.note] as String?,
            locationId: row[DiaryMomentsTable.locationId] as int?,
            capturedAt: _parseLocal(row[DiaryMomentsTable.capturedAt]),
            media: mediaByMoment[id] ?? const [],
          );
        })
        .toList(growable: false);

    // Merge day-level pending photos with active moment photos.
    final photos = <DayPhotoItem>[
      for (final filePath in pendingDayPhotoPaths)
        DayPhotoItem(
          filePath: filePath,
          source: CreateDiaryMediaSource.dayInput,
        ),
      for (final moment in moments)
        for (final media in moment.photos)
          DayPhotoItem(
            filePath: media.filePath,
            source: CreateDiaryMediaSource.moment,
            momentId: moment.id,
            momentMediaId: media.id,
            capturedAt: moment.capturedAt,
          ),
    ];

    // Merge day-level voice memos with active Moment voice memos.
    final voiceMemos = <DayAudioItem>[
      for (final row in dayAudioRows)
        if (row[DiaryAudioTable.audioType] == DiaryAudioTable.typeVoiceMemo)
          DayAudioItem(
            id: row[DiaryAudioTable.id]! as int,
            filePath: row[DiaryAudioTable.filePath]! as String,
            source: CreateDiaryMediaSource.dayInput,
            createdAt: _parseLocal(row[DiaryAudioTable.createdAt]),
            durationMs: row[DiaryAudioTable.durationMs] as int?,
            transcript: row[DiaryAudioTable.transcript] as String?,
            transcriptLanguage:
                (row[DiaryAudioTable.transcriptLanguage] as String?) ?? 'en',
            waveform: _parseWaveform(row[DiaryAudioTable.waveformData]),
          ),
      for (final moment in moments)
        for (final media in moment.voiceMemos)
          DayAudioItem(
            id: media.id,
            filePath: media.filePath,
            source: CreateDiaryMediaSource.moment,
            createdAt: media.createdAt,
            durationMs: media.durationMs,
            transcript: media.transcript,
            transcriptLanguage: media.transcriptLanguage,
            momentId: moment.id,
            waveform: media.waveform
          ),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    return CreateDiarySnapshot(
      date: date,
      mood: resolvedMood,
      personalNote: personalNote,
      tags: tags,
      photos: photos,
      pendingDayPhotoPaths: pendingDayPhotoPaths,
      voiceMemos: voiceMemos,
      locations: locations,
      weatherSnapshots: weatherSnapshots,
      moments: moments,
    );
  }

  Future<void> saveDraftInputs({
    required String date,
    required DiaryMood mood,
    required String personalNote,
    required List<String> pendingDayPhotoPaths,
  }) async {
    final db = await _appDatabase.database;
    final now = DateTime.now().toUtc().toIso8601String();

    final existing = await db.query(
      DiaryDraftsTable.name,
      columns: [DiaryDraftsTable.createdAt, DiaryDraftsTable.title],
      where: '${DiaryDraftsTable.date} = ?',
      whereArgs: [date],
      limit: 1,
    );
    final createdAt = existing.isNotEmpty
        ? (existing.single[DiaryDraftsTable.createdAt] as String? ?? now)
        : now;
    final existingTitle = existing.isNotEmpty
        ? (existing.single[DiaryDraftsTable.title] as String? ?? '')
        : '';

    await db.insert(DiaryDraftsTable.name, {
      DiaryDraftsTable.date: date,
      DiaryDraftsTable.title: existingTitle,
      DiaryDraftsTable.textData: personalNote,
      DiaryDraftsTable.mood: mood.storageKey,
      DiaryDraftsTable.imagesData: jsonEncode(pendingDayPhotoPaths),
      DiaryDraftsTable.status: DiaryDraftsTable.unfinished,
      DiaryDraftsTable.failureReason: null,
      DiaryDraftsTable.createdAt: createdAt,
      DiaryDraftsTable.updatedAt: now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> setTags(String date, List<String> tags) {
    return _diaryDatabase.setTagsForDate(date, tags);
  }

  Future<int> addDayVoiceMemo({
    required String date,
    required String encryptedPath,
    required int durationMs,
    String transcriptLanguage = 'en',
    List<double> waveform = const [],
  }) {
    return _diaryDatabase.addAudio(
      date: date,
      filePath: encryptedPath,
      audioType: DiaryAudioTable.typeVoiceMemo,
      durationMs: durationMs,
      transcriptLanguage: transcriptLanguage,
      waveformData: waveform.isEmpty ? null : jsonEncode(waveform),
    );
  }

  Future<void> removePhoto({
    required DayPhotoItem photo,
    required String date,
    required DiaryMood mood,
    required String personalNote,
    required List<String> updatedPendingDayPhotoPaths,
  }) async {
    if (photo.isFromMoment && photo.momentMediaId != null) {
      await _momentsDatabase.softDeleteMomentMedia(photo.momentMediaId!);
      return;
    }

    await _mediaEncryption.deleteEncryptedFile(photo.filePath);
    await saveDraftInputs(
      date: date,
      mood: mood,
      personalNote: personalNote,
      pendingDayPhotoPaths: updatedPendingDayPhotoPaths,
    );
  }

  Future<void> removeVoiceMemo(DayAudioItem memo) {
    if (memo.isFromMoment) {
      return _momentsDatabase.softDeleteMomentMedia(memo.id);
    }
    return _diaryDatabase.deleteAudio(memo.id);
  }

  Future<void> updateVoiceMemoLanguage(DayAudioItem memo, String language) {
    if (memo.isFromMoment) {
      return _momentsDatabase.updateMomentMediaTranscriptLanguage(
        memo.id,
        language,
      );
    }
    return _diaryDatabase.updateAudioTranscriptLanguage(memo.id, language);
  }

  Future<void> removeLocation(int locationId) {
    return _trackingDatabase.softDeleteLocation(locationId);
  }

  Future<void> removeMoment(int momentId) {
    return _momentsDatabase.softDeleteMoment(momentId);
  }

  TrackedLocationItem _mapLocation(TrackingRow row) {
    return TrackedLocationItem(
      id: row[DiaryLocationsTable.id]! as int,
      entryDate: row[DiaryLocationsTable.entryDate]! as String,
      placeName: row[DiaryLocationsTable.placeName]! as String,
      areaName: (row[DiaryLocationsTable.areaName] as String?) ?? '',
      latitude: (row[DiaryLocationsTable.latitude]! as num).toDouble(),
      longitude: (row[DiaryLocationsTable.longitude]! as num).toDouble(),
      accuracyM: (row[DiaryLocationsTable.accuracyM] as num?)?.toDouble(),
      googlePlaceId: row[DiaryLocationsTable.googlePlaceId] as String?,
      arrivedAt: _parseLocal(row[DiaryLocationsTable.arrivedAt]),
      departedAt: row[DiaryLocationsTable.departedAt] == null
          ? null
          : _parseLocal(row[DiaryLocationsTable.departedAt]),
      isConfirmed: (row[DiaryLocationsTable.isConfirmed] as int? ?? 0) == 1,
    );
  }

  WeatherSnapshotItem _mapWeather(TrackingRow row) {
    return WeatherSnapshotItem(
      id: row[WeatherSnapshotsTable.id]! as int,
      entryDate: row[WeatherSnapshotsTable.entryDate]! as String,
      locationId: row[WeatherSnapshotsTable.locationId] as int?,
      observedAt: _parseLocal(row[WeatherSnapshotsTable.observedAt]),
      temperatureC: (row[WeatherSnapshotsTable.temperatureC]! as num)
          .toDouble(),
      weatherCode: row[WeatherSnapshotsTable.weatherCode]! as int,
      weatherLabel: row[WeatherSnapshotsTable.weatherLabel]! as String,
    );
  }

  MomentMediaItem _mapMomentMedia(MomentRow row) {
    return MomentMediaItem(
      id: row[DiaryMomentMediaTable.id]! as int,
      momentId: row[DiaryMomentMediaTable.momentId]! as int,
      mediaType: row[DiaryMomentMediaTable.mediaType]! as String,
      filePath: row[DiaryMomentMediaTable.filePath]! as String,
      createdAt: _parseLocal(row[DiaryMomentMediaTable.createdAt]),
      durationMs: row[DiaryMomentMediaTable.durationMs] as int?,
      transcript: row[DiaryMomentMediaTable.transcript] as String?,
      transcriptLanguage:
          (row[DiaryMomentMediaTable.transcriptLanguage] as String?) ?? 'en',
      waveform: _parseWaveform(row[DiaryMomentMediaTable.waveformData]),
    );
  }

  List<String> _parsePendingPhotos(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .where((item) => item.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // Treat malformed draft JSON as empty rather than blocking review.
    }
    return const [];
  }

  DateTime _parseLocal(Object? raw) {
    if (raw is String) {
      return DateTime.tryParse(raw)?.toLocal() ?? DateTime.now();
    }
    return DateTime.now();
  }

  List<double> _parseWaveform(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<num>()
            .map((v) => v.toDouble().clamp(0.08, 1.0))
            .toList(growable: false);
      }
    } catch (_) {
      // Fall back to default waveform for malformed data.
    }
    return const [];
  }

  /// Reusable by Home/Calendar navigation guards and defensive save checks.
  Future<EntryDateStatus> checkEntryStatus(String date) async {
    final db = await _appDatabase.database;
    final rows = await db.query(
      DiaryEntriesTable.name,
      columns: [DiaryEntriesTable.deletedAt],
      where: '${DiaryEntriesTable.date} = ?',
      whereArgs: [date],
      limit: 1,
    );

    if (rows.isEmpty) return EntryDateStatus.none;
    return rows.single[DiaryEntriesTable.deletedAt] == null
        ? EntryDateStatus.active
        : EntryDateStatus.trashed;
  }

  /// Persists current inputs as an `unsaved` draft with [failureReason] when
  /// AI generation fails (offline, timeout, quota reached, etc.).
  Future<void> markDraftUnsaved({
    required String date,
    required DiaryMood mood,
    required String personalNote,
    required List<String> pendingDayPhotoPaths,
    required String failureReason,
  }) async {
    final db = await _appDatabase.database;
    final now = DateTime.now().toUtc().toIso8601String();

    final existing = await db.query(
      DiaryDraftsTable.name,
      columns: [DiaryDraftsTable.createdAt, DiaryDraftsTable.title],
      where: '${DiaryDraftsTable.date} = ?',
      whereArgs: [date],
      limit: 1,
    );
    final createdAt = existing.isNotEmpty
        ? (existing.single[DiaryDraftsTable.createdAt] as String? ?? now)
        : now;
    final existingTitle = existing.isNotEmpty
        ? (existing.single[DiaryDraftsTable.title] as String? ?? '')
        : '';

    await db.insert(
      DiaryDraftsTable.name,
      {
        DiaryDraftsTable.date: date,
        DiaryDraftsTable.title: existingTitle,
        DiaryDraftsTable.textData: personalNote,
        DiaryDraftsTable.mood: mood.storageKey,
        DiaryDraftsTable.imagesData: jsonEncode(pendingDayPhotoPaths),
        DiaryDraftsTable.status: DiaryDraftsTable.unsaved,
        DiaryDraftsTable.failureReason: failureReason,
        DiaryDraftsTable.createdAt: createdAt,
        DiaryDraftsTable.updatedAt: now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Atomically commits a finalized diary entry, promotes pending day photos
  /// into `diary_images`, sets `thumbnail_path`, and deletes the draft row.
  /// Throws [StateError] if an active or trashed entry already exists for [date]
  /// (non-overwrite protection).
  Future<void> finalizeDiaryEntry({
    required String date,
    required String title,
    required String content,
    required DiaryMood mood,
    required List<String> pendingDayPhotoPaths,
    String? thumbnailPath,
  }) async {
    final db = await _appDatabase.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      final existing = await txn.query(
        DiaryEntriesTable.name,
        columns: [DiaryEntriesTable.deletedAt],
        where: '${DiaryEntriesTable.date} = ?',
        whereArgs: [date],
        limit: 1,
      );

      if (existing.isNotEmpty) {
        final isTrashed = existing.single[DiaryEntriesTable.deletedAt] != null;
        throw StateError(
          isTrashed
              ? 'This date has a diary in the Recycle Bin. Restore it before creating a new one.'
              : 'A diary for this date has already been finalized.',
        );
      }

      await txn.insert(DiaryEntriesTable.name, {
        DiaryEntriesTable.date: date,
        DiaryEntriesTable.title: title.trim(),
        DiaryEntriesTable.textData: content.trim(),
        DiaryEntriesTable.mood: mood.storageKey,
        DiaryEntriesTable.isFavorite: 0,
        DiaryEntriesTable.thumbnailPath: thumbnailPath,
        DiaryEntriesTable.createdAt: now,
        DiaryEntriesTable.updatedAt: now,
      });

      for (var i = 0; i < pendingDayPhotoPaths.length; i++) {
        await txn.insert(
          DiaryImagesTable.name,
          {
            DiaryImagesTable.entryDate: date,
            DiaryImagesTable.imageLocation: pendingDayPhotoPaths[i],
            DiaryImagesTable.sortOrder: i,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      await txn.delete(
        DiaryDraftsTable.name,
        where: '${DiaryDraftsTable.date} = ?',
        whereArgs: [date],
      );
    });
  }
}
