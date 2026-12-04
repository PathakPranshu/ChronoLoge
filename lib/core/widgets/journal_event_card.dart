import 'package:flutter/material.dart';

import '../models/timeline_item.dart';
import '../services/trip_transport.dart';
import '../utils/display_helpers.dart';
import 'encrypted_media_image.dart';
import 'neighbourhood_header.dart';
import 'place_photo_button.dart';
import 'voice_memo_player.dart';

({String label, IconData icon}) eventAppearance(
  TimelineItem item,
) => switch (item.eventType) {
  'new_place' => (label: 'First visit', icon: Icons.add_location_alt_outlined),
  'arrival' => (label: 'Arrived', icon: Icons.place_outlined),
  'departure' => (label: 'Departed', icon: Icons.north_east_rounded),
  'location_change' => (label: 'Location update', icon: Icons.near_me_outlined),
  'weather' => (label: 'Weather', icon: Icons.wb_cloudy_outlined),
  'day_baseline' => (label: 'Day started', icon: Icons.wb_twilight_outlined),
  'hourly_checkin' => (label: 'Check-in', icon: Icons.schedule_rounded),
  'health_steps' => (label: 'Steps', icon: Icons.directions_walk_rounded),
  'health_workout' => (label: 'Workout', icon: Icons.fitness_center_rounded),
  _ =>
    item.source == 'snippet'
        ? (label: 'Personal note', icon: Icons.edit_note_rounded)
        : (label: 'Diary moment', icon: Icons.radio_button_checked_outlined),
};

/// One rail and one card style for both today's diary and its saved version.
class JournalEventCard extends StatelessWidget {
  const JournalEventCard({
    required this.item,
    required this.use24Hour,
    required this.showPhoto,
    required this.isLast,
    this.onEdit,
    this.onDelete,
    super.key,
  });

  final TimelineItem item;
  final bool use24Hour;
  final bool showPhoto;
  final bool isLast;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final event = eventAppearance(item);
    final place = item.neighbourhood;
    final emoji = moodEmoji(item.mood);
    final muted = colors.onSurfaceVariant;
    final accent = item.isPlaceEvent || item.isPersonal
        ? colors.primary
        : muted;
    final name = item.isNearby && item.locationLabel.isNotEmpty
        ? 'Near ${item.locationLabel}'
        : item.locationLabel;
    final repeatsHeading =
        item.isNearby &&
        item.locationLabel.isNotEmpty &&
        (item.text == name || item.text == 'Moved near ${item.locationLabel}');
    return Stack(
      children: [
        if (!isLast)
          Positioned(
            left: 15,
            top: 29,
            bottom: 0,
            child: VerticalDivider(
              width: 1,
              thickness: 1,
              color: colors.outlineVariant,
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  accent.withValues(alpha: .10),
                  colors.surface,
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(event.icon, size: 17, color: accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: InkWell(
                  onTap: onEdit,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(15, 10, 12, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    formatClockTime(
                                      item.occurredAt,
                                      use24Hour: use24Hour,
                                    ),
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: accent,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    event.label,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(color: muted),
                                  ),
                                ],
                              ),
                            ),
                            if (onDelete != null)
                              IconButton(
                                tooltip: 'Delete snippet',
                                onPressed: onDelete,
                                visualDensity: VisualDensity.compact,
                                iconSize: 18,
                                icon: Icon(
                                  Icons.close_rounded,
                                  color: colors.primary,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        if (place != null)
                          NeighbourhoodHeader(
                            place: place,
                            showPhoto: showPhoto,
                            isNearby: item.isNearby,
                          )
                        else if (name.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Text(
                              name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (item.text.isNotEmpty && !repeatsHeading)
                          Text(
                            item.text,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.45,
                            ),
                          ),
                        if (item.weatherLabel.isNotEmpty ||
                            item.transport != null ||
                            emoji != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 9),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 5,
                              children: [
                                if (item.weatherLabel.isNotEmpty)
                                  _Detail(
                                    Icons.cloud_outlined,
                                    item.weatherLabel,
                                  ),
                                if (item.transport case final transport?)
                                  _Detail(switch (transport) {
                                    TripTransport.walking =>
                                      Icons.directions_walk_rounded,
                                    TripTransport.cycling =>
                                      Icons.directions_bike_rounded,
                                    TripTransport.driving =>
                                      Icons.directions_car_outlined,
                                    TripTransport.moved => Icons.moving_rounded,
                                  }, transport.label),
                                if (emoji != null)
                                  Text(
                                    '$emoji ${item.mood}',
                                    style: theme.textTheme.labelMedium,
                                  ),
                              ],
                            ),
                          ),
                        if (item.showsPlacePhoto)
                          PlacePhotoButton(timelineItemId: item.id),
                        if (item.imageLocations.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: SizedBox(
                              height: 128,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: item.imageLocations.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 7),
                                itemBuilder: (_, i) => ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 172,
                                    child: EncryptedMediaImage(
                                      filePath: item.imageLocations[i],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        for (final (index, path)
                            in item.voiceMemoLocations.indexed)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: VoiceMemoPlayer(
                              audioLocation: path,
                              memoNumber: index + 1,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
