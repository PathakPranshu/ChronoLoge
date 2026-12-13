import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/constants/media_constants.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/database/database_constants.dart';
import '../../../core/database/diary_database.dart';
import '../../../core/database/settings_database.dart';
import '../../../core/database/tracking_database.dart';
import '../../../core/models/timeline_item.dart';
import '../../../core/services/neighbourhood.dart';
import '../../../core/services/place_namer.dart';
import '../../../core/services/media_encryption_provider.dart';
import '../../../core/services/media_encryption_service.dart';
import '../../../core/services/weather_location_service.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/utils/file_helpers.dart';
import '../../places/services/place_search_service.dart';
import '../../settings/models/app_settings.dart';
import '../../settings/viewmodels/settings_view_model.dart';

final todayViewModelProvider =
    AsyncNotifierProvider<TodayViewModel, TodayState>(TodayViewModel.new);

/// Everything the Today page needs to draw itself.
class TodayState {
  const TodayState({
    required this.dateKey,
    required this.dateLabel,
    required this.title,
    required this.text,
    this.richText,
    required this.mood,
    required this.imageLocations,
    required this.voiceMemoLocations,
    required this.timelineItems,
    this.isAutomaticMode = true,
    this.locationLabel = 'Finding your location...',
    this.weatherLabel = 'Loading weather...',
    this.latitude,
    this.longitude,
    this.weatherContext,
    this.currentStaySince,
    this.isSavingText = false,
    this.isPickingImages = false,
    this.isAddingSnippet = false,
  });

  final String dateKey;
  final String dateLabel;
  final String title;
  final String text;
  final String? richText;
  final String mood;
  final List<String> imageLocations;
  final List<String> voiceMemoLocations;
  final List<TimelineItem> timelineItems;
  final bool isAutomaticMode;
  final String locationLabel;
  final String weatherLabel;
  final double? latitude;
  final double? longitude;
  final WeatherLocation? weatherContext;
  final DateTime? currentStaySince;
  final bool isSavingText;
  final bool isPickingImages;
  final bool isAddingSnippet;

  TodayState copyWith({
    String? title,
    String? text,
    String? richText,
    String? mood,
    bool? isAutomaticMode,
    String? locationLabel,
    String? weatherLabel,
    double? latitude,
    double? longitude,
    WeatherLocation? weatherContext,
    bool? isSavingText,
    bool? isPickingImages,
    bool? isAddingSnippet,
  }) {
    return TodayState(
      dateKey: dateKey,
      dateLabel: dateLabel,
      title: title ?? this.title,
      text: text ?? this.text,
      richText: richText ?? this.richText,
      mood: mood ?? this.mood,
      imageLocations: imageLocations,
      voiceMemoLocations: voiceMemoLocations,
      timelineItems: timelineItems,
      isAutomaticMode: isAutomaticMode ?? this.isAutomaticMode,
      locationLabel: locationLabel ?? this.locationLabel,
      weatherLabel: weatherLabel ?? this.weatherLabel,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      weatherContext: weatherContext ?? this.weatherContext,
      currentStaySince: currentStaySince,
      isSavingText: isSavingText ?? this.isSavingText,
      isPickingImages: isPickingImages ?? this.isPickingImages,
      isAddingSnippet: isAddingSnippet ?? this.isAddingSnippet,
    );
  }
}

/// Handles actions from the Today page and keeps TodayState up to date.
class TodayViewModel extends AsyncNotifier<TodayState> {
  static const _mediaEncryptionMigrationSetting =
      'media_encryption_migrated_v1';

  final ImagePicker _imagePicker = ImagePicker();
  final WeatherLocationService _weatherLocationService =
      const WeatherLocationService();

  DiaryDatabase get _database => ref.read(diaryDatabaseProvider);
  TrackingDatabase get _trackingDatabase => ref.read(trackingDatabaseProvider);
  MediaEncryptionService get _mediaEncryption =>
      ref.read(mediaEncryptionServiceProvider);

