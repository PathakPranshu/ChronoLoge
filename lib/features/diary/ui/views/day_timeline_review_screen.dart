import 'package:chronologe/core/utils/date_formatters.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/routes.dart';
import '../../data/models/create_diary_models.dart';
import '../../data/repositories/diary_view_repository.dart';
import '../../shared/widgets/mood_face_icon.dart';
import '../viewmodels/create_diary_viewmodel.dart';
import 'moments_story_screen.dart';
import 'photo_viewer_screen.dart';
import 'widgets/encrypted_photo_tile.dart';

class DayTimelineReviewScreen extends ConsumerStatefulWidget {
  const DayTimelineReviewScreen({
    super.key,
    this.date,
    this.readOnly = false,
  });

  final String? date;
  final bool readOnly;

  @override
  ConsumerState<DayTimelineReviewScreen> createState() =>
      _DayTimelineReviewScreenState();
}

class _DayTimelineReviewScreenState
    extends ConsumerState<DayTimelineReviewScreen> {
  @override
  void initState() {
    super.initState();
    if (!widget.readOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final state = ref.read(createDiaryViewModelProvider);
        final targetDate = widget.date ?? state.date;
        if (state.isLoading || state.date != targetDate) {
          ref.read(createDiaryViewModelProvider.notifier).initialize(
                date: targetDate,
                initialMood: state.selectedMood,
              );
        }
      });
    }
  }

  Future<void> _openMomentStories(
    String date,
    List<DayMomentItem> moments, {
    int initialIndex = 0,
  }) async {
    if (moments.isEmpty) return;
    await context.push(
      Routes.momentStories,
      extra: MomentsStoryArgs(
        date: date,
        moments: moments,
        initialIndex: initialIndex,
      ),
    );
  }

  Future<void> _openMomentPhotoViewer(
    DayMomentItem moment,
    int photoIndex,
  ) async {
    final photos = moment.photos
        .map(
          (media) => DayPhotoItem(
            filePath: media.filePath,
            source: CreateDiaryMediaSource.moment,
            momentId: moment.id,
            momentMediaId: media.id,
            capturedAt: moment.capturedAt,
          ),
        )
        .toList(growable: false);

    if (photos.isEmpty) return;
    await context.push(
      Routes.photoViewer,
      extra: PhotoViewerArgs(photos: photos, initialIndex: photoIndex),
    );
  }

  Future<void> _confirmDeleteLocation(TrackedLocationItem location) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove Location?'),
        content: Text(
          'Remove "${location.placeName}" and its linked weather readings from '
          "today's timeline? You can restore it within 30 days from Trash.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref
          .read(createDiaryViewModelProvider.notifier)
          .removeLocation(location.id);
    }
  }

  Future<void> _confirmDeleteMoment(DayMomentItem moment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove Moment?'),
        content: const Text(
          'Move this moment (including its note, photos, and voice memos) to '
          'the Recycle Bin? You can restore it within 30 days.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref
          .read(createDiaryViewModelProvider.notifier)
          .removeMoment(moment.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final bool isLoading;
    final List<DayTimelineEntry> timelineItems;
    final String resolvedDate;

    if (widget.readOnly) {
      resolvedDate = widget.date ?? AppDateFormatters.dbKey(DateTime.now());
      final asyncTimeline = ref.watch(dayTimelineReadOnlyProvider(resolvedDate));
      isLoading = asyncTimeline.isLoading;
      timelineItems = asyncTimeline.value ?? const [];
    } else {
      final state = ref.watch(createDiaryViewModelProvider);
      resolvedDate = widget.date ?? state.date;
      isLoading = state.isLoading;
      timelineItems = state.timelineItems;

      ref.listen<CreateDiaryState>(createDiaryViewModelProvider, (prev, next) {
        if (next.statusMessage != null &&
            next.statusMessage != prev?.statusMessage) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(next.statusMessage!)));
        }
        if (next.errorMessage != null &&
            next.errorMessage != prev?.errorMessage) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(next.errorMessage!)));
        }
      });
    }

    final parsedDate = DateTime.tryParse(resolvedDate) ?? DateTime.now();
    final moments = timelineItems
        .whereType<MomentTimelineEntry>()
        .map((e) => e.moment)
        .toList(growable: false);

    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Timeline & Moments'),
            Text(
              AppDateFormatters.shortDate(parsedDate),
              style: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          if (!isLoading && moments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                onPressed: () => _openMomentStories(resolvedDate, moments),
                icon: const Icon(Icons.amp_stories_rounded, size: 20),
                label: const Text('Stories'),
              ),
            ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : timelineItems.isEmpty
              ? _EmptyTimelineView(colors: colors, textTheme: textTheme)
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  itemCount: timelineItems.length,
                  itemBuilder: (context, index) {
                    final entry = timelineItems[index];
                    final isFirst = index == 0;
                    final isLast = index == timelineItems.length - 1;

                    return _TimelineRailItem(
                      isFirst: isFirst,
                      isLast: isLast,
                      nodeIcon: switch (entry) {
                        LocationTimelineEntry() => Icon(
                            Icons.location_on_rounded,
                            size: 16,
                            color: colors.primary,
                          ),
                        MomentTimelineEntry(:final moment) =>
                          moment.mood != null
                              ? MoodFaceIcon(
                                  mood: moment.mood!,
                                  size: 16,
                                  showCircle: false,
                                  usePillIcon: true,
                                )
                              : Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 16,
                                  color: colors.tertiary,
                                ),
                      },
                      nodeBackground: switch (entry) {
                        LocationTimelineEntry() =>
                          colors.primaryContainer.withValues(alpha: 0.75),
                        MomentTimelineEntry(:final moment) =>
                          moment.mood != null
                              ? moment.mood!
                                    .colorsOf(context)
                                    .backgroundColor
                                    .withValues(alpha: 0.75)
                              : colors.tertiaryContainer,
                      },
                      child: switch (entry) {
                        LocationTimelineEntry(
                          :final location,
                          :final weatherSnapshots,
                        ) =>
                          _LocationTimelineCard(
                            location: location,
                            weatherSnapshots: weatherSnapshots,
                            onDelete: widget.readOnly
                                ? null
                                : () => _confirmDeleteLocation(location),
                          ),
                        MomentTimelineEntry(:final moment) =>
                          _MomentTimelineCard(
                            moment: moment,
                            onTap: () {
                              final momentIdx = moments.indexWhere(
                                (m) => m.id == moment.id,
                              );
                              _openMomentStories(
                                resolvedDate,
                                moments,
                                initialIndex: momentIdx < 0 ? 0 : momentIdx,
                              );
                            },
                            onPhotoTap: (photoIdx) =>
                                _openMomentPhotoViewer(moment, photoIdx),
                            onDelete: widget.readOnly
                                ? null
                                : () => _confirmDeleteMoment(moment),
                          ),
                      },
                    );
                  },
                ),
    );
  }
}

