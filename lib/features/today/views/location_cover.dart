import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/models/timeline_item.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/widgets/journal_cover.dart';
import '../../../core/widgets/place_photo_button.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../viewmodels/today_view_model.dart';

/// The banner at the top of Today: where the user is, the weather and, when
/// there is one, Google's photo of the place.
class LocationCover extends ConsumerWidget {
  const LocationCover({required this.today, this.footer, super.key});

  final TodayState today;
  final Widget? footer;

  // A place closer than this to where the phone is counts as "here".
  static const _herePlaceMetres = 500.0;

  // The same name the timeline card shows, so the banner and the card share
  // one saved Google photo.
  static String _placeName(TimelineItem item) =>
      item.neighbourhood?.name ?? item.locationLabel;

  // Today's newest named place within reach of [from], or the newest named
  // place at all when the phone's position is unknown. Departures name the
  // place that was left, so they don't count.
  static List<TimelineItem> _placesAt(
    List<TimelineItem> timeline,
    LatLng? from,
  ) {
    final named = timeline.reversed.where(
      (item) =>
          item.isAutomatic &&
          item.eventType != 'departure' &&
          _placeName(item).isNotEmpty &&
          item.position != null,
    );
    final anchor = from ?? named.firstOrNull?.position;
    if (anchor == null) return const [];
    return [
      for (final item in named)
        if (const DistanceHaversine().as(
              LengthUnit.Meter,
              anchor,
              item.position!,
            ) <=
            _herePlaceMetres)
          item,
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = TimelineItem.mapPoint(today.latitude, today.longitude);
    final places = _placesAt(today.timelineItems, current);
    final place = places.firstOrNull;

    // The Google Maps photo already saved for (or loaded by) its card.
    final googleItem = places.where((item) => item.showsPlacePhoto).firstOrNull;
    final googlePhoto = googleItem == null
        ? null
        : ref
              .watch(
                placePhotoProvider((
                  id: googleItem.id,
                  name: _placeName(googleItem),
                )),
              )
              .value
              ?.photo;

    final background = googlePhoto == null
        ? null
        : placePhotoImage(googlePhoto.image);

    if (current == null && place != null) {
      final use24Hour = ref.watch(use24HourProvider);
      return JournalCover(
        caption: 'Last recorded location',
        title: _placeName(place),
        detail: [
          formatClockTime(place.occurredAt, use24Hour: use24Hour),
          if (place.weatherLabel.isNotEmpty) place.weatherLabel,
        ].join(' · '),
        detailIcon: Icons.schedule_rounded,
        footer: footer,
        background: background,
      );
    }
    return JournalCover(
      caption: 'Current location',
      // The named place you're at; the phone's own street name until the
      // timeline has named somewhere nearby.
      title: place == null ? today.locationLabel : _placeName(place),
      detail: today.weatherLabel,
      footer: footer,
      background: background,
    );
  }
}
