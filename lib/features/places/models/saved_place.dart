import '../../../core/database/database_constants.dart';

/// The kinds of place the user can save; stored as the place's category.
enum SavedPlaceKind {
  home('Home'),
  work('Work'),
  school('School'),
  custom('');

  const SavedPlaceKind(this.defaultName);

  /// The name a new place of this kind starts with; custom ones are named
  /// by the user.
  final String defaultName;

  static SavedPlaceKind? fromCategory(Object? category) =>
      values.where((kind) => kind.name == category).firstOrNull;
}

/// A place the user saved, like Home or Work. Visits and location updates
/// inside its radius are shown with its name.
class SavedPlace {
  const SavedPlace({
    this.id,
    required this.kind,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.radiusMetres = defaultRadiusMetres,
    this.address = '',
  });

  /// How far from the pin still counts as being there.
  static const defaultRadiusMetres = 150.0;
  static const radiusChoices = [100.0, 150.0, 300.0];

  final int? id;
  final SavedPlaceKind kind;
  final String name;
  final double latitude;
  final double longitude;
  final double radiusMetres;
  final String address;

  static SavedPlace? fromRow(Map<String, Object?> row) {
    final kind = SavedPlaceKind.fromCategory(row[PlacesTable.category]);
    if (kind == null || row[PlacesTable.isUserNamed] != 1) return null;
    return SavedPlace(
      id: row[PlacesTable.id] as int?,
      kind: kind,
      name: row[PlacesTable.nameColumn] as String? ?? '',
      latitude: (row[PlacesTable.latitude]! as num).toDouble(),
      longitude: (row[PlacesTable.longitude]! as num).toDouble(),
      radiusMetres: (row[PlacesTable.radiusMetres]! as num).toDouble(),
      address: row[PlacesTable.address] as String? ?? '',
    );
  }
}