class _TimelineRailItem extends StatelessWidget {
  const _TimelineRailItem({
    required this.isFirst,
    required this.isLast,
    required this.nodeIcon,
    required this.nodeBackground,
    required this.child,
  });

  final bool isFirst;
  final bool isLast;
  final Widget nodeIcon;
  final Color nodeBackground;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final lineColor = Theme.of(
      context,
    ).colorScheme.outlineVariant.withValues(alpha: 0.75);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 34,
            child: Column(
              children: [
                Container(
                  width: 2,
                  height: 14,
                  color: isFirst ? Colors.transparent : lineColor,
                ),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: nodeBackground,
                    shape: BoxShape.circle,
                  ),
                  child: Center(child: nodeIcon),
                ),
                Expanded(
                  child: Container(
                    width: 2,
                    color: isLast ? Colors.transparent : lineColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _LocationTimelineCard extends StatelessWidget {
  const _LocationTimelineCard({
    required this.location,
    required this.weatherSnapshots,
    this.onDelete,
  });

  final TrackedLocationItem location;
  final List<WeatherSnapshotItem> weatherSnapshots;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final timeRange = location.departedAt != null
        ? '${AppDateFormatters.clock(location.arrivedAt)} – '
              '${AppDateFormatters.clock(location.departedAt!)}'
        : 'Arrived ${AppDateFormatters.clock(location.arrivedAt)}';

    return Container(
      padding: EdgeInsets.fromLTRB(14, 12, onDelete != null ? 8 : 14, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$timeRange · Visit',
                  style: textTheme.labelMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onDelete != null)
                IconButton(
                  tooltip: 'Remove location',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  onPressed: onDelete,
                ),
            ],
          ),
          if (onDelete == null) const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              location.placeName,
              style: textTheme.titleMedium?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (location.areaName.isNotEmpty) ...[
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                location.areaName,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
          if (weatherSnapshots.isNotEmpty) ...[
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 8),
            for (final snapshot in weatherSnapshots)
              Padding(
                padding: const EdgeInsets.only(bottom: 4, right: 8),
                child: Row(
                  children: [
                    Text(
                      AppDateFormatters.clock(snapshot.observedAt),
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(
                      Icons.wb_cloudy_outlined,
                      size: 14,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${snapshot.weatherLabel} · '
                        '${snapshot.temperatureC.round()}°C',
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _MomentTimelineCard extends StatelessWidget {
  const _MomentTimelineCard({
    required this.moment,
    required this.onTap,
    required this.onPhotoTap,
    this.onDelete,
  });

  final DayMomentItem moment;
  final VoidCallback onTap;
  final ValueChanged<int> onPhotoTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final mood = moment.mood;
    final photos = moment.photos;
    final voiceMemos = moment.voiceMemos;

    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 12, onDelete != null ? 8 : 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '${AppDateFormatters.clock(moment.capturedAt)} · Moment',
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.tertiary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (mood != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: mood
                            .colorsOf(context)
                            .backgroundColor
                            .withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        mood.label,
                        style: textTheme.labelSmall?.copyWith(
                          color: mood.colorsOf(context).iconColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (onDelete != null)
                    IconButton(
                      tooltip: 'Remove moment',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                      onPressed: onDelete,
                    ),
                ],
              ),
              if (onDelete == null) const SizedBox(height: 6),
              if (moment.note != null && moment.note!.trim().isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    moment.note!.trim(),
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurface,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
              if (photos.isNotEmpty) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 68,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: photos.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      return EncryptedPhotoTile(
                        filePath: photos[index].filePath,
                        size: 68,
                        borderRadius: 12,
                        onTap: () => onPhotoTap(index),
                      );
                    },
                  ),
                ),
              ],
              if (voiceMemos.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final memo in voiceMemos)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 14,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Voice Memo · ${_formatDuration(memo.durationMs)}',
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _formatDuration(int? durationMs) {
    final totalSeconds = ((durationMs ?? 0) / 1000).round();
    final minutes = totalSeconds ~/ 60;
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

class _EmptyTimelineView extends StatelessWidget {
  const _EmptyTimelineView({required this.colors, required this.textTheme});

  final ColorScheme colors;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.timeline_rounded,
              size: 48,
              color: colors.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 14),
            Text(
              'No locations or moments yet',
              style: textTheme.titleMedium?.copyWith(color: colors.onSurface),
            ),
            const SizedBox(height: 6),
            Text(
              'Tracked places, weather check-ins, and captured moments for '
              'this day will appear here chronologically.',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}