import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

import '../database/database_constants.dart';
import '../database/database_providers.dart';
import '../database/settings_database.dart';
import '../database/tracking_database.dart';
import 'diagnostic_log_service.dart';
import 'neighbourhood.dart';
import 'place_naming_service.dart';
import 'wikimedia_neighbourhood_lookup.dart';

final landmarkRecognitionServiceProvider = Provider((ref) {
  return LandmarkRecognitionService(
    ref.watch(trackingDatabaseProvider),
    ref.watch(settingsDatabaseProvider),
  );
});

typedef _Area = ({String name, NeighbourhoodLevel level});

/// Looks up public context for a stop when the user has opted in.
class LandmarkRecognitionService {
  const LandmarkRecognitionService(this._tracking, this._settings);

  final TrackingDatabase _tracking;
  final SettingsDatabase _settings;
  static const _lookup = WikimediaNeighbourhoodLookup();
  static const _naming = PlaceNamingService();

  Future<bool> isEnabled() async =>
      await _settings.getSetting(DiarySettingsKeys.landmarkRecognition) ==
      'true';

  // Fills in context for saved stops when the timeline or draft is refreshed.
  Future<void> enrichLocationsForDay(String date) async {
    if (!await isEnabled()) return;
    final stops = await _tracking.getStopsWithoutNeighbourhood(date);
    await Future.wait([
      for (final stop in stops)
        nameStoppedLocation(
          stop[LocationSnapshotsTable.id]! as int,
          latitude: (stop[LocationSnapshotsTable.latitude]! as num).toDouble(),
          longitude: (stop[LocationSnapshotsTable.longitude]! as num)
              .toDouble(),
          accuracyMetres: (stop[LocationSamplesTable.accuracyMetres]! as num)
              .toDouble(),
        ),
    ]);
    final visits = await _tracking.getVisitsWithoutNeighbourhood(date);
    for (var start = 0; start < visits.length; start += 2) {
      await Future.wait([
        for (final visit in visits.skip(start).take(2)) _retryVisit(visit),
      ]);
    }
  }

  // A visit's centre averages its stationary fixes, so it is precise enough
  // to name the business or landmark when an earlier lookup failed.
  static const _visitCentreAccuracyMetres = 30.0;

  Future<bool> _retryVisit(Map<String, Object?> visit) {
    final latitude = (visit[VisitsTable.latitude]! as num).toDouble();
    final longitude = (visit[VisitsTable.longitude]! as num).toDouble();
    return nameVisit(
      visit[VisitsTable.id]! as int,
      latitude: latitude,
      longitude: longitude,
      accuracyMetres: _visitCentreAccuracyMetres,
      stayCentre: (latitude: latitude, longitude: longitude),
      knownLandmark: visit[VisitsTable.landmarkName] as String?,
    );
  }

  // A stationary fix can name a nearby place without claiming a visit.
  Future<bool> nameStoppedLocation(
    int snapshotId, {
    required double latitude,
    required double longitude,
    required double accuracyMetres,
  }) async {
    try {
      if (!await isEnabled()) return false;
      final context = await _contextForStop(
        latitude: latitude,
        longitude: longitude,
        accuracyMetres: accuracyMetres,
        stayCentre: null,
        knownLandmark: null,
        onlyLandmark: false,
        isNearby: true,
      );
      if (context == null || !await isEnabled()) return false;
      final saved = await _tracking.saveLocationNeighbourhood(
        snapshotId,
        context,
      );
      if (saved) {
        await DiagnosticLogService.record(
          'neighbourhoods',
          'Saved ${context.level.name} context for location update',
        );
      }
      return saved;
    } catch (error) {
      await DiagnosticLogService.record(
        'neighbourhoods',
        'Location update context unavailable (${error.runtimeType})',
      );
      return false;
    }
  }

  Future<bool> nameVisit(
    int visitId, {
    required double latitude,
    required double longitude,
    double? accuracyMetres,
    ({double latitude, double longitude})? stayCentre,
    String? knownLandmark,
    bool onlyLandmark = false,
  }) async {
    try {
      if (!await isEnabled()) return false;
      final profile = await _contextForStop(
        latitude: latitude,
        longitude: longitude,
        accuracyMetres: accuracyMetres,
        stayCentre: stayCentre,
        knownLandmark: knownLandmark,
        onlyLandmark: onlyLandmark,
      );
      if (profile == null || !await isEnabled()) return false;
      final saved = await _tracking.saveVisitNeighbourhood(visitId, profile);
      if (saved) {
        await DiagnosticLogService.record(
          'neighbourhoods',
          'Saved ${profile.level.name} context for visit',
        );
      }
      return saved;
    } catch (error) {
      await DiagnosticLogService.record(
        'neighbourhoods',
        'Place context unavailable (${error.runtimeType})',
      );
      return false;
    }
  }

