import 'create_diary_models.dart';
import 'diary_mood.dart';

class DiaryViewEntry {
  const DiaryViewEntry({
    required this.date,
    required this.title,
    required this.content,
    required this.mood,
    required this.isFavorite,
    required this.tags,
    required this.photos,
    required this.voiceMemos,
    required this.locations,
    required this.weatherSnapshots,
    required this.moments,
    this.thumbnailPath,
  });

  final String date;
  final String title;
  final String content;
  final DiaryMood mood;
  final bool isFavorite;
  final String? thumbnailPath;
  final List<String> tags;
  final List<DayPhotoItem> photos;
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

  DiaryViewEntry copyWith({bool? isFavorite}) {
    return DiaryViewEntry(
      date: date,
      title: title,
      content: content,
      mood: mood,
      isFavorite: isFavorite ?? this.isFavorite,
      thumbnailPath: thumbnailPath,
      tags: tags,
      photos: photos,
      voiceMemos: voiceMemos,
      locations: locations,
      weatherSnapshots: weatherSnapshots,
      moments: moments,
    );
  }
}