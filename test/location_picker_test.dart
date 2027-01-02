import 'package:chronologe/features/places/services/place_search_service.dart';
import 'package:chronologe/features/places/viewmodels/saved_places_view_model.dart';
import 'package:chronologe/features/today/views/location_picker_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

class _Search extends PlaceSearchService {
  @override
  Future<List<PlaceSuggestion>> search(
    String query, {
    double? latitude,
    double? longitude,
  }) async => [
    for (var i = 1; i <= 5; i++)
      (placeId: 'mall-$i', title: 'Mall $i', subtitle: 'Bellary Road'),
  ];

  @override
  Future<FoundPlace?> locate(String placeId) async =>
      (latitude: 13.09, longitude: 77.59, address: 'Bellary Road');
}

void main() {
  testWidgets('every result can be reached while the keyboard is open', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(411, 914)
      ..devicePixelRatio = 1
      ..viewInsets = const FakeViewPadding(bottom: 310);
    addTearDown(tester.view.reset);
    ChosenPlace? chosen;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [placeSearchServiceProvider.overrideWithValue(_Search())],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => chosen = await showLocationPicker(
                context,
                currentName: 'Yelahanka New Town, Bengaluru',
                near: const LatLng(13.0893, 77.5939),
              ),
              child: const Text('Change location'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Change location'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Mall');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Mall 5'),
      60,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Mall 5'));
    await tester.pumpAndSettle();
    expect(chosen?.googlePlaceId, 'mall-5');
  });
}
