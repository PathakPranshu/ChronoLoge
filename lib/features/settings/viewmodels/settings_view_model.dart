import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_constants.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/database/settings_database.dart';
import '../../../core/services/trip_motion_service.dart';
import '../../../core/utils/display_helpers.dart';
import '../../authentication/viewmodels/authentication_view_model.dart';
import '../models/app_settings.dart';

final settingsViewModelProvider =
    AsyncNotifierProvider<SettingsViewModel, AppSettings>(
      SettingsViewModel.new,
    );

/// Loads settings from SQLite and updates one setting at a time.
class SettingsViewModel extends AsyncNotifier<AppSettings> {
  static const _fontKey = 'app_font_family';
  static const _textScaleKey = 'text_scale';
  static const _themeKey = 'theme_mode';
  static const _accentKey = 'accent_color';
  static const _backupsKey = 'backups_enabled';
  static const _temperatureUnitKey = 'temperature_unit';
  static const _distanceUnitKey = 'distance_unit';
  static const _timeFormatKey = 'time_format';
  static const _healthIntegrationKey = 'health_integration_enabled';
  static const _notificationsKey = 'notifications_enabled';
  static const _dailyReminderKey = 'daily_reminder_enabled';
  static const _dailyReminderHourKey = 'daily_reminder_hour';
  static const _dailyReminderMinuteKey = 'daily_reminder_minute';

  SettingsDatabase get _database => ref.read(settingsDatabaseProvider);

  @override
  Future<AppSettings> build() async {
    final database = ref.watch(settingsDatabaseProvider);
    final userId = ref.watch(authenticatedUserProvider).value?.uid;
    final values = await Future.wait([
      database.getSetting(_themeKey),
      database.getSetting(_accentKey),
      database.getSetting(_backupsKey),
      database.getSetting(DiarySettingsKeys.newsInterests),
      database.getSetting(_temperatureUnitKey),
      database.getSetting(_distanceUnitKey),
      database.getSetting(_timeFormatKey),
      database.getSetting(DiarySettingsKeys.automaticTracking),
      database.getSetting(_healthIntegrationKey),
      database.getSetting(_notificationsKey),
      database.getSetting(_dailyReminderKey),
      database.getSetting(_dailyReminderHourKey),
      database.getSetting(_dailyReminderMinuteKey),
      database.getSetting(DiarySettingsKeys.reviewedVenuePrompts),
      database.getSetting(DiarySettingsKeys.landmarkRecognition),
      database.getSetting(DiarySettingsKeys.tripMotionStart),
      database.getSetting(_fontKey),
      database.getSetting(DiarySettingsKeys.cyclingDetection),
      database.getSetting(_textScaleKey),
      database.getSetting(DiarySettingsKeys.demoMode),
      if (userId != null)
        database.getSetting(DiarySettingsKeys.automaticSummaryStart(userId)),
    ]);

    // Automatic summaries are on unless the user turned them off: the first
    // time an account opens the app, summaries start from that day.
    var summaryStart = userId == null ? null : values[20];
    if (userId != null && summaryStart == null) {
      summaryStart = formatDateKey(DateTime.now());
      await database.setSetting(
        DiarySettingsKeys.automaticSummaryStart(userId),
        summaryStart,
      );
    }

    return AppSettings(
      isDarkMode: values[0] == 'dark',
      accentColorValue:
          int.tryParse(values[1] ?? '') ?? AppSettings.defaultAccentColorValue,
      backupsEnabled: values[2] == 'true',
      newsInterests: _decodeNewsInterests(values[3]),
      temperatureUnit: values[4] == 'fahrenheit'
          ? TemperatureUnit.fahrenheit
          : TemperatureUnit.celsius,
      distanceUnit: values[5] == 'miles'
          ? DistanceUnit.miles
          : DistanceUnit.kilometers,
      timeFormat: values[6] == '12_hour'
          ? TimeFormat.hour12
          : TimeFormat.hour24,
      automaticTrackingEnabled: values[7] != 'false',
      healthIntegrationEnabled: values[8] == 'true',
      notificationsEnabled: values[9] == 'true',
      dailyReminderEnabled: values[10] != 'false',
      dailyReminderHour: _validHour(values[11]),
      dailyReminderMinute: _validMinute(values[12]),
      newPlacePromptsEnabled: values[13] == 'true',
      // On unless the user turned it off.
      landmarkRecognitionEnabled: values[14] != 'false',
      tripMotionEnabled: DateTime.tryParse(values[15] ?? '') != null,
      fontFamily: values[16] ?? '',
      cyclingDetectionEnabled: values[17] == 'true',
      textScale: double.tryParse(values[18] ?? '') ?? 1.0,
      demoModeEnabled: values[19] == 'true',
      automaticSummariesEnabled: summaryStart?.isNotEmpty ?? false,
    );
  }

