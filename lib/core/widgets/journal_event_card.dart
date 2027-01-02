import 'package:flutter/material.dart';

import '../models/timeline_entry.dart';
import '../models/timeline_item.dart';
import '../services/neighbourhood.dart';
import '../services/trip_transport.dart';
import '../utils/display_helpers.dart';
import 'day_route_map.dart';
import 'encrypted_media_image.dart';
import 'neighbourhood_header.dart';
import 'place_photo_button.dart';
import 'voice_memo_player.dart';
import '../themes/app_tokens.dart';

/// The label and icon for each kind of timeline event.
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

/// One timeline event: a note, an arrival, a departure, a weather change...
/// Used for both today's diary and its saved version.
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
    final emoji = moodEmoji(item.mood);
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
    final withAdditions = [
      ...merged.where((earlier) => earlier.hasUserAdditions),
      if (additions) item,
      ...updates.where((update) => update.hasUserAdditions),
    ];
    final times = [
      for (final entry in [...merged, item, ...updates]) entry.occurredAt,
    ]..sort();

    return _EntryCard(
      icon: event.icon,
      accent: item.isPlaceEvent || item.isPersonal
          ? colors.primary
          : colors.onSurfaceVariant,
      isLast: isLast,
      time: _timeRange(times.first, times.last, use24Hour),
      label: event.label,
      deleteTooltip: 'Delete snippet',
      onTap: onEdit,
      onDelete: onDelete,
      children: [
        // Google Maps' photo of the place, at the top of the card.
        if (item.showsPlacePhoto)
          PlacePhoto(
            timelineItemId: item.id,
            placeName: item.neighbourhood?.name ?? item.locationLabel,
          ),
        _PlaceHeading(
          place: item.neighbourhood,
          name: name,
          isNearby: item.isNearby,
        ),
        if (item.text.isNotEmpty && !repeatsHeading)
          Text(
            item.text,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        if (item.weatherLabel.isNotEmpty || item.transport != null || showMood)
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
        if (updates.isNotEmpty) const SizedBox(height: AppSpacing.sm),
        for (final update in updates)
          _TimedRow.update(update, use24Hour: use24Hour, onEdit: onEditUpdate),
        _UserAdditions(
          items: withAdditions,
          use24Hour: use24Hour,
          showTimes: withAdditions.length > 1 || updates.isNotEmpty,
          onEdit: (edited) =>
              edited == item ? onEdit?.call() : onEditUpdate?.call(edited),
        ),
      ],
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
    final colors = Theme.of(context).colorScheme;
    final items = stay.items;
    final withAdditions = items.where((item) => item.hasUserAdditions).toList();
    final edit = onEditItem;
    return _EntryCard(
      icon: Icons.place_outlined,
      accent: withAdditions.isEmpty ? colors.onSurfaceVariant : colors.primary,
      isLast: isLast,
      time: _timeRange(
        items.first.occurredAt,
        items.last.occurredAt,
        use24Hour,
      ),
      label: '${items.length} updates',
      deleteTooltip: 'Delete these updates',
      // Tapping the card adds to the latest update; each row edits its own.
      onTap: edit == null ? null : () => edit(items.last),
      onDelete: onDelete,
      children: [
        _PlaceHeading(place: stay.neighbourhood, name: stay.placeName),
        for (final item in items)
          _TimedRow.update(item, use24Hour: use24Hour, onEdit: edit),
        _UserAdditions(
          items: withAdditions,
          use24Hour: use24Hour,
          onEdit: edit,
        ),
      ],
    );
  }
}

/// The way between two places: the route on a small map, then each place
/// passed (numbered like the map) and any weather or check-ins on the way.
class TripCard extends StatelessWidget {
  const TripCard({
    required this.trip,
    required this.use24Hour,
    required this.useMiles,
    required this.isLast,
    this.onEditItem,
    this.onDelete,
    this.onOpen,
    super.key,
  });

  final TripEntry trip;
  final bool use24Hour;
  final bool useMiles;
  final bool isLast;
  final ValueChanged<TimelineItem>? onEditItem;
  final VoidCallback? onDelete;

  /// Opens the trip's report (speeds, traffic and weather).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = trip.items;
    final points = trip.listed;
    final transport = trip.transport;
    return _EntryCard(
      icon: transportIcon(transport),
      accent: colors.primary,
      isLast: isLast,
      time: _timeRange(
        (trip.from ?? items.first).occurredAt,
        (trip.to ?? items.last).occurredAt,
        use24Hour,
      ),
      label: 'On the way',
      deleteTooltip: 'Delete these updates',
      onTap: onOpen,
      onDelete: onDelete,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  [
                    transport?.label ?? 'Travelled',
                    if (trip.metres >= 100)
                      formatDistance(trip.metres, useMiles: useMiles),
                  ].join(' · '),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (onOpen != null)
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.onSurfaceVariant,
                ),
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
            style: theme.textTheme.labelLarge?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          children: [
            for (final item in items)
              if (points.indexOf(item) case final index when index >= 0)
                _TimedRow.tripPoint(
                  item,
                  number: index + 1,
                  use24Hour: use24Hour,
                  onEdit: onEditItem,
                )
              else if (!trip.points.contains(item))
                _TimedRow.update(
                  item,
                  use24Hour: use24Hour,
                  onEdit: onEditItem,
                ),
          ],
        ),
        _UserAdditions(
          items: items.where((item) => item.hasUserAdditions).toList(),
          use24Hour: use24Hour,
          onEdit: onEditItem,
        ),
      ],
    );
  }
}

