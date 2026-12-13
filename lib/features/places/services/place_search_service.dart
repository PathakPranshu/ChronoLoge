import 'package:cloud_functions/cloud_functions.dart';

typedef PlaceSuggestion = ({String placeId, String title, String subtitle});
typedef FoundPlace = ({double latitude, double longitude, String address});

/// A place the user picked to correct where they were.
typedef ChosenPlace = ({
  String? googlePlaceId,
  String name,
  String address,
  double latitude,
  double longitude,
});

/// Searches Google for a place to save, through the signed-in Cloud Function
/// so the Places key never ships in the app.
class PlaceSearchService {
  const PlaceSearchService();

  HttpsCallable get _function =>
      FirebaseFunctions.instanceFor(region: 'asia-south1').httpsCallable(
        'lookupReviewedVenue',
        options: HttpsCallableOptions(timeout: const Duration(seconds: 10)),
      );

  /// Places matching [query], nearest to [latitude]/[longitude] first when
  /// they're given.
  Future<List<PlaceSuggestion>> search(
    String query, {
    double? latitude,
    double? longitude,
  }) async {
    if (query.trim().length < 2) return const [];
    final result = await _function.call<Map<String, dynamic>>({
      'action': 'search',
      'query': query.trim(),
      'latitude': ?latitude,
      'longitude': ?longitude,
    });
    return [
      for (final item in (result.data['suggestions'] as List? ?? []))
        if (item case {
          'placeId': final String placeId,
          'title': final String title,
        })
          (
            placeId: placeId,
            title: title,
            subtitle: item['subtitle'] as String? ?? '',
          ),
    ];
  }

  /// Where a suggestion is, or null if Google has no location for it.
  Future<FoundPlace?> locate(String placeId) async {
    final result = await _function.call<Map<String, dynamic>>({
      'action': 'place',
      'placeId': placeId,
    });
    final place = result.data['place'];
    if (place is! Map) return null;
    final latitude = place['latitude'];
    final longitude = place['longitude'];
    if (latitude is! num || longitude is! num) return null;
    return (
      latitude: latitude.toDouble(),
      longitude: longitude.toDouble(),
      address: place['address'] as String? ?? '',
    );
  }
}
