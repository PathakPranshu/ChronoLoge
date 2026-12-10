import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../firebase_options.dart';
import '../database/database_constants.dart';
import '../database/database_providers.dart';
import '../database/diary_database.dart';
import '../database/settings_database.dart';
import '../notifications/notification_service.dart';
import '../utils/display_helpers.dart';
import 'diagnostic_log_service.dart';
import 'neighbourhood.dart';
import 'place_namer.dart';

final automaticDiarySummaryServiceProvider = Provider((ref) {
  return AutomaticDiarySummaryService(
    ref.watch(diaryDatabaseProvider),
    ref.watch(settingsDatabaseProvider),
    ref.watch(placeNamerProvider),
  );
});

typedef DiarySummaryDraft = ({String title, String summary});

class DiarySummaryRequestException implements Exception {
  const DiarySummaryRequestException(this.message);

  final String message;
}

/// Requests diary drafts for the nightly worker and the Summary editor.
class AutomaticDiarySummaryService {
  const AutomaticDiarySummaryService(
    this._diary,
    this._settings,
    this._placeNamer,
  );

  final DiaryDatabase _diary;
  final SettingsDatabase _settings;
  final PlaceNamer _placeNamer;

  // Returns a draft for the editor to review and save.
  Future<DiarySummaryDraft?> generateDraftForDate(String date) async {
    final auth = FirebaseAuth.instance;
    final userId = auth.currentUser?.uid;
    if (userId == null) {
      throw const DiarySummaryRequestException(
        'Sign in to generate a diary draft.',
      );
    }
    try {
      return await _requestDraft(
        date,
        manual: true,
        hasConsent: () async => auth.currentUser?.uid == userId,
      );
    } on FirebaseFunctionsException catch (error) {
      await DiagnosticLogService.record(
        'summary',
        'Manual draft generation failed (${error.code})',
      );
      throw DiarySummaryRequestException(switch (error.code) {
        'unauthenticated' => 'Sign in again to generate a diary draft.',
        'resource-exhausted' => 'You’ve reached today’s AI summary limit.',
        'deadline-exceeded' =>
          'The AI summary took too long. Please try again.',
        'permission-denied' ||
        'not-found' ||
        'unavailable' => 'The AI summary service is unavailable right now.',
        _ => 'Could not generate a summary. Please try again.',
      });
    }
  }

