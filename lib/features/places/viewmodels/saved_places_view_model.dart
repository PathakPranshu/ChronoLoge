import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../models/saved_place.dart';
import '../services/place_search_service.dart';

final placeSearchServiceProvider = Provider<PlaceSearchService>(
  (ref) => const PlaceSearchService(),
);

final savedPlacesProvider =
    AsyncNotifierProvider<SavedPlacesViewModel, List<SavedPlace>>(
      SavedPlacesViewModel.new,
    );

/// The signed-in account's saved places, like Home, Work and School.
class SavedPlacesViewModel extends AsyncNotifier<List<SavedPlace>> {
  @override
  Future<List<SavedPlace>> build() async {
    final rows = await ref.watch(trackingDatabaseProvider).getUserPlaces();
    return [for (final row in rows) ?SavedPlace.fromRow(row)];
  }

  Future<void> save(SavedPlace place) async {
    await ref
        .read(trackingDatabaseProvider)
        .saveUserPlace(
          id: place.id,
          name: place.name,
          category: place.kind.name,
          latitude: place.latitude,
          longitude: place.longitude,
          radiusMetres: place.radiusMetres,
          address: place.address,
        );
    ref.invalidateSelf();
    await future;
  }

  Future<void> delete(int id) async {
    await ref.read(trackingDatabaseProvider).deleteUserPlace(id);
    ref.invalidateSelf();
    await future;
  }
}
