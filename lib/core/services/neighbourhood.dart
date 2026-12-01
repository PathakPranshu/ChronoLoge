import 'dart:convert';

enum NeighbourhoodLevel { landmark, neighbourhood, city, region }

/// Public context for a stop or nearby location, kept at one geographic level.
class Neighbourhood {
  const Neighbourhood({
    required this.name,
    required this.level,
    this.description = '',
    this.photo,
  });

  final String name;
  final NeighbourhoodLevel level;
  final String description;
  final NeighbourhoodPhoto? photo;

  String encode() => jsonEncode({
    'name': name,
    'level': level.name,
    'description': description,
    'photo': photo?.toMap(),
  });

  static Neighbourhood? decode(Object? value) {
    if (value is! String || value.isEmpty) return null;
    try {
      final map = jsonDecode(value) as Map<String, dynamic>;
      final name = map['name'] as String;
      if (name.isEmpty) return null;
      return Neighbourhood(
        name: name,
        level: NeighbourhoodLevel.values.byName(map['level'] as String),
        description: map['description'] as String? ?? '',
        photo: NeighbourhoodPhoto.fromMap(map['photo']),
      );
    } catch (_) {
      return null;
    }
  }

  // Shows each public photo once on the day's timeline.
  static Set<int> photoIndexes(Iterable<Neighbourhood?> stops) {
    final photoSources = <String>{};
    final indexes = <int>{};
    for (final (index, stop) in stops.indexed) {
      final source = stop?.photo?.source;
      if (source != null && photoSources.add(source)) {
        indexes.add(index);
      }
    }
    return indexes;
  }
}

class NeighbourhoodPhoto {
  const NeighbourhoodPhoto._({
    required this.url,
    required this.source,
    required this.artist,
    required this.license,
    required this.licenseUrl,
  });

  final String url;
  final String source;
  final String artist;
  final String license;
  final String licenseUrl;

  Map<String, String> toMap() => {
    'url': url,
    'source': source,
    'artist': artist,
    'license': license,
    'licenseUrl': licenseUrl,
  };

  static NeighbourhoodPhoto? fromMap(Object? value) {
    if (value is! Map) return null;
    final url = value['url'];
    final source = value['source'];
    final artist = value['artist'];
    final license = value['license'];
    final licenseUrl = value['licenseUrl'];
    if (url is! String ||
        (!_hasHost(url, 'upload.wikimedia.org') &&
            !_hasHost(url, 'thumb.wikimedia.org')) ||
        source is! String ||
        !_hasHost(source, 'commons.wikimedia.org') ||
        artist is! String ||
        artist.isEmpty ||
        license is! String ||
        license.isEmpty ||
        licenseUrl is! String) {
      return null;
    }
    if (licenseUrl.isNotEmpty && !_hasHost(licenseUrl, 'creativecommons.org')) {
      return null;
    }
    return NeighbourhoodPhoto._(
      url: url,
      source: source,
      artist: artist,
      license: license,
      licenseUrl: licenseUrl,
    );
  }

  static bool _hasHost(String value, String host) {
    final uri = Uri.tryParse(value);
    return uri?.scheme == 'https' && uri?.host == host;
  }
}
