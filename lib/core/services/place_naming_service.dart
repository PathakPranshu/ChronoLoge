import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'diagnostic_log_service.dart';

typedef NamedPlace = ({String name, String? typeLabel, bool large});

/// Names the business, building or landmark at a stop through Google Places,
/// without putting the Places key on the phone.
class PlaceNamingService {
  const PlaceNamingService();

  static const maximumAccuracyMetres = 75.0;

  /// Returns null when there is no clear match or the lookup can't run.
  Future<NamedPlace?> identify({
    required double latitude,
    required double longitude,
    required double accuracyMetres,
  }) async {
    if (!accuracyMetres.isFinite ||
        accuracyMetres <= 0 ||
        accuracyMetres > maximumAccuracyMetres) {
      return null;
    }
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) return null;
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
          .httpsCallable(
            'identifyPlace',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 12)),
          )
          .call<Map<String, dynamic>>({
            'latitude': latitude,
            'longitude': longitude,
            'accuracyMetres': accuracyMetres,
          });
      if (FirebaseAuth.instance.currentUser?.uid != userId) return null;
      final place = result.data['place'];
      if (place is! Map) {
        await DiagnosticLogService.record(
          'neighbourhoods',
          'Google Places found no clear named place',
        );
        return null;
      }
      final name = (place['name'] as String? ?? '').trim();
      if (name.isEmpty) return null;
      final typeLabel = (place['typeLabel'] as String? ?? '').trim();
      await DiagnosticLogService.record(
        'neighbourhoods',
        'Google Places named the stop; type=${place['primaryType']}',
      );
      return (
        name: name,
        typeLabel: typeLabel.isEmpty ? null : typeLabel,
        large: place['large'] == true,
      );
    } catch (error) {
      // Quota, sign-in or network problems: the Wikimedia lookup still runs.
      await DiagnosticLogService.record(
        'neighbourhoods',
        'Google place naming unavailable (${error is FirebaseFunctionsException ? error.code : error.runtimeType})',
      );
      return null;
    }
  }
}
