import 'package:flutter/material.dart';

import '../models/timeline_entry.dart';
import '../models/timeline_item.dart';
import '../services/trip_transport.dart';
import '../utils/display_helpers.dart';
import 'day_route_map.dart';
import 'encrypted_media_image.dart';
import 'neighbourhood_header.dart';
import 'place_photo_button.dart';
import 'voice_memo_player.dart';
import '../themes/app_tokens.dart';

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

IconData transportIcon(TripTransport? transport) => switch (transport) {
  TripTransport.walking => Icons.directions_walk_rounded,
  TripTransport.cycling => Icons.directions_bike_rounded,
  TripTransport.driving => Icons.directions_car_outlined,
  TripTransport.train => Icons.train_rounded,
  TripTransport.flight => Icons.flight_rounded,
  TripTransport.moved || null => Icons.moving_rounded,
};

/// One rail and one card style for both today's diary and its saved version.
class JournalEventCard extends StatelessWidget {
  const JournalEventCard({
    required this.item,
    required this.use24Hour,
    required this.isLast,
    this.onEdit,
    this.onDelete,
    this.updates = const [],
    this.merged = const [],
    this.onEditUpdate,
    super.key,
  });

  final TimelineItem item;
  final bool use24Hour;
  final bool isLast;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  /// Weather changes and check-ins recorded at this place afterwards, shown
  /// as timed rows inside this card.
  final List<TimelineItem> updates;