  // Records when permission was granted so older motion history stays unread.
  Future<bool> setTripMotionEnabled(bool enabled) async {
    if (enabled && !await const TripMotionService().requestAccess()) {
      return false;
    }
    if (!ref.mounted) return false;
    await _writeSetting(
      DiarySettingsKeys.tripMotionStart,
      enabled ? DateTime.now().toUtc().toIso8601String() : '',
    );
    if (ref.mounted) {
      state = AsyncData(
        state.requireValue.copyWith(tripMotionEnabled: enabled),
      );
    }
    return true;
  }

  // Off by default: bike pace looks like slow traffic, so without this
  // those trips are just "Moved". Turning it on also asks for the motion
  // sensor, which tells a bike from slow traffic far better than GPS speed.
  // Returns false when motion access is unavailable (GPS speed only then).
  Future<bool> setCyclingDetectionEnabled(bool enabled) async {
    await _writeSetting(DiarySettingsKeys.cyclingDetection, enabled.toString());
    if (ref.mounted) {
      state = AsyncData(
        state.requireValue.copyWith(cyclingDetectionEnabled: enabled),
      );
    }
    return setTripMotionEnabled(enabled);
  }

  // Saves whether stop coordinates may be sent to Google to name places.
  Future<void> setLandmarkRecognitionEnabled(bool enabled) async {
    await _writeSetting(
      DiarySettingsKeys.landmarkRecognition,
      enabled.toString(),
    );
    state = AsyncData(
      state.requireValue.copyWith(landmarkRecognitionEnabled: enabled),
    );
  }

  Future<void> setAutomaticSummariesEnabled(bool enabled) async {
    final userId = ref.read(authenticatedUserProvider).value?.uid;
    if (userId == null) return;
    await _writeSetting(
      DiarySettingsKeys.automaticSummaryStart(userId),
      enabled ? formatDateKey(DateTime.now()) : '',
    );
    if (ref.read(authenticatedUserProvider).value?.uid == userId) {
      state = AsyncData(
        state.requireValue.copyWith(automaticSummariesEnabled: enabled),
      );
    }
  }

  Future<void> setDarkMode(bool enabled) async {
    final current = state.requireValue;
    state = AsyncData(current.copyWith(isDarkMode: enabled));
    try {
      await _writeSetting(_themeKey, enabled ? 'dark' : 'light');
    } catch (_) {
      state = AsyncData(current);
      rethrow;
    }
  }

  Future<void> setFontFamily(String family) async {
    await _writeSetting(_fontKey, family);
    if (ref.mounted) {
      state = AsyncData(state.requireValue.copyWith(fontFamily: family));
    }
  }

  Future<void> setDemoModeEnabled(bool enabled) async {
    await _writeSetting(DiarySettingsKeys.demoMode, enabled.toString());
    state = AsyncData(state.requireValue.copyWith(demoModeEnabled: enabled));
  }

  Future<void> setTextScale(double value) async {
    // The slider moves in steps of 10%; rounding keeps values like 1.2
    // exact.
    final scale = (value * 10).round() / 10;
    state = AsyncData(state.requireValue.copyWith(textScale: scale));
    await _writeSetting(_textScaleKey, scale.toString());
  }

  Future<void> setAccentColor(int colorValue) async {
    final current = state.requireValue;
    state = AsyncData(current.copyWith(accentColorValue: colorValue));
    try {
      await _writeSetting(_accentKey, colorValue.toString());
    } catch (_) {
      state = AsyncData(current);
      rethrow;
    }
  }

  // Flips the switch right away and puts it back if the save fails.
  Future<void> setBackupsEnabled(bool enabled) async {
    final current = state.requireValue;
    state = AsyncData(current.copyWith(backupsEnabled: enabled));
    try {
      await _writeSetting(_backupsKey, enabled.toString());
    } catch (_) {
      state = AsyncData(current);
      rethrow;
    }
  }

  Future<void> setTemperatureUnit(TemperatureUnit unit) async {
    await _writeSetting(
      _temperatureUnitKey,
      unit == TemperatureUnit.fahrenheit ? 'fahrenheit' : 'celsius',
    );
    state = AsyncData(state.requireValue.copyWith(temperatureUnit: unit));
  }