  Future<Neighbourhood?> _contextForStop({
    required double latitude,
    required double longitude,
    required double? accuracyMetres,
    required ({double latitude, double longitude})? stayCentre,
    required String? knownLandmark,
    required bool onlyLandmark,
    bool isNearby = false,
  }) async {
    if (knownLandmark != null && knownLandmark.isNotEmpty) {
      final item = await _lookup.findNamedPlace(
        name: knownLandmark,
        level: NeighbourhoodLevel.landmark,
        latitude: latitude,
        longitude: longitude,
      );
      return item == null
          ? Neighbourhood(
              name: knownLandmark,
              level: NeighbourhoodLevel.landmark,
            )
          : await _profile(item, NeighbourhoodLevel.landmark);
    }

    if (accuracyMetres != null && (stayCentre != null || isNearby)) {
      // Google Places knows shops, cafés, schools, malls and government
      // buildings; Wikidata only knows notable landmarks.
      final named = await _namedByGoogle(latitude, longitude, accuracyMetres);
      if (named != null) return named;
      try {
        final landmark = await _lookup.findLandmark(
          latitude: latitude,
          longitude: longitude,
          accuracyMetres: accuracyMetres,
          stayCentre: stayCentre,
          maximumDistance: isNearby ? 40 : 65,
        );
        if (landmark != null) {
          return await _profile(landmark, NeighbourhoodLevel.landmark);
        }
      } catch (error) {
        await DiagnosticLogService.record(
          'neighbourhoods',
          'Landmark lookup unavailable (${error.runtimeType}); will retry',
        );
        // Saving the city now would stop this stop from ever being looked up
        // again, so leave it unnamed and let the next refresh retry it.
        rethrow;
      }
    }
    if (onlyLandmark) return null;

    final area = await _placemark(latitude, longitude);
    if (area == null) return null;
    final uncertainty =
        accuracyMetres != null && accuracyMetres.isFinite && accuracyMetres > 0
        ? accuracyMetres
        : 250.0;
    final corroborating =
        stayCentre == null ||
            Geolocator.distanceBetween(
                  latitude,
                  longitude,
                  stayCentre.latitude,
                  stayCentre.longitude,
                ) <=
                40
        ? area
        : await _placemark(stayCentre.latitude, stayCentre.longitude);
    final levels = _supportedAreas(area, corroborating, uncertainty);
    for (final candidate in levels) {
      try {
        final entity = await _lookup.findNamedPlace(
          name: candidate.name,
          level: candidate.level,
          latitude: latitude,
          longitude: longitude,
        );
        if (entity != null) return await _profile(entity, candidate.level);
      } catch (_) {
        // Keep a usable local label if the source for public details is down.
        break;
      }
    }

    final fallback = levels.firstOrNull;
    return fallback == null || isNearby
        ? null
        : Neighbourhood(name: fallback.name, level: fallback.level);
  }

  // Names the stop with Google Places, then adds Wikimedia's free description
  // and photo when the place is a notable landmark.
  Future<Neighbourhood?> _namedByGoogle(
    double latitude,
    double longitude,
    double accuracyMetres,
  ) async {
    final place = await _naming.identify(
      latitude: latitude,
      longitude: longitude,
      accuracyMetres: accuracyMetres,
    );
    if (place == null) return null;
    Neighbourhood? details;
    try {
      final item = await _lookup.findNamedPlace(
        name: place.name,
        level: NeighbourhoodLevel.landmark,
        latitude: latitude,
        longitude: longitude,
      );
      if (item != null) {
        details = await _profile(item, NeighbourhoodLevel.landmark);
      }
    } catch (_) {
      // The Google name is enough on its own.
    }
    final description = details?.description ?? '';
    return Neighbourhood(
      name: place.name,
      level: NeighbourhoodLevel.landmark,
      description: description.isNotEmpty ? description : place.typeLabel ?? '',
      photo: details?.photo,
    );
  }

  Future<Placemark?> _placemark(double latitude, double longitude) async {
    final results = await Geocoding()
        .placemarkFromCoordinates(latitude, longitude)
        .timeout(const Duration(seconds: 5));
    return results.firstOrNull;
  }

  // Broadens the search when precision or nearby readings disagree.
  List<_Area> _supportedAreas(
    Placemark area,
    Placemark? corroborating,
    double uncertainty,
  ) {
    String? agreed(String? first, String? second) {
      final name = first?.trim() ?? '';
      if (name.isEmpty || name.toLowerCase() != second?.trim().toLowerCase()) {
        return null;
      }
      return name;
    }

    final district = agreed(area.subLocality, corroborating?.subLocality);
    final city = agreed(area.locality, corroborating?.locality);
    final region =
        agreed(
          area.subAdministrativeArea,
          corroborating?.subAdministrativeArea,
        ) ??
        agreed(area.administrativeArea, corroborating?.administrativeArea);
    return [
      if (uncertainty <= 120 &&
          district != null &&
          city != null &&
          district != city)
        (name: district, level: NeighbourhoodLevel.neighbourhood),
      if (uncertainty <= 1500 && city != null)
        (name: city, level: NeighbourhoodLevel.city),
      if (region != null) (name: region, level: NeighbourhoodLevel.region),
    ];
  }

  Future<Neighbourhood> _profile(
    WikidataPlace place,
    NeighbourhoodLevel level,
  ) async {
    NeighbourhoodPhoto? photo;
    try {
      photo = await _lookup.getPhoto(place.file);
    } catch (_) {
      // A sourced description is still useful when the photo is unavailable.
    }
    return Neighbourhood(
      name: place.name,
      level: level,
      description: place.description,
      photo: photo,
    );
  }
}