  /// Earlier location updates for this spot that this card now stands for.
  /// They set the start time and their user additions are shown.
  final List<TimelineItem> merged;
  final ValueChanged<TimelineItem>? onEditUpdate;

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
    // Automatic items keep the user's additions below a divider; a note's
    // mood and media are its main content.
    final additions = item.hasUserAdditions;
    final showMood = emoji != null && !additions;
    final editUpdate = onEditUpdate;
    final withAdditions = [
      ...merged.where((earlier) => earlier.hasUserAdditions),
      if (additions) item,
      ...updates.where((update) => update.hasUserAdditions),
    ];
    final times = [
      for (final entry in [...merged, item, ...updates]) entry.occurredAt,
    ]..sort();
    final start = formatClockTime(times.first, use24Hour: use24Hour);
    final end = formatClockTime(times.last, use24Hour: use24Hour);
    return _TimelineRail(
      icon: event.icon,
      accent: accent,
      isLast: isLast,
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        child: InkWell(
          onTap: onEdit,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.lg,
            ),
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
                            start == end ? start : '$start – $end',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: accent,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            event.label,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: muted,
                            ),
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
                        icon: Icon(Icons.close_rounded, color: colors.primary),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                // Google Maps' photo of the place, at the top of the card.
                if (item.showsPlacePhoto)
                  PlacePhoto(
                    timelineItemId: item.id,
                    placeName: place?.name ?? item.locationLabel,
                  ),
                if (place != null)
                  NeighbourhoodHeader(place: place, isNearby: item.isNearby)
                else if (name.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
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
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                  ),
                if (item.weatherLabel.isNotEmpty ||
                    item.transport != null ||
                    showMood)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 5,
                      children: [
                        if (item.weatherLabel.isNotEmpty)
                          _Detail(Icons.cloud_outlined, item.weatherLabel),
                        if (item.transport case final transport?)
                          _Detail(transportIcon(transport), transport.label),
                        if (showMood)
                          Text(
                            '$emoji ${item.mood}',
                            style: theme.textTheme.labelMedium,
                          ),
                      ],
                    ),
                  ),
                if (!additions) _MediaAttachments(item: item),
                if (updates.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Column(
                      children: [
                        for (final update in updates)
                          _StayUpdateRow(
                            item: update,
                            use24Hour: use24Hour,
                            onTap: editUpdate == null
                                ? null
                                : () => editUpdate(update),
                          ),
                      ],
                    ),
                  ),
                if (withAdditions.isNotEmpty) ...[
                  const _AdditionsDivider(),
                  _AdditionsList(
                    items: withAdditions,
                    use24Hour: use24Hour,
                    showTimes: withAdditions.length > 1 || updates.isNotEmpty,
                    onEdit: (edited) => edited == item
                        ? onEdit?.call()
                        : editUpdate?.call(edited),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A stay at one place: its place header once, then every update recorded
/// there (day start, weather changes, check-ins) as a timed row.
class StayCard extends StatelessWidget {
  const StayCard({
    required this.stay,
    required this.use24Hour,
    required this.isLast,
    this.onEditItem,
    this.onDelete,
    super.key,
  });

  final StayEntry stay;
  final bool use24Hour;
  final bool isLast;
  final ValueChanged<TimelineItem>? onEditItem;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = colors.onSurfaceVariant;
    final items = stay.items;
    final place = stay.neighbourhood;
    final name = stay.placeName;
    final start = formatClockTime(items.first.occurredAt, use24Hour: use24Hour);
    final end = formatClockTime(items.last.occurredAt, use24Hour: use24Hour);
    final withAdditions = items.where((item) => item.hasUserAdditions).toList();
    final edit = onEditItem;
    return _TimelineRail(
      icon: Icons.place_outlined,
      accent: withAdditions.isEmpty ? muted : colors.primary,
      isLast: isLast,
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        // Tapping the card adds to the latest update; each row edits its own.
        child: InkWell(
          onTap: edit == null ? null : () => edit(items.last),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
            ),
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
                            start == end ? start : '$start – $end',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: muted,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${items.length} updates',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onDelete != null)
                      IconButton(
                        tooltip: 'Delete these updates',
                        onPressed: onDelete,
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        icon: Icon(Icons.close_rounded, color: colors.primary),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                if (place != null)
                  NeighbourhoodHeader(place: place)
                else if (name.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Text(
                      name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                for (final item in items)
                  _StayUpdateRow(
                    item: item,
                    use24Hour: use24Hour,
                    onTap: edit == null ? null : () => edit(item),
                  ),
                if (withAdditions.isNotEmpty) ...[
                  const _AdditionsDivider(),
                  _AdditionsList(
                    items: withAdditions,
                    use24Hour: use24Hour,
                    showTimes: true,
                    onEdit: edit,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The way between two places: the route on a small map, then each place
/// passed (numbered like the map) and any weather or check-ins on the way.
class TripCard extends StatelessWidget {
  const TripCard({
    required this.trip,
    required this.use24Hour,
    required this.isLast,
    this.onEditItem,
    this.onDelete,
    this.onOpen,
    super.key,
  });

  final TripEntry trip;
  final bool use24Hour;
  final bool isLast;
  final ValueChanged<TimelineItem>? onEditItem;
  final VoidCallback? onDelete;

  /// Opens the trip's report (speeds, traffic and weather).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = colors.onSurfaceVariant;
    final items = trip.items;
    final points = trip.listed;
    final transport = trip.to?.transport;
    final km = trip.metres / 1000;
    final start = formatClockTime(
      (trip.from ?? items.first).occurredAt,
      use24Hour: use24Hour,
    );
    final end = formatClockTime(
      (trip.to ?? items.last).occurredAt,
      use24Hour: use24Hour,
    );
    final withAdditions = items.where((item) => item.hasUserAdditions).toList();
    final edit = onEditItem;
    return _TimelineRail(
      icon: transportIcon(transport),
      accent: colors.primary,
      isLast: isLast,
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
            ),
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
                            '$start – $end',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'On the way',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onDelete != null)
                      IconButton(
                        tooltip: 'Delete these updates',
                        onPressed: onDelete,
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        icon: Icon(Icons.close_rounded, color: colors.primary),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${transport?.label ?? 'Travelled'}'
                          '${km >= .1 ? ' · ${km.toStringAsFixed(km < 10 ? 1 : 0)} km' : ''}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (onOpen != null)
                        Icon(Icons.chevron_right_rounded, color: muted),
                    ],
                  ),
                ),
                TripRouteMap(trip: trip),
                // The places passed stay folded away until asked for.
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(
                    '${points.length} ${points.length == 1 ? 'place' : 'places'} passed',
                    style: theme.textTheme.labelLarge?.copyWith(color: muted),
                  ),
                  children: [
                    for (final item in items)
                      if (points.indexOf(item) case final index when index >= 0)
                        _TripPointRow(
                          item: item,
                          number: index + 1,
                          use24Hour: use24Hour,
                          onTap: edit == null ? null : () => edit(item),
                        )
                      else if (!trip.points.contains(item))
                        _StayUpdateRow(
                          item: item,
                          use24Hour: use24Hour,
                          onTap: edit == null ? null : () => edit(item),
                        ),
                  ],
                ),
                if (withAdditions.isNotEmpty) ...[
                  const _AdditionsDivider(),
                  _AdditionsList(
                    items: withAdditions,
                    use24Hour: use24Hour,
                    showTimes: true,
                    onEdit: edit,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One place passed on a trip, numbered like its pin on the trip's map.
class _TripPointRow extends StatelessWidget {
  const _TripPointRow({
    required this.item,
    required this.number,
    required this.use24Hour,
    this.onTap,
  });

  final TimelineItem item;
  final int number;
  final bool use24Hour;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final place = item.neighbourhood?.name ?? item.locationLabel;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            SizedBox(
              width: 64,
              child: Text(
                formatClockTime(item.occurredAt, use24Hour: use24Hour),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            CircleAvatar(
              radius: 9,
              backgroundColor: colors.primary,
              child: Text(
                '$number',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                place.isEmpty
                    ? 'Passed by'
                    : item.isNearby
                    ? 'Near $place'
                    : place,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the user added to one or more items, each tappable to edit it.
class _AdditionsList extends StatelessWidget {
  const _AdditionsList({
    required this.items,
    required this.use24Hour,
    required this.showTimes,
    this.onEdit,
  });

  final List<TimelineItem> items;
  final bool use24Hour;
  final bool showTimes;
  final ValueChanged<TimelineItem>? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final edit = onEdit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, item) in items.indexed)
          InkWell(
            onTap: edit == null ? null : () => edit(item),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showTimes) ...[
                    Text(
                      formatClockTime(item.occurredAt, use24Hour: use24Hour),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                  ],
                  _UserAdditions(item: item),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Separates the automatic record from what the user added to it.
class _AdditionsDivider extends StatelessWidget {
  const _AdditionsDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.sm),
      child: Divider(
        height: 1,
        thickness: 1,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    );
  }
}

/// The user's own note, mood, photos and voice memos on an automatic item.
class _UserAdditions extends StatelessWidget {
  const _UserAdditions({required this.item});

  final TimelineItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final emoji = moodEmoji(item.mood);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.userNote.isNotEmpty)
          Text(
            item.userNote,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        if (emoji != null)
          Padding(
            padding: EdgeInsets.only(
              top: item.userNote.isEmpty ? 0 : AppSpacing.sm,
            ),
            child: Text(
              '$emoji ${item.mood}',
              style: theme.textTheme.labelMedium,
            ),
          ),
        _MediaAttachments(item: item),
      ],
    );
  }
}

/// Photos and voice memos attached to a timeline item.
class _MediaAttachments extends StatelessWidget {
  const _MediaAttachments({required this.item});

  final TimelineItem item;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.imageLocations.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: SizedBox(
              height: 128,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: item.imageLocations.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: AppSpacing.sm),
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
        for (final (index, path) in item.voiceMemoLocations.indexed)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: VoiceMemoPlayer(audioLocation: path, memoNumber: index + 1),
          ),
      ],
    );
  }
}

class _StayUpdateRow extends StatelessWidget {
  const _StayUpdateRow({
    required this.item,
    required this.use24Hour,
    this.onTap,
  });

  final TimelineItem item;
  final bool use24Hour;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final event = eventAppearance(item);
    final weather = item.weatherLabel.isNotEmpty
        ? item.weatherLabel
        : item.text;
    final text = item.eventType == 'weather'
        ? weather
        : '${event.label} · $weather';
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            SizedBox(
              width: 64,
              child: Text(
                formatClockTime(item.occurredAt, use24Hour: use24Hour),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Icon(event.icon, size: 15, color: muted),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          ],
        ),
      ),
    );
  }
}

/// The dot and connecting line to the left of every timeline card.
class _TimelineRail extends StatelessWidget {
  const _TimelineRail({
    required this.icon,
    required this.accent,
    required this.isLast,
    required this.child,
  });

  final IconData icon;
  final Color accent;
  final bool isLast;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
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
              child: Icon(icon, size: 17, color: accent),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: child),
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
        const SizedBox(width: AppSpacing.xs),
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