  @override
  Future<TodayState> build() async {
    final today = DateTime.now();
    final dateKey = formatDateKey(today);
    final settingsDatabase = ref.watch(settingsDatabaseProvider);
    final temperatureUnit = ref.watch(
      settingsViewModelProvider.select(
        (settings) =>
            settings.value?.temperatureUnit ?? TemperatureUnit.celsius,
      ),
    );
    await _recoverLostImages(dateKey);
    await _encryptLegacyMedia(settingsDatabase);
    final todayState = await _loadToday(dateKey, today);
    final storedMode = await settingsDatabase.getSetting(
      DiarySettingsKeys.mode,
    );
    unawaited(_loadWeatherAfterBuild(dateKey, temperatureUnit));
    ref.onDispose(() => _trackingRefresh?.cancel());
    return todayState.copyWith(isAutomaticMode: storedMode != 'manual');
  }

  Timer? _trackingRefresh;
  DateTime? _weatherLoadedAt;

  /// The tracker recorded something new. Rebuilding the whole page (a GPS
  /// fix, a weather request, every query) for each point made the app
  /// stutter, so this waits a moment (a departure and the next place usually
  /// arrive together), reloads only the day's entries, and refreshes the
  /// weather banner only when it is a few minutes old or the user has moved
  /// somewhere else.
  void refreshAfterTracking() {
    _trackingRefresh?.cancel();
    _trackingRefresh = Timer(const Duration(seconds: 1), () async {
      if (!ref.mounted) return;
      final current = state.value;
      final today = formatDateKey(DateTime.now());
      if (current == null || current.dateKey != today) {
        ref.invalidateSelf(); // Not loaded yet, or a new day began.
        return;
      }
      await _reloadEntry(today);
      final weatherAge = DateTime.now().difference(
        _weatherLoadedAt ?? DateTime(0),
      );
      if (ref.mounted &&
          (weatherAge > const Duration(minutes: 5) ||
              await _movedFromBanner(today))) {
        final unit = ref.read(settingsViewModelProvider).value?.temperatureUnit;
        await _loadWeatherAfterBuild(today, unit ?? TemperatureUnit.celsius);
      }
    });
  }

  // Whether the latest tracked location is somewhere else than the banner
  // shows (220 m, the distance that counts as leaving a place), so the
  // banner follows the user to a new place without waiting 5 minutes.
  Future<bool> _movedFromBanner(String dateKey) async {
    final latitude = state.value?.latitude;
    final longitude = state.value?.longitude;
    final latest = await _database.getLatestTimelineLocation(dateKey);
    if (latest == null) return false;
    if (latitude == null || longitude == null) return true;
    return Geolocator.distanceBetween(
          latitude,
          longitude,
          latest.latitude,
          latest.longitude,
        ) >
        220;
  }

  Future<void> saveManualContent({
    required String title,
    required String text,
    required String dateKey,
    String? richText,
  }) async {
    final current = state.value;
    if (current == null || current.dateKey != dateKey) {
      await _database.changeManualContent(
        dateKey,
        title: title.trim(),
        textData: text,
        richText: richText,
      );
      return;
    }
    state = AsyncData(
      current.copyWith(
        title: title,
        text: text,
        richText: richText,
        isSavingText: true,
      ),
    );
    try {
      await _database.changeManualContent(
        current.dateKey,
        title: title.trim(),
        textData: text,
        richText: richText,
      );
      final latest = state.value;
      if (latest == null || latest.dateKey != dateKey) return;
      state = AsyncData(
        latest.copyWith(
          richText: richText,
          title: title.trim(),
          text: text,
          isSavingText: false,
        ),
      );
    } catch (_) {
      state = AsyncData(state.requireValue.copyWith(isSavingText: false));
      rethrow;
    }
  }