  Future<String?> generatePendingDay() async {
    final now = DateTime.now();
    String? date;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      final auth = FirebaseAuth.instance;
      final userId =
          auth.currentUser?.uid ??
          (await auth.authStateChanges().first.timeout(
            const Duration(seconds: 4),
          ))?.uid;
      if (userId == null) return null;
      final preference = DiarySettingsKeys.automaticSummaryStart(userId);
      final firstDay = await _settings.getSetting(preference);
      if (firstDay == null || firstDay.isEmpty) return null;

      date = await _diary.claimSummaryDay(
        firstDate: firstDay,
        today: formatDateKey(now),
        claimedAt: now,
      );
      if (date == null) return null;

      final draft = await _requestDraft(
        date,
        hasConsent: () async =>
            await _settings.getSetting(preference) == firstDay &&
            auth.currentUser?.uid == userId,
      );
      if (draft == null) return null;
      final saved = await _diary.saveAutomaticSummary(
        date: date,
        claimedAt: now,
        title: draft.title,
        summary: draft.summary,
      );
      if (!saved) return null;
      await DiagnosticLogService.record(
        'summary',
        'Automatic diary draft saved',
      );
      await _notifyIfEnabled(userId, date);
      return date;
    } catch (error) {
      final reason = error is FirebaseFunctionsException
          ? error.code
          : error.runtimeType;
      await DiagnosticLogService.record(
        'summary',
        'Draft generation deferred ($reason)',
      );
      return null;
    } finally {
      if (date != null) {
        try {
          await _diary.releaseSummaryDay(date, now);
        } catch (_) {
          // The lease expires if the database is temporarily unavailable.
        }
      }
    }
  }

  Future<DiarySummaryDraft?> _requestDraft(
    String date, {
    required Future<bool> Function() hasConsent,
    bool manual = false,
  }) async {
    if (!await hasConsent()) return null;
    await _placeNamer.nameUnnamedStops(date);
    final timeline = await _diary.getTimelineItems(date);
    final events = pickSummaryEvents(timeline.expand(_summaryEvents));
    if (events.isEmpty) return null;
    final interests = _newsTopics(
      await _settings.getSetting(DiarySettingsKeys.newsInterests),
    );
    if (!await hasConsent()) return null;

    final day = DateTime.parse(date);
    final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
        .httpsCallable(
          'generateDiarySummary',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
        )
        .call<Map<String, dynamic>>({
          'date': date,
          'dayStart': day.toUtc().toIso8601String(),
          'dayEnd': DateTime(
            day.year,
            day.month,
            day.day + 1,
          ).toUtc().toIso8601String(),
          'events': events,
          'newsTopics': interests,
          if (manual) 'manual': true,
        });
    if (!await hasConsent()) return null;
    final title = result.data['title'];
    final summary = result.data['summary'];
    if (title is! String ||
        title.trim().isEmpty ||
        summary is! String ||
        summary.trim().isEmpty) {
      throw const FormatException('The summary response was incomplete.');
    }
    return (title: title.trim(), summary: summary.trim());
  }

  Future<void> _notifyIfEnabled(String userId, String date) async {
    try {
      if (await _settings.getSetting('notifications_enabled') == 'true' &&
          FirebaseAuth.instance.currentUser?.uid == userId) {
        await NotificationService.instance.showDiarySummaryReady(userId, date);
      }
    } catch (_) {
      await DiagnosticLogService.record(
        'summary',
        'Could not post the draft notification',
      );
    }
  }

  /// The events sent for the summary, at most 120. A drive passes a new spot
  /// every 220 m, so each area passed is kept once in a row, and only the
  /// first hourly check-in is kept (the rest repeat it). If that is still too
  /// many, the places passed go, so the end of the day isn't cut off.
  static List<Map<String, String>> pickSummaryEvents(
    Iterable<Map<String, String>> all,
  ) {
    final events = <Map<String, String>>[];
    String? lastPassed;
    var checkedIn = false;
    for (final event in all) {
      if (event.isEmpty) continue;
      final type = event['eventType'];
      if (type == 'hourly_checkin') {
        if (checkedIn) continue;
        checkedIn = true;
      }
      if (type == DiaryTimelineItemsTable.locationChangeEvent) {
        if (event['location'] == lastPassed) continue;
        lastPassed = event['location'];
      }
      events.add(event);
    }
    if (events.length > 120) {
      events.removeWhere(
        (event) =>
            event['eventType'] == DiaryTimelineItemsTable.locationChangeEvent,
      );
    }
    return events.take(120).toList();
  }

  // What the user added to an automatic item is sent as its own note event,
  // because the summary skips background updates such as weather changes.
  static Iterable<Map<String, String>> _summaryEvents(DiaryEntryMap row) {
    final note = (row['user_note'] as String? ?? '').trim();
    final mood = row['mood'] as String? ?? '';
    if (row['source'] != 'automatic' || (note.isEmpty && mood.isEmpty)) {
      return [_summaryEvent(row)];
    }
    return [
      _summaryEvent({...row, 'mood': ''}),
      _summaryEvent({
        ...row,
        'text_data': note,
        'event_type': 'note',
        'weather_label': '',
        'transport_mode': null,
      }),
    ];
  }

  static Map<String, String> _summaryEvent(DiaryEntryMap row) {
    final time = DateTime.tryParse(row['occurred_at'] as String? ?? '')
        ?.toLocal();
    final event = <String, String>{};
    for (final (column, field, limit) in [
      ('text_data', 'text', 450),
      ('location_label', 'location', 140),
      ('weather_label', 'weather', 100),
      ('mood', 'mood', 24),
      ('transport_mode', 'transportMode', 12),
    ]) {
      final value = (row[column] as String? ?? '').trim();
      if (value.isEmpty) continue;
      if (field == 'location' &&
          RegExp(r'^-?\d+\.\d+,\s*-?\d+\.\d+$').hasMatch(value)) {
        continue;
      }
      event[field] = String.fromCharCodes(value.runes.take(limit));
    }
    // What the place is, e.g. Google's "Brewpub with craft beers" or just
    // "Neighbourhood", so the summary can say more than the place's name.
    final place = row['neighbourhood'];
    if (place is Neighbourhood && event.containsKey('location')) {
      final about = place.description.isNotEmpty
          ? place.description
          : switch (place.level) {
              NeighbourhoodLevel.neighbourhood => 'Neighbourhood',
              NeighbourhoodLevel.city => 'City',
              _ => '',
            };
      if (about.isNotEmpty) {
        event['about'] = String.fromCharCodes(about.runes.take(300));
      }
    }
    if (event.isEmpty || time == null) return event;
    return {
      'time': formatClockTime(time, use24Hour: true),
      if (row['event_type'] case final String type) 'eventType': type,
      ...event,
    };
  }

  static List<String> _newsTopics(String? setting) {
    try {
      final decoded = jsonDecode(setting ?? '[]');
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((tag) => tag.trim())
            .where((tag) => tag.isNotEmpty)
            .take(5)
            .map((tag) => String.fromCharCodes(tag.runes.take(60)))
            .toList();
      }
    } on FormatException {
      // An invalid preference should not prevent the diary draft.
    }
    return const [];
  }
}
