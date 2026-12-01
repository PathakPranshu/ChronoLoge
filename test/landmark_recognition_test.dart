import 'dart:convert';

import 'package:chronologe/core/services/neighbourhood.dart';
import 'package:chronologe/core/services/wikimedia_neighbourhood_lookup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('uses a specific landmark name for a close match', () async {
    final lookup = WikimediaNeighbourhoodLookup(
      client: _wikiClient([
        (id: 'Q90', name: 'Paris', type: 'Q515', latitude: 48.8584),
        (
          id: 'Q243',
          name: 'Eiffel Tower',
          type: 'Q1440476',
          latitude: 48.85822,
        ),
      ]),
    );

    expect(
      (await lookup.findLandmark(
        latitude: 48.8584,
        longitude: 2.2945,
        accuracyMetres: 12,
      ))?.name,
      'Eiffel Tower',
    );
  });

  test(
    'keeps the original label when two landmarks are too close to call',
    () async {
      final lookup = WikimediaNeighbourhoodLookup(
        client: _wikiClient([
          (id: 'Q1', name: 'A tower', type: 'Q12518', latitude: 48.8584),
          (id: 'Q2', name: 'A museum', type: 'Q33506', latitude: 48.85851),
        ]),
      );

      expect(
        await lookup.findLandmark(
          latitude: 48.8584,
          longitude: 2.2945,
          accuracyMetres: 12,
        ),
        isNull,
      );
    },
  );

  test('does not share an imprecise location fix with the provider', () async {
    final lookup = WikimediaNeighbourhoodLookup(
      client: MockClient((_) async => fail('Expected no network request')),
    );

    expect(
      await lookup.findLandmark(
        latitude: 48.8584,
        longitude: 2.2945,
        accuracyMetres: 80,
      ),
      isNull,
    );
  });

  test('requires the stay centre to corroborate the landmark', () async {
    final lookup = WikimediaNeighbourhoodLookup(
      client: _wikiClient([
        (id: 'Q1', name: 'A tower', type: 'Q12518', latitude: 48.8584),
        (id: 'Q2', name: 'A museum', type: 'Q33506', latitude: 48.85918),
      ]),
    );
    expect(
      await lookup.findLandmark(
        latitude: 48.8584,
        longitude: 2.2945,
        accuracyMetres: 10,
        stayCentre: (latitude: 48.85918, longitude: 2.2945),
      ),
      isNull,
    );
  });

  test('checks both the level and geography before using a city photo', () async {
    final lookup = WikimediaNeighbourhoodLookup(
      client: MockClient((request) async {
        final query = request.url.queryParameters;
        final data = switch (query['action']) {
          'wbsearchentities' => {
            'search': [
              {'id': 'Q1', 'label': 'Santa Monica'},
              {'id': 'Q2', 'label': 'Santa Monica'},
              {'id': 'Q3', 'label': 'Santa Monica'},
            ],
          },
          'wbgetentities' => {
            'entities': {
              'Q1': _entity('Q13218357', 34.02, 'Ocean Avenue.jpg'),
              'Q2': _entity('Q15284', 9.87, 'Distant town.jpg'),
              'Q3': _entity('Q863454', 34.0088, 'Pier.jpg'),
            },
          },
          _ => {
            'query': {
              'pages': [
                {
                  'imageinfo': [
                    {
                      'mime': 'image/jpeg',
                      'thumburl': 'https://thumb.wikimedia.org/wikipedia/commons/Ocean_Avenue.jpg',
                      'descriptionurl': 'https://commons.wikimedia.org/wiki/File:Ocean_Avenue.jpg',
                      'extmetadata': {
                        'Artist': {'value': '<a>Example photographer</a>'},
                        'LicenseShortName': {'value': 'CC BY-SA 4.0'},
                        'LicenseUrl': {
                          'value':
                              'https://creativecommons.org/licenses/by-sa/4.0/',
                        },
                      },
                    },
                  ],
                },
              ],
            },
          },
        };
        if (request.url.host == 'commons.wikimedia.org') {
          expect(query['titles'], 'File:Ocean Avenue.jpg');
        }
        return http.Response(jsonEncode(data), 200);
      }),
    );
    final city = await lookup.findNamedPlace(
      name: 'Santa Monica',
      level: NeighbourhoodLevel.city,
      latitude: 34.0088,
      longitude: -118.4987,
    );
    expect(city?.file, 'Ocean Avenue.jpg');
    final photo = await lookup.getPhoto(city?.file);
    final profile = Neighbourhood(
      name: city!.name,
      level: NeighbourhoodLevel.city,
      photo: photo,
    );
    expect(
      Neighbourhood.decode(profile.encode())?.photo?.artist,
      'Example photographer',
    );
    final pierPhoto = NeighbourhoodPhoto.fromMap({
      ...photo!.toMap(),
      'url': 'https://thumb.wikimedia.org/wikipedia/commons/Pier.jpg',
      'source': 'https://commons.wikimedia.org/wiki/File:Pier.jpg',
    });
    final pier = Neighbourhood(
      name: 'Santa Monica Pier',
      level: NeighbourhoodLevel.landmark,
      photo: pierPhoto,
    );
    expect(Neighbourhood.photoIndexes([null, profile, pier, profile]), {1, 2});
  });
}

Map<String, Object> _entity(String type, double latitude, String file) => {
  'labels': {
    'en': {'value': 'Santa Monica'},
  },
  'claims': {
    'P31': [
      _claim({'id': type}),
    ],
    'P625': [
      _claim({'latitude': latitude, 'longitude': -118.48}),
    ],
    'P18': [_claim(file)],
  },
};

Map<String, Object> _claim(Object value) => {
  'mainsnak': {
    'datavalue': {'value': value},
  },
};

MockClient _wikiClient(
  List<({String id, String name, String type, double latitude})> places,
) {
  return MockClient((request) async {
    if (request.url.host == 'en.wikipedia.org') {
      return http.Response(
        jsonEncode({
          'query': {
            'pages': [
              for (final place in places)
                {
                  'coordinates': [
                    {'lat': place.latitude, 'lon': 2.2945},
                  ],
                  'pageprops': {'wikibase_item': place.id},
                },
            ],
          },
        }),
        200,
      );
    }
    expect(request.url.host, 'www.wikidata.org');
    expect(request.url.queryParameters, isNot(contains('ggscoord')));
    return http.Response(
      jsonEncode({
        'entities': {
          for (final place in places)
            place.id: {
              'labels': {
                'en': {'value': place.name},
              },
              'claims': {
                'P31': [
                  {
                    'mainsnak': {
                      'datavalue': {
                        'value': {'id': place.type},
                      },
                    },
                  },
                ],
              },
            },
        },
      }),
      200,
    );
  });
}
