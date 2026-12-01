import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'diagnostic_log_service.dart';

/// Gets an eligible venue ID without putting the Google Places key on the phone.
class ReviewedVenueService {
  const ReviewedVenueService();

  Future<({String userId, String placeId})?> lookup({
    required double latitude,
    required double longitude,
    required double accuracyMetres,
  }) async {
    if (!accuracyMetres.isFinite ||
        accuracyMetres <= 0 ||
        accuracyMetres > 35) {
      await DiagnosticLogService.record(
        'notifications',
        'Skipped venue lookup because the location fix was imprecise',
      );
      return null;
    }
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) {
      await DiagnosticLogService.record(
        'notifications',
        'Skipped venue lookup because there was no signed-in user',
      );
      return null;
    }

    final functions = FirebaseFunctions.instanceFor(region: 'asia-south1');
    final result = await functions
        .httpsCallable(
          'lookupReviewedVenue',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 12)),
        )
        .call<Map<String, dynamic>>({
          'latitude': latitude,
          'longitude': longitude,
          'accuracyMetres': accuracyMetres,
        });
    final placeId = result.data['placeId'];
    if (FirebaseAuth.instance.currentUser?.uid != userId) {
      await DiagnosticLogService.record(
        'notifications',
        'Discarded venue lookup result after the signed-in user changed',
      );
      return null;
    }
    if (placeId is! String || placeId.isEmpty) {
      await DiagnosticLogService.record(
        'notifications',
        'Venue lookup returned no eligible place',
      );
      return null;
    }
    return (userId: userId, placeId: placeId);
  }
}
