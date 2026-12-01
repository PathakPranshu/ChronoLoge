import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database_constants.dart';
import '../database/database_providers.dart';
import '../database/diary_database.dart';
import '../database/settings_database.dart';

final placePhotoServiceProvider = Provider(
  (ref) => PlacePhotoService(
    ref.watch(diaryDatabaseProvider),
    ref.watch(settingsDatabaseProvider),
  ),
);

typedef PlacePhotoChoice = ({String placeId, String name});
typedef PlacePhotoAuthor = ({String name, Uri? profile, Uri? avatar});

class PlacePhotoPreview {
  const PlacePhotoPreview({
    required this.image,
    required this.source,
    required this.authors,
  });

  final Uri image;
  final Uri source;
  final List<PlacePhotoAuthor> authors;
}

class PlacePhotoResult {
  const PlacePhotoResult({this.photo, this.choices = const []});

  final PlacePhotoPreview? photo;
  final List<PlacePhotoChoice> choices;
}

/// Uses the signed-in callable to load a temporary photo and remember the ID.
class PlacePhotoService {
  const PlacePhotoService(this._diary, this._settings);

  final DiaryDatabase _diary;
  final SettingsDatabase _settings;

  Future<PlacePhotoResult> load(
    int timelineItemId, {
    String? selectedPlaceId,
  }) async {
    final auth = FirebaseAuth.instance;
    final userId = auth.currentUser?.uid;
    if (userId == null || !await _isEnabled()) return const PlacePhotoResult();

    final location = await _diary.getPlacePhotoLocation(timelineItemId);
    if (location == null) return const PlacePhotoResult();
    final id = selectedPlaceId ?? location.placeId;
    final accuracy = location.accuracyMetres;
    if (id == null &&
        (accuracy == null ||
            !accuracy.isFinite ||
            accuracy <= 0 ||
            accuracy > 35)) {
      return const PlacePhotoResult();
    }
    if (auth.currentUser?.uid != userId) return const PlacePhotoResult();

    final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
        .httpsCallable(
          'lookupReviewedVenue',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 14)),
        )
        .call<Map<String, dynamic>>({
          'action': 'photo',
          if (id != null)
            'placeId': id
          else ...{
            'latitude': location.latitude,
            'longitude': location.longitude,
            'accuracyMetres': accuracy,
          },
        });
    if (!await _isEnabled() || auth.currentUser?.uid != userId) {
      return const PlacePhotoResult();
    }

    final data = result.data;
    if (data['photoLookup'] != true) {
      throw StateError('The server does not support place photo previews.');
    }
    final matchedId = data['placeId'];
    if (matchedId is String && matchedId.isNotEmpty) {
      await _diary.savePlacePhotoId(location, matchedId);
      final photo = data['photo'];
      if (photo is Map) {
        final image = _imageUri(photo['imageUrl']);
        if (image != null) {
          final source =
              _mapsUri(photo['sourceUrl']) ??
              Uri.https('www.google.com', '/maps/search/', {
                'api': '1',
                'query': 'Place',
                'query_place_id': matchedId,
              });
          return PlacePhotoResult(
            photo: PlacePhotoPreview(
              image: image,
              source: source,
              authors: [
                for (final author
                    in (photo['authors'] as List? ?? []).whereType<Map>())
                  if (author['displayName'] is String)
                    (
                      name: author['displayName'] as String,
                      profile: _mapsUri(author['uri']),
                      avatar: _imageUri(author['photoUri']),
                    ),
              ],
            ),
          );
        }
      }
    }
    return PlacePhotoResult(
      choices: [
        for (final choice in (data['choices'] as List? ?? []).whereType<Map>())
          if (choice['placeId'] is String && choice['name'] is String)
            (
              placeId: choice['placeId'] as String,
              name: choice['name'] as String,
            ),
      ],
    );
  }

  Future<bool> _isEnabled() async =>
      await _settings.getSetting(DiarySettingsKeys.landmarkRecognition) ==
      'true';

  Uri? _imageUri(Object? value) {
    final uri = _httpsUri(value);
    if (uri == null) return null;
    return uri.host.endsWith('.googleusercontent.com') ||
            uri.host.endsWith('.gstatic.com')
        ? uri
        : null;
  }

  Uri? _mapsUri(Object? value) {
    final uri = _httpsUri(value);
    return const {
          'www.google.com',
          'maps.google.com',
          'maps.app.goo.gl',
          'google.com',
          'goo.gl',
        }.contains(uri?.host)
        ? uri
        : null;
  }

  Uri? _httpsUri(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    return uri?.scheme == 'https' && uri!.userInfo.isEmpty ? uri : null;
  }
}