  Future<void> setDistanceUnit(DistanceUnit unit) async {
    await _writeSetting(
      _distanceUnitKey,
      unit == DistanceUnit.miles ? 'miles' : 'kilometers',
    );
    state = AsyncData(state.requireValue.copyWith(distanceUnit: unit));
  }

  Future<void> setTimeFormat(TimeFormat format) async {
    await _writeSetting(
      _timeFormatKey,
      format == TimeFormat.hour12 ? '12_hour' : '24_hour',
    );
    state = AsyncData(state.requireValue.copyWith(timeFormat: format));
  }

  Future<void> setAutomaticTrackingEnabled(bool enabled) async {
    final current = state.requireValue;
    state = AsyncData(current.copyWith(automaticTrackingEnabled: enabled));
    try {
      await _writeSetting(
        DiarySettingsKeys.automaticTracking,
        enabled.toString(),
      );
    } catch (_) {
      state = AsyncData(current);
      rethrow;
    }
  }

  // Saves whether ChronoLoge may import steps and workouts.
  Future<void> setHealthIntegrationEnabled(bool enabled) async {
    await _writeSetting(_healthIntegrationKey, enabled.toString());
    state = AsyncData(
      state.requireValue.copyWith(healthIntegrationEnabled: enabled),
    );
  }

  // Saves the master notification preference.
  Future<void> setNotificationsEnabled(bool enabled) async {
    await _writeSetting(_notificationsKey, enabled.toString());
    state = AsyncData(
      state.requireValue.copyWith(notificationsEnabled: enabled),
    );
  }

  // Saves whether the daily diary reminder should be scheduled.
  Future<void> setDailyReminderEnabled(bool enabled) async {
    await _writeSetting(_dailyReminderKey, enabled.toString());
    state = AsyncData(
      state.requireValue.copyWith(dailyReminderEnabled: enabled),
    );
  }

  // Saves the user's preferred local reminder time.
  Future<void> setDailyReminderTime({
    required int hour,
    required int minute,
  }) async {
    await Future.wait([
      _writeSetting(_dailyReminderHourKey, hour.toString()),
      _writeSetting(_dailyReminderMinuteKey, minute.toString()),
    ]);
    state = AsyncData(
      state.requireValue.copyWith(
        dailyReminderHour: hour,
        dailyReminderMinute: minute,
      ),
    );
  }

  // Saves whether first visits may show a photo prompt.
  Future<void> setNewPlacePromptsEnabled(bool enabled) async {
    await _writeSetting(
      DiarySettingsKeys.reviewedVenuePrompts,
      enabled.toString(),
    );
    state = AsyncData(
      state.requireValue.copyWith(newPlacePromptsEnabled: enabled),
    );
  }

  Future<void> addNewsInterest(String interest) async {
    final cleanInterest = interest.trim();
    if (cleanInterest.isEmpty) return;

    final current = state.requireValue;
    final alreadyExists = current.newsInterests.any(
      (item) => item.toLowerCase() == cleanInterest.toLowerCase(),
    );
    if (alreadyExists) return;

    await _setNewsInterests([...current.newsInterests, cleanInterest]);
  }

  Future<void> removeNewsInterest(String interest) async {
    final current = state.requireValue;
    await _setNewsInterests(
      current.newsInterests.where((item) => item != interest).toList(),
    );
  }

  Future<void> _setNewsInterests(List<String> interests) async {
    await _writeSetting(DiarySettingsKeys.newsInterests, jsonEncode(interests));
    state = AsyncData(state.requireValue.copyWith(newsInterests: interests));
  }

  Future<void> _writeSetting(String name, String value) async {
    await _database.setSetting(name, value);
  }

  static List<String> _decodeNewsInterests(String? storedValue) {
    if (storedValue == null || storedValue.isEmpty) return const [];
    try {
      final decoded = jsonDecode(storedValue);
      if (decoded is! List<dynamic>) return const [];
      return decoded.whereType<String>().toList(growable: false);
    } on FormatException {
      return const [];
    }
  }

  static int _validHour(String? value) {
    final hour = int.tryParse(value ?? '');
    return hour != null && hour >= 0 && hour <= 23 ? hour : 20;
  }

  static int _validMinute(String? value) {
    final minute = int.tryParse(value ?? '');
    return minute != null && minute >= 0 && minute <= 59 ? minute : 0;
  }
}
