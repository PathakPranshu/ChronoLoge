import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/diary_database.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/diary_entry_tile.dart';
import '../../../core/widgets/journal_cover.dart';
import '../viewmodels/entries_view_model.dart';
import '../viewmodels/trash_view_model.dart';
import 'diary_entry_page.dart';
import 'diary_view_page.dart';
import 'trash_page.dart';

/// Lets the user find diary days using a calendar or newest-first list.
class EntriesPage extends ConsumerWidget {
  const EntriesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(entriesViewModelProvider);

    return DefaultTabController(
      length: 2,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.xl,
            AppSpacing.xl,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: PageHeading('Entries')),
                  IconButton(
                    tooltip: 'Trash',
                    onPressed: () => _openTrash(context, ref),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              const JournalTabs([
                (Icons.calendar_month_outlined, 'Calendar'),
                (Icons.view_list_outlined, 'List'),
              ]),
              const SizedBox(height: AppSpacing.lg),
              Expanded(
                child: entries.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, stackTrace) => _EntriesError(
                    onRetry: () =>
                        ref.read(entriesViewModelProvider.notifier).refresh(),
                  ),
                  data: (entries) => TabBarView(
                    children: [
                      _CalendarView(entries: entries),
                      _EntriesList(entries: entries.entries),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CalendarView extends ConsumerWidget {
  const _CalendarView({required this.entries});

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  final EntriesState entries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = entries.visibleMonth;
    final firstDay = DateTime(month.year, month.month);
    final dayCount = DateTime(month.year, month.month + 1, 0).day;
    final leadingEmptyDays = firstDay.weekday - 1;
    final cellCount = ((leadingEmptyDays + dayCount + 6) ~/ 7) * 7;

    return RefreshIndicator(
      onRefresh: () => ref.read(entriesViewModelProvider.notifier).refresh(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: AppSpacing.xl),
        children: [
          JournalCover(
            caption: 'Diary calendar',
            title: _monthLabel(month),
            detail: _monthCount(
              entries.monthDays.where((day) => day['entry'] != null).length,
            ),
            detailIcon: Icons.bookmark_border_rounded,
          ),
          Row(
            children: [
              TextButton(
                onPressed: () => ref
                    .read(entriesViewModelProvider.notifier)
                    .showCurrentMonth(),
                child: const Text('This month'),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => ref
                    .read(entriesViewModelProvider.notifier)
                    .showPreviousMonth(),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: () =>
                    ref.read(entriesViewModelProvider.notifier).showNextMonth(),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              for (final weekday in _weekdays)
                Expanded(
                  child: Text(
                    weekday,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 0.9,
            ),
            itemCount: cellCount,
            itemBuilder: (context, index) {
              final day = index - leadingEmptyDays + 1;
              if (day < 1 || day > dayCount) return const SizedBox.shrink();

              final dayData = entries.monthDays[day - 1];
              final entry = dayData['entry'] as DiaryEntryMap?;
              return _CalendarDay(
                day: day,
                hasEntry: entry != null,
                isToday: _isToday(month.year, month.month, day),
                onTap: () => _openDiaryEntry(
                  context,
                  ref,
                  DateTime(month.year, month.month, day),
                  hasData: entry != null,
                ),
              );
            },
          ),
          if (entries.monthDays.any((day) => day['entry'] != null)) ...[
            const SizedBox(height: AppSpacing.xl),
            Text(
              'Latest this month',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.md),
            for (final entry
                in entries.monthDays.reversed
                    .map((day) => day['entry'])
                    .whereType<DiaryEntryMap>()
                    .take(3))
              DiaryEntryTile(
                entry: entry,
                onTap: () => _openDiaryEntry(
                  context,
                  ref,
                  DateTime.parse(entry['date'] as String),
                  hasData: true,
                ),
              ),
          ],
        ],
      ),
    );
  }

  String _monthCount(int count) =>
      count == 1 ? '1 day with entries' : '$count days with entries';

  String _monthLabel(DateTime month) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[month.month - 1]} ${month.year}';
  }

  bool _isToday(int year, int month, int day) {
    final today = DateTime.now();
    return today.year == year && today.month == month && today.day == day;
  }
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.day,
    required this.hasEntry,
    required this.isToday,
    required this.onTap,
  });

  final int day;
  final bool hasEntry;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xs),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Ink(
            decoration: BoxDecoration(
              color: isToday
                  ? colors.primary
                  : hasEntry
                  ? colors.surfaceContainerHigh
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: isToday ? Border.all(color: colors.primary) : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$day',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: isToday ? colors.onPrimary : colors.onSurface,
                    fontWeight: isToday || hasEntry
                        ? FontWeight.w700
                        : FontWeight.w400,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                SizedBox(
                  width: 5,
                  height: 5,
                  child: hasEntry
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            color: isToday ? colors.onPrimary : colors.primary,
                            shape: BoxShape.circle,
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EntriesList extends ConsumerWidget {
  const _EntriesList({required this.entries});

  final List<DiaryEntryMap> entries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (entries.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => ref.read(entriesViewModelProvider.notifier).refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 180),
            Icon(Icons.menu_book_outlined, size: 42),
            SizedBox(height: AppSpacing.md),
            Text(
              'Your diary entries will appear here.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => ref.read(entriesViewModelProvider.notifier).refresh(),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: AppSpacing.xl),
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final entry = entries[index];
          final date = DateTime.tryParse(entry['date'] as String? ?? '');
          return DiaryEntryTile(
            entry: entry,
            onTap: date == null
                ? null
                : () => _openDiaryEntry(context, ref, date, hasData: true),
          );
        },
      ),
    );
  }
}

Future<void> _openTrash(BuildContext context, WidgetRef ref) async {
  ref.invalidate(trashViewModelProvider);
  await Navigator.of(context)
      .push<void>(MaterialPageRoute(builder: (context) => const TrashPage()));
  if (!context.mounted) return;
  await ref.read(entriesViewModelProvider.notifier).refresh();
}

Future<void> _openDiaryEntry(
  BuildContext context,
  WidgetRef ref,
  DateTime date, {
  required bool hasData,
}) async {
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (context) =>
          hasData ? DiaryViewPage(date: date) : DiaryEntryPage(date: date),
    ),
  );
  if (saved == true) {
    await ref.read(entriesViewModelProvider.notifier).refresh();
  }
}

class _EntriesError extends StatelessWidget {
  const _EntriesError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FilledButton.tonalIcon(
        onPressed: onRetry,
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Try again'),
      ),
    );
  }
}
