import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import 'neighbourhood.dart';

typedef WikidataPlace = ({String name, String description, String? file});
typedef _LocatedPlace = ({WikidataPlace place, double distance});

/// Uses Wikidata for the place and Commons for a photo of that same item.
class WikimediaNeighbourhoodLookup {
  const WikimediaNeighbourhoodLookup({this.client});

  final http.Client? client;
  static const userAgent =
      'ChronoLoge/1.0 (https://github.com/PathakPranshu/ChronoLoge)';

  static const _landmarkTypes = {
    'Q863454', // Pier
    'Q194195', // Amusement park
    'Q1440476', // Lattice tower
    'Q1440300', // Observation tower
    'Q12518', // Tower
    'Q570116', // Tourist attraction
    'Q4989906', // Monument
    'Q839954', // Archaeological site
    'Q267596', // Ancient Greek temple
    'Q23413', // Castle
    'Q33506', // Museum
    'Q2977', // Cathedral
    'Q16970', // Church building
    'Q16560', // Palace
    'Q2114972', // Presidential palace
    // Notable buildings and venues; IDs checked against Wikidata.
    'Q30124446', // Legislative building (e.g. Vidhana Soudha)
    'Q16831714', // Government building
    'Q41176', // Building
    'Q24398318', // Religious building
    'Q44539', // Temple
    'Q842402', // Hindu temple
    'Q32815', // Mosque
    'Q3914', // School
    'Q3918', // University
    'Q11315', // Shopping center
    'Q483110', // Stadium
    'Q16917', // Hospital
    'Q22698', // Park
    'Q43501', // Zoo
    'Q1248784', // Airport
    'Q55488', // Railway station
    'Q1007870', // Art gallery
  };

  static const _neighbourhoodTypes = {'Q123705', 'Q253019', 'Q755574'};
  static const _cityTypes = {
    'Q515',
    'Q3957',
    'Q486972',
    'Q1549591',
    'Q532',
    'Q15284',
    'Q13218357',
    'Q13218391',
  };
  static const _regionTypes = {
    'Q28575',
    'Q56061',
    'Q15642541',
    'Q131427665',
    'Q1907114',
  };

  Future<WikidataPlace?> findLandmark({
    required double latitude,
    required double longitude,
    required double accuracyMetres,
    ({double latitude, double longitude})? stayCentre,
    double maximumDistance = 65,
  }) async {
    if (!latitude.isFinite ||
        latitude.abs() > 90 ||
        !longitude.isFinite ||
        longitude.abs() > 180 ||
        !accuracyMetres.isFinite ||
        accuracyMetres <= 0 ||
        accuracyMetres > 35) {
      return null;
    }
    final nearby = await _readJson('en.wikipedia.org', {
      'action': 'query',
      'generator': 'geosearch',
      'ggscoord':
          '${latitude.toStringAsFixed(5)}|${longitude.toStringAsFixed(5)}',
      'ggsradius': '150',
      // Dense sites can have many articles for rooms inside the same landmark.
      'ggslimit': '35',
      'prop': 'coordinates|pageprops',
      'ppprop': 'wikibase_item',
    });
    final coordinates = <String, Map>{};
    for (final page in nearby['query']?['pages'] as List? ?? const []) {
      final id = page['pageprops']?['wikibase_item'];
      final points = page['coordinates'] as List? ?? const [];
      if (id is String && points.isNotEmpty && points.first is Map) {
        coordinates[id] = points.first as Map;
      }
    }

    final entities = await _getEntities(coordinates.keys);
    final matches = <_LocatedPlace>[];
    final stayMatches = <_LocatedPlace>[];
    for (final entry in entities.entries) {
      final item = _place(entry.value, _landmarkTypes);
      if (item == null) continue;
      final point = coordinates[entry.key]!;
      matches.add((
        place: item,
        distance: _distance(latitude, longitude, point),
      ));
      if (stayCentre != null) {
        stayMatches.add((
          place: item,
          distance: _distance(stayCentre.latitude, stayCentre.longitude, point),
        ));
      }
    }
    final gap = accuracyMetres.clamp(15, 35).toDouble();
    final best = _clearMatch(
      matches,
      maximumDistance: maximumDistance,
      gap: gap,
    );
    if (stayCentre != null) {
      final stable = _clearMatch(stayMatches, maximumDistance: 80, gap: gap);
      if (stable != best) return null;
    }
    return best;
  }

  // Resolves a geocoded area name and checks its location before using its media.
  Future<WikidataPlace?> findNamedPlace({
    required String name,
    required NeighbourhoodLevel level,
    required double latitude,
    required double longitude,
  }) async {
    final response = await _readJson('www.wikidata.org', {
      'action': 'wbsearchentities',
      'search': name,
      'language': 'en',
      'limit': '6',
    });
    final ids = <String>[
      for (final result in response['search'] as List? ?? const [])
        if (result['id'] case final String id
            when _sameLabel(result['label'], name) ||
                _sameLabel(result['match']?['text'], name))
          id,
    ];
    final entities = await _getEntities(ids);
    final (types, maximumDistance, gap) = switch (level) {
      NeighbourhoodLevel.landmark => (_landmarkTypes, 150.0, 35.0),
      NeighbourhoodLevel.neighbourhood => (_neighbourhoodTypes, 4000.0, 700.0),
      NeighbourhoodLevel.city => (_cityTypes, 35000.0, 5000.0),
      NeighbourhoodLevel.region => (_regionTypes, 200000.0, 15000.0),
    };
    final matches = <_LocatedPlace>[];
    for (final entity in entities.values) {
      final item = _place(entity, types);
      if (item == null) continue;
      for (final coordinate in _claims(
        entity,
        'P625',
      ).whereType<Map>().take(1)) {
        if (coordinate['globe'] case final String globe
            when !globe.endsWith('/Q2')) {
          continue;
        }
        matches.add((
          place: item,
          distance: _distance(latitude, longitude, coordinate),
        ));
      }
    }
    return _clearMatch(matches, maximumDistance: maximumDistance, gap: gap);
  }