  Future<void> addSnippet({
    required DateTime occurredAt,
    required String text,
    required String mood,
    required List<XFile> images,
    required List<String> voiceMemoLocations,
    required String locationLabel,
    required String weatherLabel,
    ChosenPlace? place,
  }) async {
    final current = state.requireValue;
    if (current.isAddingSnippet) return;

    state = AsyncData(current.copyWith(isAddingSnippet: true));
    final storedImages = <String>[];
    var savedToDatabase = false;
    try {
      storedImages.addAll(await _copySnippetImages(current.dateKey, images));
      await _mediaEncryption.encryptFiles(voiceMemoLocations);
      // A note moved to an earlier time gets the place and weather recorded
      // then, not where the user is now.
      final earlier =
          DateTime.now().difference(occurredAt) >= const Duration(minutes: 1)
          ? await _database.timelineContextAt(current.dateKey, occurredAt)
          : null;
      // A place the user picked wins over where the phone thought they were.
      final locationSnapshotId = place != null
          ? await _saveChosenPlace(occurredAt, place)
          : earlier != null
          ? earlier.locationSnapshotId
          : await _saveLocationSnapshot(current, occurredAt, locationLabel);
      final weatherSnapshotId = earlier != null
          ? earlier.weatherSnapshotId
          : await _saveWeatherSnapshot(current, weatherLabel);
      await _database.addTimelineItem(
        current.dateKey,
        occurredAt: occurredAt,
        textData: text.trim(),
        mood: mood,
        media: _mediaInputs(storedImages, voiceMemoLocations),
        locationSnapshotId: locationSnapshotId,
        weatherSnapshotId: weatherSnapshotId,
      );
      savedToDatabase = true;
      await _reloadEntry(current.dateKey);
    } catch (_) {
      if (!savedToDatabase) {
        for (final location in [...storedImages, ...voiceMemoLocations]) {
          await deleteFileIfPresent(location);
        }
      }
      final latest = state.value;
      if (latest != null) {
        state = AsyncData(latest.copyWith(isAddingSnippet: false));
      }
      rethrow;
    }
  }

  // Looks up the original snippet even when its date is no longer Today.
  Future<TimelineItem?> findSnippet(String dateKey, int itemId) async {
    final rows = await _database.getTimelineItems(dateKey, itemId: itemId);
    if (rows.isEmpty) return null;
    return TimelineItem.fromRow(rows.single, todayDateKey: dateKey);
  }

  Future<void> updateSnippet({
    required TimelineItem original,
    required DateTime occurredAt,
    required String text,
    required String mood,
    required List<String> retainedImageLocations,
    required List<XFile> newImages,
    required List<String> retainedVoiceMemoLocations,
    required List<String> newVoiceMemoLocations,
    ChosenPlace? place,
  }) async {
    await future;
    final current = state.requireValue;
    if (current.isAddingSnippet) {
      await deleteFilesIfPresent(newVoiceMemoLocations);
      throw StateError('Another snippet is being saved.');
    }

    state = AsyncData(current.copyWith(isAddingSnippet: true));
    final copiedImages = <String>[];
    var savedToDatabase = false;
    try {
      copiedImages.addAll(
        await _copySnippetImages(original.dateKey, newImages),
      );
      await _mediaEncryption.encryptFiles(newVoiceMemoLocations);
      final finalImages = [...retainedImageLocations, ...copiedImages];
      final finalVoiceMemos = [
        ...retainedVoiceMemoLocations,
        ...newVoiceMemoLocations,
      ];
      // A note moved to another time takes the place and weather from then.
      final moved = !original.isAutomatic && occurredAt != original.occurredAt;
      await _database.updateTimelineItem(
        original.id,
        date: original.dateKey,
        text: text.trim(),
        isAutomatic: original.isAutomatic,
        mood: mood,
        media: _mediaInputs(finalImages, finalVoiceMemos),
        movedTo: moved ? occurredAt : null,
      );
      if (place != null) await _changeLocation(original, occurredAt, place);
      savedToDatabase = true;

      final removedLocations = <String>[
        ...original.imageLocations.where(
          (location) => !retainedImageLocations.contains(location),
        ),
        ...original.voiceMemoLocations.where(
          (location) => !retainedVoiceMemoLocations.contains(location),
        ),
      ];
      for (final location in removedLocations) {
        await deleteFileIfPresent(location);
      }
      if (state.value?.dateKey == original.dateKey) {
        await _reloadEntry(original.dateKey);
      }
    } catch (_) {
      if (!savedToDatabase) {
        for (final location in [...copiedImages, ...newVoiceMemoLocations]) {
          await deleteFileIfPresent(location);
        }
      }
      rethrow;
    } finally {
      final latest = state.value;
      if (latest != null && latest.isAddingSnippet) {
        state = AsyncData(latest.copyWith(isAddingSnippet: false));
      }
    }
  }

