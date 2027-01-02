import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/database_constants.dart';
import '../../../../core/database/database_providers.dart';
import '../../../../core/database/diary_database.dart';
import '../../../../core/database/moments_database.dart';
import '../../../../core/database/tracking_database.dart';
import '../models/create_diary_models.dart';
import '../models/diary_mood.dart';
import '../models/diary_view_models.dart';

final diaryViewRepositoryProvider = Provider<DiaryViewRepository>((ref) {
  return DiaryViewRepository(
    diaryDatabase: ref.watch(diaryDatabaseProvider),
    trackingDatabase: ref.watch(trackingDatabaseProvider),
    momentsDatabase: ref.watch(momentsDatabaseProvider),
  );
});

/// Read-only chronological timeline loader for finalized diaries.
final dayTimelineReadOnlyProvider = FutureProvider.autoDispose
    .family<List<DayTimelineEntry>, String>(
      (ref, date) => ref.watch(diaryViewRepositoryProvider).loadTimeline(date),
    );

class DiaryViewRepository {
  const DiaryViewRepository({
    required this._diaryDatabase,
    required this._trackingDatabase,
    required this._momentsDatabase,
  });

  final DiaryDatabase _diaryDatabase;
  final TrackingDatabase _trackingDatabase;
  final MomentsDatabase _momentsDatabase;

  Future<DiaryViewEntry?> loadDiaryEntry(String date) async {
    final row = await _diaryDatabase.readEntry(date);
    if (row == null) return null;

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
    final moments = _buildMoments(momentRows, momentMediaRows);

    // Combine finalized diary images with active moment photos (deduplicated).
    final entryImagePaths =
        (row['images_loc'] as List?)?.cast<String>() ?? const <String>[];
    final seenPaths = <String>{};
    final photos = <DayPhotoItem>[];

    for (final path in entryImagePaths) {
      if (path.isNotEmpty && seenPaths.add(path)) {
        photos.add(
          DayPhotoItem(filePath: path, source: CreateDiaryMediaSource.dayInput),
        );
      }
    }
    for (final moment in moments) {
      for (final media in moment.photos) {
        if (media.filePath.isNotEmpty && seenPaths.add(media.filePath)) {
          photos.add(
            DayPhotoItem(
              filePath: media.filePath,
              source: CreateDiaryMediaSource.moment,
              momentId: moment.id,
              momentMediaId: media.id,
              capturedAt: moment.capturedAt,
            ),
          );
        }
      }
    }

    // Combine day-level voice memos and active moment voice memos.
    final waveformByMomentMediaId = <int, List<double>>{
      for (final mediaRow in momentMediaRows)
        if (mediaRow[DiaryMomentMediaTable.id] is int)
          mediaRow[DiaryMomentMediaTable.id]! as int: _parseWaveform(
            mediaRow[DiaryMomentMediaTable.waveformData],
          ),
    };

    final voiceMemos = <DayAudioItem>[
      for (final audioRow in dayAudioRows)
        if (audioRow[DiaryAudioTable.audioType] ==
            DiaryAudioTable.typeVoiceMemo)
          DayAudioItem(
            id: audioRow[DiaryAudioTable.id]! as int,
            filePath: audioRow[DiaryAudioTable.filePath]! as String,
            source: CreateDiaryMediaSource.dayInput,
            createdAt: _parseLocal(audioRow[DiaryAudioTable.createdAt]),
            durationMs: audioRow[DiaryAudioTable.durationMs] as int?,
            transcript: audioRow[DiaryAudioTable.transcript] as String?,
            transcriptLanguage:
                (audioRow[DiaryAudioTable.transcriptLanguage] as String?) ??
                'en',
            waveform: _parseWaveform(audioRow[DiaryAudioTable.waveformData]),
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
            waveform: waveformByMomentMediaId[media.id] ?? const [],
          ),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    return DiaryViewEntry(
      date: date,
      title: (row['title'] as String? ?? '').trim(),
      content: (row['text_data'] as String? ?? '').trim(),
      mood: DiaryMood.fromStorageKey(row['mood'] as String?),
      isFavorite: row['is_favorite'] == true,
      thumbnailPath: row['thumbnail_path'] as String?,
      tags: tags,
      photos: photos,
      voiceMemos: voiceMemos,
      locations: locations,
      weatherSnapshots: weatherSnapshots,
      moments: moments,
    );
  }

  Future<List<DayTimelineEntry>> loadTimeline(String date) async {
    final locationRows = await _trackingDatabase.getLocationsForDate(date);
    final weatherRows = await _trackingDatabase.getWeatherForDate(date);
    final momentRows = await _momentsDatabase.getMomentsForDate(date);
    final momentMediaRows = await _momentsDatabase.getActiveMediaForDate(date);

    final locations = locationRows.map(_mapLocation).toList(growable: false);
    final weatherSnapshots = weatherRows
        .map(_mapWeather)
        .toList(growable: false);
    final moments = _buildMoments(momentRows, momentMediaRows);

    final weatherByLocation = <int, List<WeatherSnapshotItem>>{};
    for (final weather in weatherSnapshots) {
      final locId = weather.locationId;
      if (locId != null) {
        weatherByLocation.putIfAbsent(locId, () => []).add(weather);
      }
    }

    final items = <DayTimelineEntry>[
      for (final location in locations)
        LocationTimelineEntry(
          location: location,
          weatherSnapshots: weatherByLocation[location.id] ?? const [],
        ),
      for (final moment in moments) MomentTimelineEntry(moment: moment),
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    return items;
  }

  Future<void> setFavorite(String date, bool isFavorite) {
    return _diaryDatabase.setFavorite(date, isFavorite);
  }

  Future<void> softDeleteEntry(String date) {
    return _diaryDatabase.deleteEntry(date);
  }

  List<DayMomentItem> _buildMoments(
    List<MomentRow> momentRows,
    List<MomentRow> momentMediaRows,
  ) {
    final mediaByMoment = <int, List<MomentMediaItem>>{};
    for (final row in momentMediaRows) {
      final item = _mapMomentMedia(row);
      mediaByMoment.putIfAbsent(item.momentId, () => []).add(item);
    }

    return momentRows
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

  List<double> _parseWaveform(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<num>()
            .map((v) => v.toDouble().clamp(0.05, 1.0))
            .toList(growable: false);
      }
    } catch (_) {
      // Ignore malformed legacy waveform JSON.
    }
    return const [];
  }

  DateTime _parseLocal(Object? raw) {
    if (raw is String) {
      return DateTime.tryParse(raw)?.toLocal() ?? DateTime.now();
    }
    return DateTime.now();
  }
}
