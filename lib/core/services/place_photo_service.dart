import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database_constants.dart';
import '../database/database_providers.dart';
import '../database/diary_database.dart';
import '../database/settings_database.dart';
import 'diagnostic_log_service.dart';
import 'photo_cache.dart';

final placePhotoServiceProvider = Provider(
  (ref) => PlacePhotoService(
    ref.watch(diaryDatabaseProvider),
    ref.watch(settingsDatabaseProvider),
  ),
);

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

/// The photo found for a card, or none. The server always settles on one
/// place itself, so the user is never asked to choose.
class PlacePhotoResult {
  const PlacePhotoResult({this.photo});

  final PlacePhotoPreview? photo;
}

/// Uses the signed-in callable to load a temporary photo and remember the ID.
class PlacePhotoService {
  const PlacePhotoService(this._diary, this._settings);

  final DiaryDatabase _diary;
  final SettingsDatabase _settings;

  /// The photo saved on the phone for this card, or a Google lookup the first
  /// time, which is then saved so the card never asks Google again.
  Future<PlacePhotoResult> loadCached(
    int timelineItemId, {
    String? placeName,
  }) async {
    final location = await _diary.getPlacePhotoLocation(timelineItemId);
    if (location == null) return const PlacePhotoResult();
    // Keyed by the stop itself (time and place), not the card's database ID,
    // which starts again from 1 if the diary is reset, and by its name, so a
    // place Google names later gets a photo of its own.
    final key =
        'google_${PhotoCache.keyFor('${location.recordedAt}|'
        '${location.latitude}|${location.longitude}|${placeName ?? ''}')}';
    final saved = await PhotoCache.image(key);
    final details = await PhotoCache.readDetails(key);
    if (saved != null && details != null) {
      return PlacePhotoResult(photo: _fromDetails(saved, details));
    }
    final PlacePhotoResult result;
    try {
      result = await load(timelineItemId, placeName: placeName);
    } catch (error) {
      await DiagnosticLogService.record(
        'photos',
        'Place photo failed',
        error: error,
      );
      rethrow;
    }
    final photo = result.photo;
    if (photo == null) {
      await DiagnosticLogService.record('photos', 'No place photo for a card');
      return result;
    }
    final file = await PhotoCache.download(key, photo.image);
    if (file == null) return result;
    final credits = {
      'source': photo.source.toString(),
      'authors': [
        for (final author in photo.authors)
          {
            'name': author.name,
            'profile': author.profile?.toString(),
            'avatar': author.avatar?.toString(),
          },
      ],
    };
    await PhotoCache.writeDetails(key, credits);
    return PlacePhotoResult(photo: _fromDetails(file, credits));
  }

  PlacePhotoPreview _fromDetails(File image, Map<String, dynamic> details) {
    Uri? uri(Object? value) => value is String ? Uri.tryParse(value) : null;
    return PlacePhotoPreview(
      image: image.uri,
      source: uri(details['source']) ?? Uri.https('www.google.com', '/maps'),
      authors: [
        for (final author
            in (details['authors'] as List? ?? []).whereType<Map>())
          if (author['name'] is String)
            (
              name: author['name'] as String,
              profile: uri(author['profile']),
              avatar: uri(author['avatar']),
            ),
      ],
    );
  }

  Future<PlacePhotoResult> load(int timelineItemId, {String? placeName}) async {
    final auth = FirebaseAuth.instance;
    final userId = auth.currentUser?.uid;
    if (userId == null || !await _isEnabled()) return const PlacePhotoResult();

    final location = await _diary.getPlacePhotoLocation(timelineItemId);
    if (location == null) return const PlacePhotoResult();
    final id = location.placeId;
    final accuracy = location.accuracyMetres;
    final precise =
        accuracy != null && accuracy.isFinite && accuracy > 0 && accuracy <= 35;
    var name = placeName?.trim() ?? '';
    // Offline, a stop is labelled with its coordinates: nothing to search.
    if (RegExp(r'^-?[\d.]+, -?[\d.]+$').hasMatch(name)) name = '';
    // Without a saved place or a precise fix, the card's place name (e.g.
    // "Vidhana Soudha" or "Jayanagar") is searched near the stop instead.
    if (id == null && !precise && name.length < 2) {
      return const PlacePhotoResult();
    }
    if (auth.currentUser?.uid != userId) return const PlacePhotoResult();

    final bySpot = {
      'latitude': location.latitude,
      'longitude': location.longitude,
      if (precise) 'accuracyMetres': accuracy,
      if (name.length >= 2) 'name': name,
    };
    var data = await _ask(id != null ? {'placeId': id} : bySpot);
    // Some Google listings have no photos, so the name gets a try too.
    if (id != null && data['photo'] == null && name.length >= 2) {
      data = await _ask(bySpot);
    }
    if (!await _isEnabled() || auth.currentUser?.uid != userId) {
      return const PlacePhotoResult();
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
    return const PlacePhotoResult();
  }

  Future<Map<String, dynamic>> _ask(Map<String, Object?> place) async {
    final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
        .httpsCallable(
          'lookupReviewedVenue',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 14)),
        )
        .call<Map<String, dynamic>>({'action': 'photo', ...place});
    if (result.data['photoLookup'] != true) {
      throw StateError('The server does not support place photo previews.');
    }
    return result.data;
  }

  Future<bool> _isEnabled() async =>
      // On unless the user turned it off.
      await _settings.getSetting(DiarySettingsKeys.landmarkRecognition) !=
      'false';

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