  // Deletes one timeline item, or every update in a grouped stay card.
  Future<void> deleteSnippets(List<TimelineItem> items) async {
    final current = state.requireValue;
    try {
      for (final item in items) {
        await _database.deleteTimelineItem(item.id, current.dateKey);
        for (final location in [
          ...item.imageLocations,
          ...item.voiceMemoLocations,
        ]) {
          await deleteFileIfPresent(location);
        }
      }
    } finally {
      await _reloadEntry(current.dateKey);
    }
  }

  Future<void> setMood(String mood) async {
    final current = state.requireValue;
    await _database.changeMood(current.dateKey, mood);
    state = AsyncData(state.requireValue.copyWith(mood: mood));
  }

  Future<void> setAutomaticMode(bool isAutomatic) async {
    final settings = ref.read(settingsDatabaseProvider);
    final value = isAutomatic ? 'auto' : 'manual';
    await settings.setSetting(DiarySettingsKeys.mode, value);
    state = AsyncData(
      state.requireValue.copyWith(isAutomaticMode: isAutomatic),
    );
  }

  Future<List<String>> pickImages() async {
    final current = state.requireValue;
    if (current.isPickingImages) return [];

    state = AsyncData(current.copyWith(isPickingImages: true));
    try {
      final images = await _imagePicker.pickMultiImage(
        maxWidth: diaryImageMaxDimension,
        maxHeight: diaryImageMaxDimension,
        imageQuality: diaryImageQuality,
        limit: 10,
        requestFullMetadata: false,
      );
      return await _storePickedImages(current.dateKey, images);
    } finally {
      await _reloadEntry(current.dateKey);
    }
  }

  Future<void> deleteImage(String imageLocation) async {
    final current = state.requireValue;
    await _database.deleteImage(current.dateKey, imageLocation);
    await deleteFileIfPresent(imageLocation);
    await _reloadEntry(current.dateKey);
  }

  Future<void> deleteVoiceMemo(String audioLocation) async {
    final current = state.requireValue;
    await _database.deleteVoiceMemo(current.dateKey, audioLocation);
    await deleteFileIfPresent(audioLocation);
    await _reloadEntry(current.dateKey);
  }

  Future<void> addVoiceMemo(String audioLocation) async {
    final current = state.requireValue;
    try {
      await _mediaEncryption.encryptFile(audioLocation);
      await _database.addVoiceMemo(current.dateKey, audioLocation);
    } catch (_) {
      await deleteFileIfPresent(audioLocation);
      rethrow;
    }
    await _reloadEntry(current.dateKey);
  }

  void refresh() => ref.invalidateSelf();

  Future<void> refreshNeighbourhoods() async {
    final date = state.requireValue.dateKey;
    await ref.read(placeNamerProvider).nameUnnamedStops(date);
    if (ref.mounted && state.value?.dateKey == date) await _reloadEntry(date);
  }

  Future<void> _encryptLegacyMedia(SettingsDatabase settingsDatabase) async {
    if (await settingsDatabase.getSetting(_mediaEncryptionMigrationSetting) ==
        'true') {
      return;
    }
    await _mediaEncryption.encryptFiles(await _database.getAllMediaLocations());
    await settingsDatabase.setSetting(_mediaEncryptionMigrationSetting, 'true');
  }

  Future<void> _reloadEntry(String dateKey) async {
    final refreshed = await _loadToday(dateKey, DateTime.now());
    // Read after loading, so edits made meanwhile (like saving) are kept.
    final current = state.value;
    if (!ref.mounted || current == null) return;
    state = AsyncData(
      refreshed.copyWith(
        locationLabel: current.locationLabel,
        weatherLabel: current.weatherLabel,
        latitude: current.latitude,
        longitude: current.longitude,
        weatherContext: current.weatherContext,
        isAutomaticMode: current.isAutomaticMode,
        isSavingText: current.isSavingText,
      ),
    );
  }

