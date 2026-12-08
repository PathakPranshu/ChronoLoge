import 'package:chronologe/core/database/database_constants.dart';
import 'package:chronologe/features/places/models/saved_place.dart';
import 'package:chronologe/features/places/services/place_search_service.dart';
import 'package:chronologe/features/places/viewmodels/saved_places_view_model.dart';
import 'package:chronologe/features/places/views/saved_place_editor_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSearch extends PlaceSearchService {
  final queries = <String>[];

  @override
  Future<List<PlaceSuggestion>> search(
    String query, {
    double? latitude,
    double? longitude,
  }) async {
    queries.add(query);
    return [
      (placeId: 'office', title: 'Acme Office', subtitle: 'MG Road, Bengaluru'),
    ];
  }

  @override
  Future<FoundPlace?> locate(String placeId) async =>
      (latitude: 12.975, longitude: 77.605, address: 'MG Road, Bengaluru');
}

class _FakePlaces extends SavedPlacesViewModel {
  final saved = <SavedPlace>[];

  @override
  Future<List<SavedPlace>> build() async => saved;

  @override
  Future<void> save(SavedPlace place) async => saved.add(place);
}

void main() {
  testWidgets('saving Work from a Google search result', (tester) async {
    // A tall screen, so the whole page (map, size, save) is built at once.
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final search = _FakeSearch();
    final places = _FakePlaces();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          placeSearchServiceProvider.overrideWithValue(search),
          savedPlacesProvider.overrideWith(() => places),
        ],
        child: const MaterialApp(
          home: SavedPlaceEditorPage(kind: SavedPlaceKind.work),
        ),
      ),
    );
    await tester.pump();

    FilledButton saveButton() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save place'),
    );
    // Named "Work" already, but nowhere yet: nothing to save.
    expect(find.widgetWithText(TextField, 'Work'), findsOneWidget);
    expect(saveButton().onPressed, isNull);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search Google Maps'),
      'acme',
    );
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(search.queries, ['acme']);

    await tester.tap(find.text('Acme Office'));
    await tester.pump();
    await tester.pump();
    expect(saveButton().onPressed, isNotNull);

    await tester.ensureVisible(find.text('Save place'));
    await tester.tap(find.text('Save place'));
    await tester.pumpAndSettle();

    final place = places.saved.single;
    expect(place.kind, SavedPlaceKind.work);
    expect(place.name, 'Work');
    expect(place.latitude, 12.975);
    expect(place.address, 'MG Road, Bengaluru');
    expect(place.radiusMetres, SavedPlace.defaultRadiusMetres);
  });

  test('only user-saved places of a known kind are read back', () {
    Map<String, Object?> row(Object? category, int userNamed) => {
      PlacesTable.id: 1,
      PlacesTable.category: category,
      PlacesTable.isUserNamed: userNamed,
      PlacesTable.nameColumn: 'Home',
      PlacesTable.latitude: 1.0,
      PlacesTable.longitude: 2.0,
      PlacesTable.radiusMetres: 150.0,
      PlacesTable.address: null,
    };
    expect(SavedPlace.fromRow(row('home', 1))?.kind, SavedPlaceKind.home);
    expect(SavedPlace.fromRow(row('unknown', 1)), isNull);
    expect(SavedPlace.fromRow(row('home', 0)), isNull);
  });
}
