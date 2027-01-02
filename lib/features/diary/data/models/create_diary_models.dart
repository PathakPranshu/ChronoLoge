import 'diary_mood.dart';

enum CreateDiaryMediaSource { dayInput, moment }

abstract final class DiaryTagPresets {
  static const List<String> defaults = [
    'Grateful',
    'Productive',
    'Calm',
    'Reflective',
    'Tired',
  ];
}

abstract final class TranscriptLanguagePresets {
  static const Map<String, String> codes = {
    'en': 'EN',
    'hi': 'HI',
    'kn': 'KN',
  };
}

class DayPhotoItem {
  const DayPhotoItem({
    required this.filePath,
    required this.source,
    this.momentId,
    this.momentMediaId,
    this.capturedAt,
  });

  final String filePath;
  final CreateDiaryMediaSource source;
  final int? momentId;
  final int? momentMediaId;
  final DateTime? capturedAt;

  bool get isFromMoment => source == CreateDiaryMediaSource.moment;
}

class DayAudioItem {
  const DayAudioItem({
    required this.id,
    required this.filePath,
    required this.source,
    required this.createdAt,
    this.durationMs,
    this.transcript,
    this.transcriptLanguage = 'en',
    this.momentId,
    this.waveform = const [],
  });

  final int id;
  final String filePath;
  final CreateDiaryMediaSource source;
  final DateTime createdAt;
  final int? durationMs;
  final String? transcript;
  final String transcriptLanguage;
  final int? momentId;
  final List<double> waveform;

  bool get isFromMoment => source == CreateDiaryMediaSource.moment;

  DayAudioItem copyWith({
    String? transcriptLanguage,
    String? transcript,
  }) {
    return DayAudioItem(
      id: id,
      filePath: filePath,
      source: source,
      createdAt: createdAt,
      durationMs: durationMs,
      transcript: transcript ?? this.transcript,
      transcriptLanguage: transcriptLanguage ?? this.transcriptLanguage,
      momentId: momentId,
      waveform: waveform
    );
  }
}

class TrackedLocationItem {
  const TrackedLocationItem({
    required this.id,
    required this.entryDate,
    required this.placeName,
    required this.areaName,
    required this.latitude,
    required this.longitude,
    required this.arrivedAt,
    required this.isConfirmed,
    this.accuracyM,
    this.googlePlaceId,
    this.departedAt,
  });

  final int id;
  final String entryDate;
  final String placeName;
  final String areaName;
  final double latitude;
  final double longitude;
  final double? accuracyM;
  final String? googlePlaceId;
  final DateTime arrivedAt;
  final DateTime? departedAt;
  final bool isConfirmed;
}

class WeatherSnapshotItem {
  const WeatherSnapshotItem({
    required this.id,
    required this.entryDate,
    required this.observedAt,
    required this.temperatureC,
    required this.weatherCode,
    required this.weatherLabel,
    this.locationId,
  });

  final int id;
  final String entryDate;
  final int? locationId;
  final DateTime observedAt;
  final double temperatureC;
  final int weatherCode;
  final String weatherLabel;
}

class MomentMediaItem {
  const MomentMediaItem({
    required this.id,
    required this.momentId,
    required this.mediaType,
    required this.filePath,
    required this.createdAt,
    this.durationMs,
    this.transcript,
    this.transcriptLanguage = 'en',
    this.waveform = const [],
  });

  final int id;
  final int momentId;
  final String mediaType;
  final String filePath;
  final DateTime createdAt;
  final int? durationMs;
  final String? transcript;
  final String transcriptLanguage;
  final List<double> waveform;

  bool get isPhoto => mediaType == 'photo';
  bool get isVoiceMemo => mediaType == 'voice_memo';
}

class DayMomentItem {
  const DayMomentItem({
    required this.id,
    required this.entryDate,
    required this.capturedAt,
    this.mood,
    this.note,
    this.locationId,
    this.media = const [],
  });

  final int id;
  final String entryDate;
  final DiaryMood? mood;
  final String? note;
  final int? locationId;
  final DateTime capturedAt;
  final List<MomentMediaItem> media;

  List<MomentMediaItem> get photos =>
      media.where((item) => item.isPhoto).toList(growable: false);

  List<MomentMediaItem> get voiceMemos =>
      media.where((item) => item.isVoiceMemo).toList(growable: false);
}

/// Chronological item displayed on the Timeline & Moments review screen.
sealed class DayTimelineEntry {
  const DayTimelineEntry(this.timestamp);

  final DateTime timestamp;
}

class LocationTimelineEntry extends DayTimelineEntry {
  LocationTimelineEntry({
    required this.location,
    required this.weatherSnapshots,
  }) : super(location.arrivedAt);

  final TrackedLocationItem location;
  final List<WeatherSnapshotItem> weatherSnapshots;
}

class MomentTimelineEntry extends DayTimelineEntry {
  MomentTimelineEntry({required this.moment}) : super(moment.capturedAt);

  final DayMomentItem moment;
}

class CreateDiarySnapshot {
  const CreateDiarySnapshot({
    required this.date,
    required this.mood,
    required this.personalNote,
    required this.tags,
    required this.photos,
    required this.pendingDayPhotoPaths,
    required this.voiceMemos,
    required this.locations,
    required this.weatherSnapshots,
    required this.moments,
  });

  final String date;
  final DiaryMood mood;
  final String personalNote;
  final List<String> tags;
  final List<DayPhotoItem> photos;
  final List<String> pendingDayPhotoPaths;
  final List<DayAudioItem> voiceMemos;
  final List<TrackedLocationItem> locations;
  final List<WeatherSnapshotItem> weatherSnapshots;
  final List<DayMomentItem> moments;

  double? get averageTemperatureC {
    if (weatherSnapshots.isEmpty) return null;
    final total = weatherSnapshots.fold<double>(
      0,
      (sum, item) => sum + item.temperatureC,
    );
    return total / weatherSnapshots.length;
  }
}