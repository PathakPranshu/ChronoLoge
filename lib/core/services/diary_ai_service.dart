import 'package:chronologe/core/utils/date_formatters.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/diary/data/models/create_diary_models.dart';
import '../../features/diary/data/models/diary_mood.dart';

final diaryAiServiceProvider = Provider<DiaryAiService>((ref) {
  return DiaryAiService();
});

class GeneratedDiaryResult {
  const GeneratedDiaryResult({required this.title, required this.content});

  final String title;
  final String content;
}

class DiaryGenerationException implements Exception {
  const DiaryGenerationException({
    required this.message,
    this.code = 'unknown',
    this.isQuotaExceeded = false,
  });

  final String message;
  final String code;
  final bool isQuotaExceeded;

  @override
  String toString() => message;
}

class DiaryAiService {
  DiaryAiService({FirebaseFunctions? functions, FirebaseAuth? auth})
    : _functions =
          functions ?? FirebaseFunctions.instanceFor(region: 'asia-south1'),
      _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFunctions _functions;
  final FirebaseAuth _auth;

  Future<GeneratedDiaryResult> generateDiary({
    required String date,
    required DiaryMood overallMood,
    required String personalNote,
    required List<String> tags,
    required List<TrackedLocationItem> locations,
    required List<WeatherSnapshotItem> weatherSnapshots,
    required List<DayMomentItem> moments,
    bool manual = true,
  }) async {
    if (_auth.currentUser == null) {
      throw const DiaryGenerationException(
        message: 'Sign in to generate your diary.',
        code: 'unauthenticated',
      );
    }

    final payload = _buildPayload(
      date: date,
      overallMood: overallMood,
      personalNote: personalNote,
      tags: tags,
      locations: locations,
      weatherSnapshots: weatherSnapshots,
      moments: moments,
      manual: manual,
    );

    try {
      final callable = _functions.httpsCallable(
        'generateDiarySummary',
        options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
      );
      final response = await callable.call(payload);
      final data = response.data;

      final title = (data['title'] as String? ?? '').trim();
      final summary = (data['summary'] as String? ?? '').trim();

      if (title.isEmpty || summary.isEmpty) {
        throw const DiaryGenerationException(
          message:
              'AI returned an incomplete diary. Your draft is safely saved.',
          code: 'incomplete-response',
        );
      }

      return GeneratedDiaryResult(title: title, content: summary);
    } on FirebaseFunctionsException catch (e) {
      throw DiaryGenerationException(
        code: e.code,
        isQuotaExceeded: e.code == 'resource-exhausted',
        message: switch (e.code) {
          'unauthenticated' => 'Please sign in again to generate your diary.',
          'resource-exhausted' =>
            e.message ?? "You've reached today's AI diary generation limit.",
          'invalid-argument' =>
            e.message ??
                'Add a short note, tag, or moment before generating with AI.',
          'deadline-exceeded' =>
            'Diary generation timed out. Your draft is saved—please try again.',
          'unavailable' || 'not-found' || 'permission-denied' => 'AI service is unavailable right now. Your inputs are saved as a draft.',
          _ => 'Could not generate your diary right now. Your inputs are saved as a draft.',
        },
      );
    } on DiaryGenerationException {
      rethrow;
    } catch (_) {
      throw const DiaryGenerationException(
        message: 'No internet connection or unexpected error. Your inputs are saved as a draft.',
        code: 'network-error',
      );
    }
  }

  Map<String, Object?> _buildPayload({
    required String date,
    required DiaryMood overallMood,
    required String personalNote,
    required List<String> tags,
    required List<TrackedLocationItem> locations,
    required List<WeatherSnapshotItem> weatherSnapshots,
    required List<DayMomentItem> moments,
    required bool manual,
  }) {
    final weatherByLoc = <int, List<WeatherSnapshotItem>>{};
    final standaloneWeather = <WeatherSnapshotItem>[];

    for (final w in weatherSnapshots) {
      final locId = w.locationId;
      if (locId != null) {
        weatherByLoc.putIfAbsent(locId, () => []).add(w);
      } else {
        standaloneWeather.add(w);
      }
    }

    final locationList = locations
        .map((loc) {
          final linkedWeather = weatherByLoc[loc.id] ?? const [];
          return <String, Object?>{
            'arrivedAt': AppDateFormatters.clock(loc.arrivedAt),
            if (loc.departedAt != null)
              'departedAt': AppDateFormatters.clock(loc.departedAt!),
            'placeName': loc.placeName,
            if (loc.areaName.trim().isNotEmpty) 'areaName': loc.areaName.trim(),
            if (linkedWeather.isNotEmpty)
              'weather': linkedWeather
                  .map(
                    (w) => {
                      'time': AppDateFormatters.clock(w.observedAt),
                      'condition': w.weatherLabel,
                      'tempC': w.temperatureC,
                    },
                  )
                  .toList(growable: false),
          };
        })
        .toList(growable: false);

    final momentList = moments
        .where((m) => (m.note?.trim().isNotEmpty ?? false) || m.mood != null)
        .map(
          (m) => <String, Object?>{
            'time': AppDateFormatters.clock(m.capturedAt),
            if (m.mood != null) 'mood': m.mood!.storageKey,
            if (m.note != null && m.note!.trim().isNotEmpty)
              'note': m.note!.trim(),
          },
        )
        .toList(growable: false);

    final trimmedNote = personalNote.trim();

    return <String, Object?>{
      'date': date,
      'manual': manual,
      'overallMood': overallMood.storageKey,
      if (tags.isNotEmpty) 'tags': tags,
      if (trimmedNote.isNotEmpty) 'personalNote': trimmedNote,
      if (locationList.isNotEmpty) 'locations': locationList,
      if (standaloneWeather.isNotEmpty)
        'standaloneWeather': standaloneWeather
            .map(
              (w) => {
                'time': AppDateFormatters.clock(w.observedAt),
                'condition': w.weatherLabel,
                'tempC': w.temperatureC,
              },
            )
            .toList(growable: false),
      if (momentList.isNotEmpty) 'moments': momentList,
    };
  }
}