  Future<TodayState> _loadToday(String dateKey, DateTime date) async {
    final entry = await _database.getEntry(dateKey, readOnly: true);
    final timelineRows = await _database.getTimelineItems(dateKey);
    final activeVisit = await _trackingDatabase.getActiveVisit();
    final activeTrip = activeVisit == null
        ? await _trackingDatabase.getActiveTrip()
        : null;
    final activeArrival = DateTime.tryParse(
      activeVisit?[VisitsTable.arrivedAt] as String? ?? '',
    );
    final movedSinceArrival =
        activeArrival != null &&
        timelineRows.any((row) {
          if (row['event_type'] !=
              DiaryTimelineItemsTable.locationChangeEvent) {
            return false;
          }
          final movedAt = DateTime.tryParse(
            row['occurred_at'] as String? ?? '',
          );
          return movedAt?.isAfter(activeArrival) ?? false;
        });
    final currentStaySince = activeVisit == null
        ? activeTrip == null
              ? _stayStartFromTimeline(timelineRows)
              : null
        : movedSinceArrival
        ? null
        : activeArrival?.toLocal();
    final images = (entry?['images_loc'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toList(growable: false);
    final voiceMemos = (entry?['voice_memos_loc'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toList(growable: false);
    final timelineMedia = timelineRows.expand(
      (row) => (row['media'] as List<Object?>? ?? const [])
          .whereType<Map<String, Object?>>()
          .map((media) => media['location'])
          .whereType<String>(),
    );
    await _mediaEncryption.encryptFiles([
      ...images,
      ...voiceMemos,
      ...timelineMedia,
    ]);

    return TodayState(
      dateKey: dateKey,
      dateLabel: formatFriendlyDate(date),
      title: entry?['title'] as String? ?? '',
      richText: entry?['rich_text'] as String?,
      text: entry?['text_data'] as String? ?? '',
      mood: entry?['mood'] as String? ?? '',
      imageLocations: images,
      voiceMemoLocations: voiceMemos,
      currentStaySince: currentStaySince,
      timelineItems: timelineRows
          .map((row) => TimelineItem.fromRow(row, todayDateKey: dateKey))
          .toList(growable: false),
    );
  }

  // Uses today's latest arrival or baseline until movement is detected.
  DateTime? _stayStartFromTimeline(List<DiaryEntryMap> rows) {
    for (final row in rows.reversed) {
      final eventType = row['event_type'] as String? ?? '';
      if (eventType == 'departure' ||
          eventType == DiaryTimelineItemsTable.locationChangeEvent) {
        return null;
      }
      if (eventType == 'arrival' ||
          eventType == 'new_place' ||
          eventType == 'day_baseline') {
        return DateTime.tryParse(row['occurred_at'] as String? ?? '')
            ?.toLocal();
      }
    }
    return null;
  }

  Future<void> _loadWeatherAfterBuild(
    String dateKey,
    TemperatureUnit temperatureUnit,
  ) async {
    await Future<void>.delayed(Duration.zero);
    _weatherLoadedAt = DateTime.now();
    final weatherLocation = await _weatherLocationService.loadCurrent(
      useFahrenheit: temperatureUnit == TemperatureUnit.fahrenheit,
    );
    var label = namedLocationLabel(weatherLocation.location);
    final latitude = weatherLocation.latitude;
    final longitude = weatherLocation.longitude;
    if (label.isEmpty && latitude != null && longitude != null) {
      final recorded = await _database.getLatestTimelineLocation(dateKey);
      if (recorded != null &&
          Geolocator.distanceBetween(
                latitude,
                longitude,
                recorded.latitude,
                recorded.longitude,
              ) <=
              80) {
        label = namedLocationLabel(recorded.label);
      }
    }
    final current = state.value;
    if (current == null || current.dateKey != dateKey) return;
    state = AsyncData(
      current.copyWith(
        locationLabel: label.isEmpty ? 'Location not named yet' : label,
        weatherLabel: weatherLocation.weather,
        latitude: weatherLocation.latitude,
        longitude: weatherLocation.longitude,
        weatherContext: weatherLocation,
      ),
    );
  }

  Future<void> _recoverLostImages(String dateKey) async {
    if (!Platform.isAndroid) return;

    final lostData = await _imagePicker.retrieveLostData();
    final images = lostData.files;
    if (!lostData.isEmpty && images != null && images.isNotEmpty) {
      await _storePickedImages(dateKey, images);
    }
  }

  Future<List<String>> _storePickedImages(
    String dateKey,
    List<XFile> images,
  ) async {
    final picked = <String>[];
    await for (final destination in _mediaEncryption.storeDiaryImages(
      dateKey,
      images,
    )) {
      try {
        await _database.addImage(dateKey, destination);
        picked.add(destination);
      } catch (_) {
        await deleteFileIfPresent(destination);
        rethrow;
      }
    }
    return picked;
  }

  Future<List<String>> _copySnippetImages(
    String dateKey,
    List<XFile> images,
  ) async {
    final storedLocations = <String>[];
    try {
      await for (final destination in _mediaEncryption.storeDiaryImages(
        dateKey,
        images,
        forSnippet: true,
      )) {
        storedLocations.add(destination);
      }
      return storedLocations;
    } catch (_) {
      await deleteFilesIfPresent(storedLocations);
      rethrow;
    }
  }

  // Corrects where an item happened. An automatic stop renames its place, so
  // every card there (arrived, left, Day started) and its photo change too;
  // a note or a passing update just takes the picked place.
  Future<void> _changeLocation(
    TimelineItem item,
    DateTime occurredAt,
    ChosenPlace place,
  ) async {
    final placeId = item.placeId;
    if (item.isAutomatic && placeId != null) {
      final corrected = await _trackingDatabase.correctPlace(
        placeId,
        name: _chosenName(place),
        latitude: place.latitude,
        longitude: place.longitude,
        googlePlaceId: place.googlePlaceId,
      );
      if (corrected) return;
    }
    final snapshotId = await _saveChosenPlace(occurredAt, place);
    await _database.setTimelineItemLocation(item.id, snapshotId);
  }

  Future<int> _saveChosenPlace(DateTime occurredAt, ChosenPlace place) =>
      _trackingDatabase.addLocationSnapshot(
        recordedAt: occurredAt,
        latitude: place.latitude,
        longitude: place.longitude,
        locationLabel: place.name,
        neighbourhood: _chosenName(place),
        googlePlaceId: place.googlePlaceId,
      );

  Neighbourhood _chosenName(ChosenPlace place) => Neighbourhood(
    name: place.name,
    level: NeighbourhoodLevel.landmark,
    description: place.address,
  );

  // Saves the location shown in the snippet dialog as a permanent snapshot.
  Future<int?> _saveLocationSnapshot(
    TodayState current,
    DateTime occurredAt,
    String locationLabel,
  ) async {
    final latitude = current.latitude;
    final longitude = current.longitude;
    if (latitude == null || longitude == null) return null;

    final cleanLabel = _usableContextLabel(locationLabel);
    final fallbackLabel =
        '${latitude.toStringAsFixed(4)}, '
        '${longitude.toStringAsFixed(4)}';
    return _trackingDatabase.addLocationSnapshot(
      recordedAt: occurredAt,
      latitude: latitude,
      longitude: longitude,
      locationLabel: cleanLabel.isEmpty ? fallbackLabel : cleanLabel,
    );
  }

  // Saves the current structured weather data and its display label.
  Future<int?> _saveWeatherSnapshot(
    TodayState current,
    String weatherLabel,
  ) async {
    final latitude = current.latitude;
    final longitude = current.longitude;
    final weather = current.weatherContext?.snapshot;
    if (latitude == null || longitude == null || weather == null) return null;

    return _trackingDatabase.addWeatherSnapshot(
      weather,
      latitude: latitude,
      longitude: longitude,
      label: _usableContextLabel(weatherLabel),
    );
  }

  // Converts image and audio paths into the generic database media format.
  List<DiaryMediaInput> _mediaInputs(
    List<String> imageLocations,
    List<String> voiceMemoLocations,
  ) {
    return [
      for (final location in imageLocations)
        DiaryMediaInput(location: location, type: DiaryMediaTable.imageType),
      for (final location in voiceMemoLocations)
        DiaryMediaInput(
          location: location,
          type: DiaryMediaTable.voiceMemoType,
        ),
    ];
  }

  String _usableContextLabel(String label) {
    const unavailable = {
      'Finding your location...',
      'Loading weather...',
      'Location unavailable',
      'Location not named yet',
      'Weather unavailable',
      'Location permission needed',
      'Location is turned off',
    };
    return unavailable.contains(label) ? '' : namedLocationLabel(label);
  }
}
