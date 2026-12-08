import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/timeline_entry.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/day_route_map.dart';
import '../../../core/widgets/journal_cover.dart';
import '../../../core/widgets/journal_event_card.dart';
import '../../today/views/today_page.dart';
import '../../tracking/views/trip_report_page.dart';
import '../../settings/models/app_settings.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../viewmodels/diary_view_model.dart';
import 'diary_entry_page.dart';
import '../../../core/themes/app_tokens.dart';

/// Shows a saved day using separate Timeline and Summary tabs.
class DiaryViewPage extends ConsumerWidget {
  const DiaryViewPage({
    required this.date,
    this.openSummary = false,
    super.key,
  });

  final DateTime date;
  final bool openSummary;

  String get _dateKey => formatDateKey(date);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 2,
      initialIndex: openSummary ? 1 : 0,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            formatFriendlyDate(date),
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.normal),
          ),
          actions: [
            IconButton(
              tooltip: 'Move entry to Trash',
              onPressed: () => _moveToTrash(context, ref),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(60),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.xl,
                0,
                AppSpacing.xl,
                AppSpacing.sm,
              ),
              child: JournalTabs([
                (Icons.timeline_rounded, 'Timeline'),
                (Icons.notes_rounded, 'Summary'),
              ]),
            ),
          ),
        ),
        body: TabBarView(
          children: [
            _DiaryTimeline(dateKey: _dateKey),
            DiaryEntryPage(date: date, embedded: true),
          ],
        ),
      ),
    );
  }

  Future<void> _moveToTrash(BuildContext context, WidgetRef ref) async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Move entry to Trash?',
      message: 'You can restore this diary entry from Trash for 30 days.',
      confirmLabel: 'Move to Trash',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
    );
    if (!confirmed || !context.mounted) return;

    try {
      await ref.read(diaryViewModelProvider(_dateKey).notifier).moveToTrash();
      if (!context.mounted) return;
      Navigator.pop(context, true);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not move this entry to Trash.')),
      );
    }
  }
}

class _DiaryTimeline extends ConsumerWidget {
  const _DiaryTimeline({required this.dateKey});

  final String dateKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeline = ref.watch(diaryViewModelProvider(dateKey));
    final timeFormat =
        ref.watch(settingsViewModelProvider).value?.timeFormat ??
        TimeFormat.hour24;

    return timeline.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) => Center(
        child: FilledButton.tonalIcon(
          onPressed: () => ref.invalidate(diaryViewModelProvider(dateKey)),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
      ),
      data: (state) {
        if (state.timelineItems.isEmpty) {
          return RefreshIndicator(
            onRefresh: () =>
                ref.read(diaryViewModelProvider(dateKey).notifier).refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(AppSpacing.xxl),
              children: const [
                SizedBox(height: 160),
                Icon(Icons.timeline_rounded, size: 42),
                SizedBox(height: AppSpacing.md),
                Text(
                  'No timeline data was collected for this day.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
        }

        final entries = groupTimeline(state.timelineItems);
        final use24Hour = timeFormat == TimeFormat.hour24;
        return RefreshIndicator(
          onRefresh: () =>
              ref.read(diaryViewModelProvider(dateKey).notifier).refresh(),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              AppSpacing.xl,
              AppSpacing.xl,
              AppSpacing.xxxl,
            ),
            itemCount: entries.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Day timeline',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => _SavedDayMap(dateKey: dateKey),
                          ),
                        ),
                        icon: const Icon(Icons.map_outlined),
                        label: const Text('View map'),
                      ),
                    ],
                  ),
                );
              }
              final isLast = index == entries.length;
              switch (entries[index - 1]) {
                case StayEntry(:final head?, :final updates, :final merged):
                  return JournalEventCard(
                    key: ValueKey(head.id),
                    item: head,
                    updates: updates,
                    merged: merged,
                    use24Hour: use24Hour,
                    isLast: isLast,
                    onEdit: () => showTimelineItemEditor(context, ref, head),
                    onEditUpdate: (item) =>
                        showTimelineItemEditor(context, ref, item),
                  );
                case TripEntry trip:
                  return TripCard(
                    key: ValueKey('trip-${trip.items.first.id}'),
                    trip: trip,
                    use24Hour: use24Hour,
                    isLast: isLast,
                    onEditItem: (item) =>
                        showTimelineItemEditor(context, ref, item),
                    onOpen: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            TripReportPage(trip: trip, use24Hour: use24Hour),
                      ),
                    ),
                  );
                case StayEntry stay:
                  return StayCard(
                    key: ValueKey('stay-${stay.items.first.id}'),
                    stay: stay,
                    use24Hour: use24Hour,
                    isLast: isLast,
                    onEditItem: (item) =>
                        showTimelineItemEditor(context, ref, item),
                  );
                case SingleEntry(:final item):
                  return JournalEventCard(
                    key: ValueKey(item.id),
                    item: item,
                    use24Hour: use24Hour,
                    isLast: isLast,
                    onEdit: item.source.startsWith('health:')
                        ? null
                        : () => showTimelineItemEditor(context, ref, item),
                  );
              }
            },
          ),
        );
      },
    );
  }
}

class _SavedDayMap extends ConsumerWidget {
  const _SavedDayMap({required this.dateKey});
  final String dateKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(diaryViewModelProvider(dateKey));
    final use24Hour =
        (ref.watch(settingsViewModelProvider).value?.timeFormat ??
            TimeFormat.hour24) ==
        TimeFormat.hour24;
    return Scaffold(
      appBar: AppBar(title: const Text('Day route')),
      body: SafeArea(
        child: day.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: TextButton(
              onPressed: () => ref.invalidate(diaryViewModelProvider(dateKey)),
              child: const Text('Try again'),
            ),
          ),
          data: (data) => ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              AppSpacing.sm,
              AppSpacing.xl,
              AppSpacing.xxxl,
            ),
            children: [
              Text(
                formatFriendlyDate(DateTime.parse(dateKey)),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.lg),
              DayRouteMap(
                items: data.timelineItems,
                use24Hour: use24Hour,
                onOpenMoment: (item) =>
                    showTimelineItemEditor(context, ref, item),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
