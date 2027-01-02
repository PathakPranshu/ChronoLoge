import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_constants.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/services/trip_motion_service.dart';
import '../../../core/utils/display_helpers.dart';
import '../../authentication/viewmodels/authentication_view_model.dart';
import '../models/app_settings.dart';

final settingsViewModelProvider =
    AsyncNotifierProvider<SettingsViewModel, AppSettings>(
      SettingsViewModel.new,
    );

// The display settings most screens need, so each page doesn't repeat how to
// read them (and the defaults while settings are still loading).
final use24HourProvider = Provider<bool>(
  (ref) =>
      ref.watch(settingsViewModelProvider).value?.timeFormat !=
      TimeFormat.hour12,
);
final useFahrenheitProvider = Provider<bool>(
  (ref) =>
      ref.watch(settingsViewModelProvider).value?.temperatureUnit ==
      TemperatureUnit.fahrenheit,
);
final useMilesProvider = Provider<bool>(
  (ref) =>
      ref.watch(settingsViewModelProvider).value?.distanceUnit ==
      DistanceUnit.miles,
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

  @override
  Future<AppSettings> build() async {
    final database = ref.watch(settingsDatabaseProvider);
    final userId = ref.watch(authenticatedUserProvider).value?.uid;
    final saved = await database.getAllSettings();

    // Automatic summaries are on unless the user turned them off: the first
    // time an account opens the app, summaries start from that day.
    var summariesEnabled = false;
    if (userId != null) {
      final key = DiarySettingsKeys.automaticSummaryStart(userId);
      if (!saved.containsKey(key)) {
        saved[key] = formatDateKey(DateTime.now());
        await database.setSetting(key, saved[key]!);
      }
      summariesEnabled = saved[key]!.isNotEmpty;
    }

    // Settings that are off until turned on, or on until turned off.
    bool isOn(String key) => saved[key] == 'true';
    bool isNotOff(String key) => saved[key] != 'false';
    int number(String key, {required int max, required int fallback}) {
      final value = int.tryParse(saved[key] ?? '');
      return value != null && value >= 0 && value <= max ? value : fallback;
    }

    return AppSettings(
      isDarkMode: saved[_themeKey] == 'dark',
      fontFamily: saved[_fontKey] ?? '',
      textScale: double.tryParse(saved[_textScaleKey] ?? '') ?? 1.0,
      accentColorValue:
          int.tryParse(saved[_accentKey] ?? '') ??
          AppSettings.defaultAccentColorValue,
      backupsEnabled: isOn(_backupsKey),
      newsInterests: _decodeNewsInterests(
        saved[DiarySettingsKeys.newsInterests],
      ),
      temperatureUnit: saved[_temperatureUnitKey] == 'fahrenheit'
          ? TemperatureUnit.fahrenheit
          : TemperatureUnit.celsius,
      distanceUnit: saved[_distanceUnitKey] == 'miles'
          ? DistanceUnit.miles
          : DistanceUnit.kilometers,
      timeFormat: saved[_timeFormatKey] == '12_hour'
          ? TimeFormat.hour12
          : TimeFormat.hour24,
      automaticTrackingEnabled: isNotOff(DiarySettingsKeys.automaticTracking),
      // Holds the moment motion access was granted, or '' when it is off.
      tripMotionEnabled:
          DateTime.tryParse(saved[DiarySettingsKeys.tripMotionStart] ?? '') !=
          null,
      cyclingDetectionEnabled: isOn(DiarySettingsKeys.cyclingDetection),
      landmarkRecognitionEnabled: isNotOff(
        DiarySettingsKeys.landmarkRecognition,
      ),
      automaticSummariesEnabled: summariesEnabled,
      healthIntegrationEnabled: isOn(_healthIntegrationKey),
      notificationsEnabled: isOn(_notificationsKey),
      dailyReminderEnabled: isNotOff(_dailyReminderKey),
      dailyReminderHour: number(_dailyReminderHourKey, max: 23, fallback: 20),
      dailyReminderMinute: number(
        _dailyReminderMinuteKey,
        max: 59,
        fallback: 0,
      ),
      photoPromptsEnabled: isNotOff(DiarySettingsKeys.photoPrompts),
      demoModeEnabled: isOn(DiarySettingsKeys.demoMode),
    );
  }

  // Saves one choice and shows it. The database comes first because the
  // tracking service reads it again as soon as the shown settings change.
  Future<void> _save(
    String key,
    Object value,
    AppSettings Function(AppSettings settings) change,
  ) async {
    await ref.read(settingsDatabaseProvider).setSetting(key, '$value');
    if (ref.mounted) state = AsyncData(change(state.requireValue));
  }

  // The same, but the control moves at once and goes back if saving fails.
  Future<void> _showThenSave(
    String key,
    Object value,
    AppSettings Function(AppSettings settings) change,
  ) async {
    final before = state.requireValue;
    state = AsyncData(change(before));
    try {
      await ref.read(settingsDatabaseProvider).setSetting(key, '$value');
    } catch (_) {
      if (ref.mounted) state = AsyncData(before);
      rethrow;
    }
  }

  // ---- Appearance and units ----

  Future<void> setDarkMode(bool enabled) => _showThenSave(
    _themeKey,
    enabled ? 'dark' : 'light',
    (settings) => settings.copyWith(isDarkMode: enabled),
  );

  Future<void> setFontFamily(String family) => _save(
    _fontKey,
    family,
    (settings) => settings.copyWith(fontFamily: family),
  );

  Future<void> setTextScale(double value) {
    // The slider moves in steps of 10%; rounding keeps values like 1.2
    // exact.
    final scale = (value * 10).round() / 10;
    return _showThenSave(
      _textScaleKey,
      scale,
      (settings) => settings.copyWith(textScale: scale),
    );
  }

  Future<void> setAccentColor(int colorValue) => _showThenSave(
    _accentKey,
    colorValue,
    (settings) => settings.copyWith(accentColorValue: colorValue),
  );

  Future<void> setTemperatureUnit(TemperatureUnit unit) => _save(
    _temperatureUnitKey,
    unit.name,
    (settings) => settings.copyWith(temperatureUnit: unit),
  );

  Future<void> setDistanceUnit(DistanceUnit unit) => _save(
    _distanceUnitKey,
    unit.name,
    (settings) => settings.copyWith(distanceUnit: unit),
  );

  Future<void> setTimeFormat(TimeFormat format) => _save(
    _timeFormatKey,
    format == TimeFormat.hour12 ? '12_hour' : '24_hour',
    (settings) => settings.copyWith(timeFormat: format),
  );

  // ---- Automatic diary ----

  Future<void> setAutomaticTrackingEnabled(bool enabled) => _showThenSave(
    DiarySettingsKeys.automaticTracking,
    enabled,
    (settings) => settings.copyWith(automaticTrackingEnabled: enabled),
  );

  // Off by default: bike pace looks like slow traffic, so without this
  // those trips are just "Moved". Turning it on also asks for the motion
  // sensor, which tells a bike from slow traffic far better than GPS speed.
  // Returns false when motion access is unavailable (GPS speed only then).
  Future<bool> setCyclingDetectionEnabled(bool enabled) async {
    await _save(
      DiarySettingsKeys.cyclingDetection,
      enabled,
      (settings) => settings.copyWith(cyclingDetectionEnabled: enabled),
    );
    return setTripMotionEnabled(enabled);
  }

  // Records when permission was granted so older motion history stays unread.
  Future<bool> setTripMotionEnabled(bool enabled) async {
    if (enabled && !await const TripMotionService().requestAccess()) {
      return false;
    }
    if (!ref.mounted) return false;
    await _save(
      DiarySettingsKeys.tripMotionStart,
      enabled ? DateTime.now().toUtc().toIso8601String() : '',
      (settings) => settings.copyWith(tripMotionEnabled: enabled),
    );
    return true;
  }

  // Whether stop coordinates may be sent to Google to name places.
  Future<void> setLandmarkRecognitionEnabled(bool enabled) => _save(
    DiarySettingsKeys.landmarkRecognition,
    enabled,
    (settings) => settings.copyWith(landmarkRecognitionEnabled: enabled),
  );

  Future<void> setAutomaticSummariesEnabled(bool enabled) async {
    final userId = ref.read(authenticatedUserProvider).value?.uid;
    if (userId == null) return;
    await _save(
      DiarySettingsKeys.automaticSummaryStart(userId),
      enabled ? formatDateKey(DateTime.now()) : '',
      // Another account may have signed in while this was saving.
      (settings) => ref.read(authenticatedUserProvider).value?.uid == userId
          ? settings.copyWith(automaticSummariesEnabled: enabled)
          : settings,
    );
  }

  Future<void> addNewsInterest(String interest) async {
    final topic = interest.trim();
    final interests = state.requireValue.newsInterests;
    final exists = interests.any(
      (item) => item.toLowerCase() == topic.toLowerCase(),
    );
    if (topic.isEmpty || exists) return;
    await _setNewsInterests([...interests, topic]);
  }

  Future<void> removeNewsInterest(String interest) => _setNewsInterests([
    ...state.requireValue.newsInterests.where((item) => item != interest),
  ]);

  Future<void> _setNewsInterests(List<String> interests) => _save(
    DiarySettingsKeys.newsInterests,
    jsonEncode(interests),
    (settings) => settings.copyWith(newsInterests: interests),
  );

  Future<void> setDemoModeEnabled(bool enabled) => _save(
    DiarySettingsKeys.demoMode,
    enabled,
    (settings) => settings.copyWith(demoModeEnabled: enabled),
  );

  // ---- Health, backups and notifications ----

  Future<void> setHealthIntegrationEnabled(bool enabled) => _save(
    _healthIntegrationKey,
    enabled,
    (settings) => settings.copyWith(healthIntegrationEnabled: enabled),
  );

  Future<void> setBackupsEnabled(bool enabled) => _showThenSave(
    _backupsKey,
    enabled,
    (settings) => settings.copyWith(backupsEnabled: enabled),
  );

  Future<void> setNotificationsEnabled(bool enabled) => _save(
    _notificationsKey,
    enabled,
    (settings) => settings.copyWith(notificationsEnabled: enabled),
  );

  Future<void> setDailyReminderEnabled(bool enabled) => _save(
    _dailyReminderKey,
    enabled,
    (settings) => settings.copyWith(dailyReminderEnabled: enabled),
  );

  Future<void> setDailyReminderTime({
    required int hour,
    required int minute,
  }) async {
    await _save(
      _dailyReminderHourKey,
      hour,
      (settings) => settings.copyWith(dailyReminderHour: hour),
    );
    await _save(
      _dailyReminderMinuteKey,
      minute,
      (settings) => settings.copyWith(dailyReminderMinute: minute),
    );
  }

  // Whether stops somewhere new may ask for a photo.
  Future<void> setPhotoPromptsEnabled(bool enabled) => _save(
    DiarySettingsKeys.photoPrompts,
    enabled,
    (settings) => settings.copyWith(photoPromptsEnabled: enabled),
  );

  static List<String> _decodeNewsInterests(String? storedValue) {
    try {
      final decoded = jsonDecode(storedValue ?? '[]');
      return decoded is List ? [...decoded.whereType<String>()] : const [];
    } on FormatException {
      return const [];
    }
  }
}
