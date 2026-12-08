import 'dart:convert';

enum NeighbourhoodLevel { landmark, neighbourhood, city, region }

/// The name of a stop: a named place from Google (a landmark, shop, school…)
/// or, when Google has none, the area from the phone's address lookup.
class Neighbourhood {
  const Neighbourhood({
    required this.name,
    required this.level,
    this.description = '',
  });

  final String name;
  final NeighbourhoodLevel level;
  final String description;

  bool get isLandmark => level == NeighbourhoodLevel.landmark;

  String encode() => jsonEncode({
    'name': name,
    'level': level.name,
    'description': description,
  });

  static Neighbourhood? decode(Object? value) {
    if (value is! String || value.isEmpty) return null;
    try {
      final map = jsonDecode(value) as Map<String, dynamic>;
      final name = map['name'] as String? ?? '';
      if (name.isEmpty) return null;
      return Neighbourhood(
        name: name,
        level: NeighbourhoodLevel.values.byName(map['level'] as String),
        description: map['description'] as String? ?? '',
      );
    } catch (_) {
      return null;
    }
  }
}
