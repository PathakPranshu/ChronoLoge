import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/timeline_entry.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/day_route_map.dart';
import '../../../core/widgets/journal_cover.dart';
import '../../../core/widgets/messages.dart';
import '../../today/views/snippet_dialog.dart';
import '../../today/views/timeline_entry_card.dart';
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

    final moved = await tryOrShow(
      context,
      ref.read(diaryViewModelProvider(_dateKey).notifier).moveToTrash,
      'Could not move this entry to Trash.',
    );
    if (moved && context.mounted) Navigator.pop(context, true);
  }
}

class _DiaryTimeline extends ConsumerWidget {
  const _DiaryTimeline({required this.dateKey});

  final String dateKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(diaryViewModelProvider(dateKey))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stackTrace) => RetryView(
            onRetry: () => ref.invalidate(diaryViewModelProvider(dateKey)),
          ),
          data: (day) {
            final entries = groupTimeline(day.timelineItems);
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
                  if (index > 0) {
                    return TimelineEntryCard(
                      entry: entries[index - 1],
                      isLast: index == entries.length,
                    );
                  }
                  return entries.isEmpty
                      ? const _EmptyTimeline()
                      : _buildHeading(context);
                },
              ),
            );
          },
        );
  }

  Widget _buildHeading(BuildContext context) {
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
}

class _EmptyTimeline extends StatelessWidget {
  const _EmptyTimeline();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 160),
      child: Column(
        children: [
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
}

/// The route of a saved day on a map.
class _SavedDayMap extends ConsumerWidget {
  const _SavedDayMap({required this.dateKey});

  final String dateKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(diaryViewModelProvider(dateKey));
    return Scaffold(
      appBar: AppBar(title: const Text('Day route')),
      body: SafeArea(
        child: day.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => RetryView(
            onRetry: () => ref.invalidate(diaryViewModelProvider(dateKey)),
          ),
          data: (data) => ListView(
            padding: AppSpacing.page,
            children: [
              Text(
                formatFriendlyDate(DateTime.parse(dateKey)),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.lg),
              DayRouteMap(
                items: data.timelineItems,
                use24Hour: ref.watch(use24HourProvider),
                onOpenMoment: (item) => showTimelineItemEditor(context, item),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
