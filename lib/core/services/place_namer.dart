import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';

import '../database/database_constants.dart';
import '../database/database_providers.dart';
import '../database/settings_database.dart';
import '../database/tracking_database.dart';
import 'diagnostic_log_service.dart';
import 'neighbourhood.dart';
import 'trip_transport.dart';

final placeNamerProvider = Provider(
  (ref) => PlaceNamer(
    ref.watch(trackingDatabaseProvider),
    ref.watch(settingsDatabaseProvider),
  ),
);

/// Names the places the user stops at, when "Neighbourhoods" is on in
/// Settings. Google names the place the user is at (with its description);
/// otherwise the phone's address lookup gives the area.
class PlaceNamer {
  const PlaceNamer(this._tracking, this._settings);

  final TrackingDatabase _tracking;
  final SettingsDatabase _settings;

  Future<bool> isEnabled() async =>
      // On unless the user turned it off.
      await _settings.getSetting(DiarySettingsKeys.landmarkRecognition) !=
      'false';

  /// The name for a stop, or null. [googleOnly] skips the area fallback, for
  /// spots that are already labelled with their area.
  Future<Neighbourhood?> name(
    double latitude,
    double longitude,
    double accuracy, {
    bool googleOnly = false,
  }) async {
    if (!await isEnabled()) return null;
    final google = await _askGoogle(latitude, longitude, accuracy);
    if (google != null || googleOnly) return google;
    return _areaName(latitude, longitude, accuracy);
  }

  /// Names a stay's place. Returns true when a name was saved.
  Future<bool> namePlace(
    int placeId,
    double lat,
    double lng,
    double accuracy,
  ) async {
    final found = await name(lat, lng, accuracy);
    return found != null && await _tracking.savePlaceName(placeId, found);
  }

  /// Names a location update where the user stood still.
  Future<bool> nameSnapshot(
    int id,
    double lat,
    double lng,
    double accuracy,
  ) async {
    final found = await name(lat, lng, accuracy, googleOnly: true);
    return found != null && await _tracking.saveSnapshotName(id, found);
  }

  /// Tries again for the day's stops that still have no name, e.g. when the
  /// phone was offline. Runs on pull-to-refresh and before a summary.
  Future<void> nameUnnamedStops(String date) async {
    if (!await isEnabled()) return;
    for (final stop in await _tracking.getUnnamedStops(date)) {
      final lat = (stop['latitude']! as num).toDouble();
      final lng = (stop['longitude']! as num).toDouble();
      final accuracy = (stop['accuracy']! as num).toDouble();
      if (stop['place_id'] case final int placeId) {
        await namePlace(placeId, lat, lng, accuracy);
      } else {
        await nameSnapshot(stop['snapshot_id']! as int, lat, lng, accuracy);
      }
    }
  }

  /// 'airport', 'station' or null for each point, and the airport's name
  /// where there is one. Empty lists when the check can't run (setting off,
  /// signed out or offline).
  Future<({List<String?> stops, List<String?> airports})> transitStops(
    List<TripPoint> points,
  ) async {
    const none = (stops: <String?>[], airports: <String?>[]);
    if (!await isEnabled() || FirebaseAuth.instance.currentUser == null) {
      await DiagnosticLogService.record(
        'tracking',
        'Transit stop check skipped: Neighbourhoods off or signed out',
      );
      return none;
    }
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
          .httpsCallable(
            'findTransitStops',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 20)),
          )
          .call<Map<String, dynamic>>({
            'points': [
              for (final point in points)
                {'latitude': point.latitude, 'longitude': point.longitude},
            ],
          });
      final stops = [for (final stop in result.data['stops'] as List) stop];
      final airports = result.data['airports'] as List? ?? const [];
      return (
        stops: stops.cast<String?>(),
        airports: [
          for (var i = 0; i < stops.length; i++)
            i < airports.length ? airports[i] as String? : null,
        ],
      );
    } catch (error) {
      await DiagnosticLogService.record(
        'tracking',
        'Transit stop check failed',
        error: error,
      );
      return none;
    }
  }

  // Google only answers for precise fixes: a rough one could be any shop.
  Future<Neighbourhood?> _askGoogle(
    double lat,
    double lng,
    double accuracy,
  ) async {
    if (!(accuracy > 0 && accuracy <= 75)) return null;
    if (FirebaseAuth.instance.currentUser == null) return null;
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
          .httpsCallable('identifyPlace')
          .call<Map<String, dynamic>>({
            'latitude': lat,
            'longitude': lng,
            'accuracyMetres': accuracy,
          });
      final place = result.data['place'];
      if (place is! Map || (place['name'] ?? '') == '') return null;
      return Neighbourhood(
        name: place['name'] as String,
        level: NeighbourhoodLevel.landmark,
        description: (place['summary'] ?? place['typeLabel'] ?? '') as String,
      );
    } catch (error) {
      // Offline or over the daily limit: try again later.
      await DiagnosticLogService.record(
        'tracking',
        'Place naming failed',
        error: error,
      );
      return null;
    }
  }

  // The district when the fix is good enough to tell, otherwise the city.
  Future<Neighbourhood?> _areaName(
    double lat,
    double lng,
    double accuracy,
  ) async {
    try {
      final places = await Geocoding()
          .placemarkFromCoordinates(lat, lng)
          .timeout(const Duration(seconds: 5));
      final district = places.firstOrNull?.subLocality?.trim() ?? '';
      final city = places.firstOrNull?.locality?.trim() ?? '';
      if (accuracy <= 120 && district.isNotEmpty && district != city) {
        return Neighbourhood(
          name: district,
          level: NeighbourhoodLevel.neighbourhood,
        );
      }
      if (city.isNotEmpty) {
        return Neighbourhood(name: city, level: NeighbourhoodLevel.city);
      }
    } catch (_) {
      // No network: the stop keeps its plain address label.
    }
    return null;
  }
}