// 09:05, or 09:05 – 10:40 when something lasted.
String _timeRange(DateTime from, DateTime to, bool use24Hour) {
  final start = formatClockTime(from, use24Hour: use24Hour);
  final end = formatClockTime(to, use24Hour: use24Hour);
  return start == end ? start : '$start – $end';
}

/// What every timeline card shares: the dot and connecting line on the left,
/// then a card with its time, label and delete button above the content.
class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.icon,
    required this.accent,
    required this.isLast,
    required this.time,
    required this.label,
    required this.deleteTooltip,
    required this.onTap,
    required this.onDelete,
    required this.children,
  });

  final IconData icon;
  final Color accent;
  final bool isLast;
  final String time;
  final String label;
  final String deleteTooltip;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
            Expanded(
              child: Card(
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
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
                        _buildHeader(theme),
                        const SizedBox(height: AppSpacing.xs),
                        ...children,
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

  Widget _buildHeader(ThemeData theme) => Row(
    children: [
      Expanded(
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              time,
              style: theme.textTheme.labelLarge?.copyWith(
                color: accent,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      if (onDelete != null)
        IconButton(
          tooltip: deleteTooltip,
          onPressed: onDelete,
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          icon: Icon(Icons.close_rounded, color: theme.colorScheme.primary),
        ),
    ],
  );
}

/// The place's own header when its neighbourhood is known, else its name.
class _PlaceHeading extends StatelessWidget {
  const _PlaceHeading({
    required this.place,
    required this.name,
    this.isNearby = false,
  });

  final Neighbourhood? place;
  final String name;
  final bool isNearby;

  @override
  Widget build(BuildContext context) {
    if (place case final place?) {
      return NeighbourhoodHeader(place: place, isNearby: isNearby);
    }
    if (name.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(
        name,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// One line inside a card: the time, an icon or number, and what happened.
class _TimedRow extends StatelessWidget {
  /// A weather change or check-in during a stay or trip.
  const _TimedRow.update(this.item, {required this.use24Hour, this.onEdit})
    : number = null;

  /// A place passed on a trip, numbered like its pin on the trip's map.
  const _TimedRow.tripPoint(
    this.item, {
    required int this.number,
    required this.use24Hour,
    this.onEdit,
  });

  final TimelineItem item;
  final int? number;
  final bool use24Hour;
  final ValueChanged<TimelineItem>? onEdit;

  String get _text {
    if (number != null) {
      final place = item.neighbourhood?.name ?? item.locationLabel;
      if (place.isEmpty) return 'Passed by';
      return item.isNearby ? 'Near $place' : place;
    }
    final weather = item.weatherLabel.isNotEmpty
        ? item.weatherLabel
        : item.text;
    return item.eventType == 'weather'
        ? weather
        : '${eventAppearance(item).label} · $weather';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = colors.onSurfaceVariant;
    final edit = onEdit;
    return InkWell(
      onTap: edit == null ? null : () => edit(item),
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
            if (number == null)
              Icon(eventAppearance(item).icon, size: 15, color: muted)
            else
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
            Expanded(child: Text(_text, style: theme.textTheme.bodyMedium)),
          ],
        ),
      ),
    );
  }
}

/// What the user added to automatic items (note, mood, photos, voice memos),
/// below a divider. Each one can be tapped to edit it.
class _UserAdditions extends StatelessWidget {
  const _UserAdditions({
    required this.items,
    required this.use24Hour,
    required this.onEdit,
    this.showTimes = true,
  });

  final List<TimelineItem> items;
  final bool use24Hour;
  final bool showTimes;
  final ValueChanged<TimelineItem>? onEdit;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final edit = onEdit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.sm),
          child: Divider(height: 1, thickness: 1),
        ),
        for (final (index, item) in items.indexed)
          InkWell(
            onTap: edit == null ? null : () => edit(item),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : AppSpacing.md),
              child: _buildAddition(Theme.of(context), item),
            ),
          ),
      ],
    );
  }

  Widget _buildAddition(ThemeData theme, TimelineItem item) {
    final emoji = moodEmoji(item.mood);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTimes)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
            child: Text(
              formatClockTime(item.occurredAt, use24Hour: use24Hour),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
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
