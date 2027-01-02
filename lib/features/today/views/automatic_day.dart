import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/timeline_entry.dart';
import '../../../core/models/timeline_item.dart';
import '../../../core/services/background_location_service.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/widgets/day_route_map.dart';
import '../../../core/widgets/journal_cover.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';
import '../viewmodels/today_view_model.dart';
import 'location_cover.dart';
import 'snippet_dialog.dart';
import 'timeline_entry_card.dart';

enum _MomentFilter {
  all('All moments'),
  places('Places'),
  personal('Personal');

  const _MomentFilter(this.label);
  final String label;
}

/// Today in automatic mode: the recorded timeline, or the same day on a map.
class AutomaticDay extends ConsumerStatefulWidget {
  const AutomaticDay({
    required this.today,
    required this.heading,
    required this.onDelete,
    super.key,
  });

  final TodayState today;
  final Widget heading;
  final ValueChanged<List<TimelineItem>> onDelete;

  @override
  ConsumerState<AutomaticDay> createState() => _AutomaticDayState();
}

class _AutomaticDayState extends ConsumerState<AutomaticDay>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(() => setState(() {}));
  _MomentFilter _filter = _MomentFilter.all;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final today = widget.today;
    final items = today.timelineItems;
    final filtered = switch (_filter) {
      _MomentFilter.all => items,
      _MomentFilter.places => items.where((item) => item.isPlaceEvent).toList(),
      _MomentFilter.personal => items.where((item) => item.isPersonal).toList(),
    };
    final entries = groupTimeline(filtered);
    final visits = items
        .where(
          (item) =>
              item.eventType == 'arrival' || item.eventType == 'new_place',
        )
        .length;
    final use24Hour = ref.watch(use24HourProvider);
    final mapOpen = _tabs.index == 1;
    final theme = Theme.of(context);
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.xl,
            AppSpacing.xl,
            0,
          ),
          sliver: SliverList.list(
            children: [
              widget.heading,
              const _TrackingBanner(),
              LocationCover(
                today: today,
                footer: Wrap(
                  spacing: 18,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (visits > 0)
                      _CoverStat(
                        Icons.place_outlined,
                        '$visits ${visits == 1 ? 'visit' : 'visits'}',
                      ),
                    _CoverStat(
                      Icons.timeline_rounded,
                      '${items.length} ${items.length == 1 ? 'moment' : 'moments'}',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              JournalTabs(const [
                (Icons.timeline_rounded, 'Timeline'),
                (Icons.map_outlined, 'Map'),
              ], controller: _tabs),
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      mapOpen ? 'Day route' : 'Day timeline',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (!mapOpen) _filterButton(theme),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (mapOpen)
                DayRouteMap(
                  items: items,
                  use24Hour: use24Hour,
                  onOpenMoment: (item) => showTimelineItemEditor(context, item),
                  currentPosition: TimelineItem.mapPoint(
                    today.latitude,
                    today.longitude,
                  ),
                  currentLabel: today.locationLabel,
                )
              else if (items.isEmpty && _filter == _MomentFilter.all)
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.my_location_rounded,
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(today.locationLabel),
                    subtitle: Text(
                      '${formatClockTime(DateTime.now(), use24Hour: use24Hour)} · ${today.weatherLabel}',
                    ),
                  ),
                )
              else if (filtered.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Text(switch (_filter) {
                      _MomentFilter.all => 'Your first recorded moment will appear here. You can also add a note.',
                      _MomentFilter.places => 'No place changes recorded yet.',
                      _MomentFilter.personal => 'Your notes, photos, moods and voice memos will appear here.',
                    }),
                  ),
                ),
            ],
          ),
        ),
        if (!mapOpen)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
            sliver: SliverList.builder(
              itemCount: entries.length,
              itemBuilder: (_, index) => TimelineEntryCard(
                entry: entries[index],
                isLast: index == entries.length - 1,
                onDelete: widget.onDelete,
              ),
            ),
          ),
        if (!mapOpen &&
            _filter == _MomentFilter.all &&
            today.currentStaySince != null)
          SliverToBoxAdapter(
            child: _HereSince(today.currentStaySince!, use24Hour: use24Hour),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }

  Widget _filterButton(ThemeData theme) => PopupMenuButton<_MomentFilter>(
    tooltip: 'Filter timeline',
    initialValue: _filter,
    onSelected: (filter) => setState(() => _filter = filter),
    itemBuilder: (_) => [
      for (final f in _MomentFilter.values)
        CheckedPopupMenuItem(
          value: f,
          checked: f == _filter,
          child: Text(f.label),
        ),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(
        vertical: AppSpacing.md,
        horizontal: AppSpacing.xs,
      ),
      child: Row(
        children: [
          Text(
            _filter.label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          Icon(
            Icons.expand_more_rounded,
            color: theme.colorScheme.primary,
            size: 18,
          ),
        ],
      ),
    ),
  );
}

/// Says when the day isn't being recorded, or only partly, and how to fix it.
/// It hides itself once that's done (checked when the app resumes).
class _TrackingBanner extends ConsumerStatefulWidget {
  const _TrackingBanner();

  @override
  ConsumerState<_TrackingBanner> createState() => _TrackingBannerState();
}

class _TrackingBannerState extends ConsumerState<_TrackingBanner> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(
      backgroundTrackingControllerProvider.select((state) => state.value),
    );
    if (_dismissed || status == null || !status.needsUser) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final message = switch (status) {
      BackgroundTrackingStatus.activeWhileInUse =>
        'Recording now. Choose "Allow all the time" so ChronoLoge can pick '
            'up again after your phone restarts or the app is closed.',
      BackgroundTrackingStatus.activeInAppOnly =>
        'Recording only while ChronoLoge is open. Choose "Allow all the '
            'time" so it can keep recording in the background.',
      BackgroundTrackingStatus.locationServicesDisabled =>
        'Your phone’s location is off, so nothing is being recorded. Turn it '
            'on to continue.',
      _ => 'Choose "Allow all the time" so ChronoLoge can record your day.',
    };
    final steps = defaultTargetPlatform == TargetPlatform.android
        ? 'Permissions → Location → Allow all the time'
        : 'Location → Always';
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.lg),
      color: colors.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  color: colors.onSecondaryContainer,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    'Keep your diary recording',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSecondaryContainer,
              ),
            ),
            if (status !=
                BackgroundTrackingStatus.locationServicesDisabled) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'In app settings: $steps',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => setState(() => _dismissed = true),
                  child: const Text('Not now'),
                ),
                const SizedBox(width: AppSpacing.xs),
                FilledButton.tonal(
                  onPressed: () => ref
                      .read(backgroundTrackingControllerProvider.notifier)
                      .openSettings(),
                  child: const Text('Open settings'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CoverStat extends StatelessWidget {
  const _CoverStat(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon),
        const SizedBox(width: AppSpacing.sm),
        Text(text),
      ],
    ),
  );
}

/// Shows since when the user has been at the current place.
class _HereSince extends StatelessWidget {
  const _HereSince(this.since, {required this.use24Hour});

  final DateTime since;
  final bool use24Hour;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final clock = formatClockTime(since, use24Hour: use24Hour);
    final label = DateUtils.isSameDay(since, DateTime.now())
        ? clock
        : '${MaterialLocalizations.of(context).formatMediumDate(since)}, '
              '$clock';

    return Padding(
      padding: const EdgeInsets.fromLTRB(62, 0, AppSpacing.xl, AppSpacing.xl),
      child: Row(
        children: [
          Icon(Icons.schedule_rounded, size: 18, color: colors.primary),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Text(
              'Here since $label',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