  Future<NeighbourhoodPhoto?> getPhoto(String? file) async {
    if (file == null) return null;
    final response = await _readJson('commons.wikimedia.org', {
      'action': 'query',
      'titles': 'File:$file',
      'prop': 'imageinfo',
      'iiprop': 'url|extmetadata|mime',
      'iiurlwidth': '640',
      'iiextmetadatafilter': 'Artist|LicenseShortName|LicenseUrl',
    });
    final pages = response['query']?['pages'] as List? ?? const [];
    if (pages.isEmpty) return null;
    final photos = pages.first['imageinfo'] as List? ?? const [];
    if (photos.isEmpty) return null;
    final photo = photos.first;
    if (!const {
      'image/jpeg',
      'image/png',
      'image/webp',
    }.contains(photo['mime'])) {
      return null;
    }
    final metadata = photo['extmetadata'];
    final license = metadata?['LicenseShortName']?['value'] as String? ?? '';
    final licenseUrl = (metadata?['LicenseUrl']?['value'] as String? ?? '')
        .replaceFirst(RegExp('^http:'), 'https:');
    final isPublicDomain = license == 'Public domain';
    if (!isPublicDomain &&
        !RegExp(r'^(CC BY(?:-SA)? |CC0)').hasMatch(license)) {
      return null;
    }
    if (!isPublicDomain && licenseUrl.isEmpty) return null;
    final artist = (metadata?['Artist']?['value'] as String? ?? '')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&amp;', '&')
        .trim();
    return NeighbourhoodPhoto.fromMap({
      'url': photo['thumburl'],
      'source': photo['descriptionurl'],
      'artist': artist.isEmpty && isPublicDomain ? 'Wikimedia Commons' : artist,
      'license': license,
      'licenseUrl': licenseUrl,
    });
  }

  Future<Map<String, dynamic>> _getEntities(Iterable<String> ids) async {
    if (ids.isEmpty) return const {};
    final response = await _readJson('www.wikidata.org', {
      'action': 'wbgetentities',
      'ids': ids.toSet().join('|'),
      'props': 'labels|descriptions|claims',
      'languages': 'en',
    });
    return response['entities'] as Map<String, dynamic>? ?? const {};
  }

  WikidataPlace? _place(dynamic entity, Set<String> types) {
    final name = entity?['labels']?['en']?['value'];
    if (name is! String ||
        name.trim().isEmpty ||
        !_claims(
          entity,
          'P31',
        ).whereType<Map>().any((claim) => types.contains(claim['id']))) {
      return null;
    }
    return (
      name: name.trim(),
      description: (entity['descriptions']?['en']?['value'] as String? ?? '')
          .trim(),
      file: _claims(entity, 'P18').whereType<String>().firstOrNull,
    );
  }

  Iterable<Object?> _claims(dynamic entity, String key) sync* {
    for (final claim in entity?['claims']?[key] as List? ?? const []) {
      if (claim['rank'] != 'deprecated') {
        yield claim['mainsnak']?['datavalue']?['value'];
      }
    }
  }

  bool _sameLabel(Object? label, String name) =>
      label is String &&
      label.trim().toLowerCase() == name.trim().toLowerCase();

  double _distance(double latitude, double longitude, Map point) {
    final lat = point['lat'] ?? point['latitude'];
    final lon = point['lon'] ?? point['longitude'];
    if (lat is! num || lon is! num) return double.infinity;
    return Geolocator.distanceBetween(
      latitude,
      longitude,
      lat.toDouble(),
      lon.toDouble(),
    );
  }

  WikidataPlace? _clearMatch(
    List<_LocatedPlace> matches, {
    required double maximumDistance,
    required double gap,
  }) {
    matches.sort((a, b) => a.distance.compareTo(b.distance));
    if (matches.isEmpty || matches.first.distance > maximumDistance) {
      return null;
    }
    if (matches.length > 1 &&
        matches[1].distance - matches.first.distance < gap) {
      return null;
    }
    return matches.first.place;
  }

  Future<Map<String, dynamic>> _readJson(
    String host,
    Map<String, String> query,
  ) async {
    final uri = Uri.https(host, '/w/api.php', {
      ...query,
      'format': 'json',
      'formatversion': '2',
    });
    final request = client?.get ?? http.get;
    final response = await request(
      uri,
      headers: const {'User-Agent': userAgent},
    ).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) throw const FormatException();
    final result =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (result.containsKey('error')) throw const FormatException();
    return result;
  }
}
