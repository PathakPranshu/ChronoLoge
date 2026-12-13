import 'package:latlong2/latlong.dart';

import '../database/database_constants.dart';
import '../services/neighbourhood.dart';
import '../services/trip_transport.dart';

/// One diary event and its attached media, shared by both timeline views.
class TimelineItem {
  const TimelineItem({
    required this.id,
    required this.dateKey,
    required this.occurredAt,
    required this.text,
    required this.mood,
    required this.imageLocations,
    required this.voiceMemoLocations,
    required this.source,
    required this.locationLabel,
    required this.weatherLabel,
    required this.isNearby,
    required this.transport,
    required this.neighbourhood,
    required this.canLoadPlacePhoto,
    this.userNote = '',
    this.eventType = '',
    this.position,
    this.visitId,
    this.placeId,
    this.atSavedPlace = false,
  });

  final int id;
  final String dateKey;
  final DateTime occurredAt;
  final String text;

  /// What the user wrote on an automatic item. A note's own words are [text].
  final String userNote;
  final String mood;
  final List<String> imageLocations;
  final List<String> voiceMemoLocations;
  final String source;
  final String locationLabel;
  final String weatherLabel;
  final bool isNearby;
  final TripTransport? transport;
  final Neighbourhood? neighbourhood;
  final bool canLoadPlacePhoto;
  final String eventType;
  final LatLng? position;
  final int? visitId;

  /// The stop this item is at, for correcting a wrongly detected place.
  final int? placeId;

  /// At Home, Work or another saved place, whose name comes from the user.
  final bool atSavedPlace;

  bool get isPlaceEvent => const {
    'day_baseline',
    'arrival',
    'new_place',
    'location_change',
    'departure',
  }.contains(eventType);

  bool get isAutomatic => source == 'automatic';

  bool get hasUserContent =>
      userNote.isNotEmpty ||
      mood.isNotEmpty ||
      imageLocations.isNotEmpty ||
      voiceMemoLocations.isNotEmpty;

  /// Things the user added to an automatic item, shown below a divider.
  bool get hasUserAdditions => isAutomatic && hasUserContent;

  bool get isPersonal => source == 'snippet' || hasUserContent;

  static LatLng? mapPoint(Object? lat, Object? lon) {
    if (lat is! num ||
        lon is! num ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180) {
      return null;
    }
    return LatLng(lat.toDouble(), lon.toDouble());
  }

  bool get showsPlacePhoto => canLoadPlacePhoto && imageLocations.isEmpty;

  factory TimelineItem.fromRow(
    Map<String, Object?> row, {
    String? todayDateKey,
  }) {
    final media = (row['media'] as List<Object?>? ?? const [])
        .whereType<Map<String, Object?>>();
    List<String> locationsFor(String type) => media
        .where((item) => item['type'] == type)
        .map((item) => item['location'])
        .whereType<String>()
        .toList(growable: false);

    final savedText = row['text_data'] as String? ?? '';
    return TimelineItem(
      id: row['id'] as int? ?? 0,
      dateKey: todayDateKey ?? row['date'] as String? ?? '',
      occurredAt:
          DateTime.tryParse(row['occurred_at'] as String? ?? '')?.toLocal() ??
          (todayDateKey == null
              ? DateTime.fromMillisecondsSinceEpoch(0)
              : DateTime.parse(todayDateKey)),
      text: todayDateKey != null && savedText == 'Started tracking today'
          ? 'Recording your diary for today'
          : savedText,
      userNote: row['user_note'] as String? ?? '',
      mood: row['mood'] as String? ?? '',
      imageLocations: locationsFor(DiaryMediaTable.imageType),
      voiceMemoLocations: locationsFor(DiaryMediaTable.voiceMemoType),
      source: row['source'] as String? ?? 'snippet',
      locationLabel: row['location_label'] as String? ?? '',
      weatherLabel: row['weather_label'] as String? ?? '',
      // Updates inside a saved place are "at" it, not merely near it.
      isNearby:
          row['event_type'] == DiaryTimelineItemsTable.locationChangeEvent &&
          row['at_saved_place'] != true,
      transport: TripTransport.fromStorage(row['transport_mode'] as String?),
      neighbourhood: row['neighbourhood'] as Neighbourhood?,
      canLoadPlacePhoto: row['can_load_place_photo'] == true,
      eventType: row['event_type'] as String? ?? '',
      position: mapPoint(row['map_latitude'], row['map_longitude']),
      visitId: row['visit_id'] as int?,
      placeId: row['place_id'] as int?,
      atSavedPlace: row['at_saved_place'] == true,
    );
  }
}
