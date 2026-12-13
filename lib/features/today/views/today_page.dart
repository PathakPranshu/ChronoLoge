import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/constants/media_constants.dart';
import '../../../core/models/timeline_entry.dart';
import '../../../core/models/timeline_item.dart';
import '../../../core/services/background_location_service.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/utils/file_helpers.dart';
import '../../../core/widgets/encrypted_media_image.dart';
import '../../../core/widgets/journal_editor.dart';
import '../../../core/widgets/mood_picker.dart';
import '../../../core/widgets/journal_cover.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/day_route_map.dart';
import '../../../core/widgets/journal_event_card.dart';
import '../../../core/widgets/place_photo_button.dart';
import '../../../core/widgets/voice_memo_player.dart';
import '../../entries/viewmodels/diary_view_model.dart';
import '../../places/services/place_search_service.dart';
import '../../tracking/views/trip_report_page.dart';
import '../../settings/models/app_settings.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';
import '../viewmodels/today_view_model.dart';
import 'location_picker_dialog.dart';
import 'voice_memo_dialog.dart';
import '../../../core/themes/app_tokens.dart';

/// The main diary page for the current day.
///
/// Automatic mode shows the timeline and map. Manual mode shows the editable
/// summary. All saving work is passed to TodayViewModel.
class TodayPage extends ConsumerStatefulWidget {
  const TodayPage({super.key});

  @override
  ConsumerState<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends ConsumerState<TodayPage> {
  final TextEditingController _titleController = TextEditingController();
  final _textController = JournalController();
  Timer? _autoSaveTimer;
  String? _loadedDate;
  // The day with edits not saved yet. The document is only serialized when
  // saving, not on every keystroke.
  String? _draftDate;
  (String, String, String?)? _loadedContent;
  StreamSubscription<dynamic>? _documentChanges;
  late TodayViewModel _model;
  bool _saveInProgress = false;

  @override
  void dispose() {
    _documentChanges?.cancel();
    _autoSaveTimer?.cancel();
    final draft = _takeDraft();
    if (draft != null) {
      unawaited(
        _model.saveManualContent(
          dateKey: draft.date,
          title: draft.title,
          text: draft.text,
          richText: draft.rich,
        ),
      );
    }
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _model = ref.read(todayViewModelProvider.notifier);
    final today = ref.watch(todayViewModelProvider);
    final todayValue = today.value;
    final timeFormat = ref.watch(
      settingsViewModelProvider.select(
        (settings) => settings.value?.timeFormat ?? TimeFormat.hour24,
      ),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: today.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stackTrace) => _TodayError(
            onRetry: () => ref.read(todayViewModelProvider.notifier).refresh(),
          ),
          data: (today) {
            final saved = (today.title, today.text, today.richText);
            if (_loadedDate != today.dateKey ||
                (_loadedContent != saved &&
                    _draftDate == null &&
                    !_saveInProgress)) {
              _loadedDate = today.dateKey;
              _titleController.text = today.title;
              _documentChanges?.cancel();
              _textController.load(today.text, today.richText);
              _documentChanges = _textController.document.changes.listen(
                (_) => _queueAutoSave(),
              );
            }
            _loadedContent = saved;
            final content = _TodayContent(
              today: today,
              titleController: _titleController,
              textController: _textController,
              timeFormat: timeFormat,
              onManualContentChanged: _queueAutoSave,
              onTextEditingFinished: _flushAutoSave,
              onMoodSelected: (mood) =>
                  ref.read(todayViewModelProvider.notifier).setMood(mood),
              onAutomaticModeChanged: _changeMode,
              onEditSnippet: (item) =>
                  showTimelineItemEditor(context, ref, item),
              onDeleteSnippet: _deleteSnippet,
              onDeleteImage: _deleteImage,
              onDeleteVoiceMemo: _deleteVoiceMemo,
              onPickImages: _pickImages,
              onRecordVoiceMemo: () => _recordVoiceMemo(today.dateKey),
            );
            return today.isAutomaticMode
                ? RefreshIndicator(
                    onRefresh: () => ref
                        .read(todayViewModelProvider.notifier)
                        .refreshNeighbourhoods(),
                    child: content,
                  )
                : content;
          },
        ),
      ),
      floatingActionButton: todayValue == null || !todayValue.isAutomaticMode
          ? null
          : FloatingActionButton.extended(
              tooltip: 'Add snippet',
              label: const Text('Add note'),
              onPressed: todayValue.isAddingSnippet
                  ? null
                  : () => _addSnippet(todayValue, timeFormat),
              icon: todayValue.isAddingSnippet
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.edit_note_rounded),
            ),
    );
  }

  void _queueAutoSave() {
    _draftDate = _loadedDate;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 750), _flushAutoSave);
  }

  ({String date, String title, String text, String rich})? _takeDraft() {
    final date = _draftDate;
    if (date == null) return null;
    _draftDate = null;
    return (
      date: date,
      title: _titleController.text,
      text: _textController.text,
      rich: _textController.json,
    );
  }

  Future<void> _flushAutoSave() async {
    _autoSaveTimer?.cancel();
    if (_saveInProgress) return;

    final draft = _takeDraft();
    if (draft == null) return;
    _saveInProgress = true;
    try {
      await _model.saveManualContent(
        dateKey: draft.date,
        title: draft.title,
        text: draft.text,
        richText: draft.rich,
      );
    } catch (_) {
      _draftDate ??= draft.date;
      if (mounted) _showError('Could not autosave your changes.');
    } finally {
      _saveInProgress = false;
      if (_draftDate != null && mounted) {
        _autoSaveTimer = Timer(
          const Duration(milliseconds: 750),
          _flushAutoSave,
        );
      }
    }
  }

  Future<void> _changeMode(bool isAutomatic) async {
    if (isAutomatic) await _flushAutoSave();
    await ref
        .read(todayViewModelProvider.notifier)
        .setAutomaticMode(isAutomatic);
  }

  Future<void> _addSnippet(TodayState today, TimeFormat timeFormat) async {
    final draft = await showDialog<_SnippetDraft>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _SnippetDialog(
        dateKey: today.dateKey,
        timeFormat: timeFormat,
        locationLabel: today.locationLabel,
        weatherLabel: today.weatherLabel,
        timeline: today.timelineItems,
        near: today.latitude == null || today.longitude == null
            ? null
            : LatLng(today.latitude!, today.longitude!),
      ),
    );
    if (draft == null || !mounted) return;

    try {
      await ref
          .read(todayViewModelProvider.notifier)
          .addSnippet(
            occurredAt: draft.occurredAt,
            text: draft.text,
            mood: draft.mood,
            images: draft.newImages,
            voiceMemoLocations: draft.newVoiceMemoLocations,
            locationLabel: today.locationLabel,
            weatherLabel: today.weatherLabel,
            place: draft.place,
          );
    } catch (_) {
      if (mounted) _showError('Could not save that snippet.');
    }
  }

  Future<void> _pickImages() async {
    try {
      final date = _loadedDate;
      final paths = await ref
          .read(todayViewModelProvider.notifier)
          .pickImages();
      if (mounted && date == _loadedDate) _textController.insertPhotos(paths);
    } catch (_) {
      if (mounted) _showError('Could not add those images. Please try again.');
    }
  }

  Future<void> _recordVoiceMemo(String dateKey) async {
    try {
      final recordedPath = await showVoiceMemoDialog(context, dateKey: dateKey);
      if (recordedPath == null || !mounted) return;
      await ref
          .read(todayViewModelProvider.notifier)
          .addVoiceMemo(recordedPath);
    } catch (_) {
      if (mounted) {
        _showError('Could not add that voice memo.');
      }
    }
  }

  Future<void> _deleteImage(String imageLocation) async {
    if (!await _confirmDelete('image')) return;
    try {
      await ref
          .read(todayViewModelProvider.notifier)
          .deleteImage(imageLocation);
      if (mounted) _textController.removePhoto(imageLocation);
    } catch (_) {
      if (mounted) _showError('Could not delete that image.');
    }
  }

  Future<void> _deleteVoiceMemo(String audioLocation) async {
    if (!await _confirmDelete('voice memo')) return;
    try {
      await ref
          .read(todayViewModelProvider.notifier)
          .deleteVoiceMemo(audioLocation);
    } catch (_) {
      if (mounted) _showError('Could not delete that voice memo.');
    }
  }

  Future<void> _deleteSnippet(List<TimelineItem> items) async {
    final many = items.length > 1;
    if (!await _confirmDelete(many ? '${items.length} updates' : 'snippet')) {
      return;
    }
    try {
      await ref.read(todayViewModelProvider.notifier).deleteSnippets(items);
    } catch (_) {
      if (mounted) {
        _showError(
          many
              ? 'Could not delete those updates.'
              : 'Could not delete that snippet.',
        );
      }
    }
  }

  Future<bool> _confirmDelete(String itemName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $itemName?'),
        content: itemName == 'snippet'
            ? null
            : Text(
                itemName.endsWith('updates')
                    ? 'These $itemName will be permanently removed.'
                    : 'This $itemName will be permanently removed.',
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

// Lays out either automatic mode or manual mode below the page heading.
class _TodayContent extends StatelessWidget {
  const _TodayContent({
    required this.today,
    required this.titleController,
    required this.textController,
    required this.timeFormat,
    required this.onManualContentChanged,
    required this.onTextEditingFinished,
    required this.onMoodSelected,
    required this.onAutomaticModeChanged,
    required this.onEditSnippet,
    required this.onDeleteSnippet,
    required this.onDeleteImage,
    required this.onDeleteVoiceMemo,
    required this.onPickImages,
    required this.onRecordVoiceMemo,
  });

  final TodayState today;
  final TextEditingController titleController;
  final JournalController textController;
  final TimeFormat timeFormat;
  final VoidCallback onManualContentChanged;
  final VoidCallback onTextEditingFinished;
  final ValueChanged<String> onMoodSelected;
  final ValueChanged<bool> onAutomaticModeChanged;
  final ValueChanged<TimelineItem> onEditSnippet;
  final ValueChanged<List<TimelineItem>> onDeleteSnippet;
  final ValueChanged<String> onDeleteImage;
  final ValueChanged<String> onDeleteVoiceMemo;
  final VoidCallback onPickImages;
  final VoidCallback onRecordVoiceMemo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final heading = Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: PageHeading('Today')),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: const [
                  ButtonSegment(value: true, label: Text('Auto')),
                  ButtonSegment(value: false, label: Text('Manual')),
                ],
                selected: {today.isAutomaticMode},
                onSelectionChanged: (selection) =>
                    onAutomaticModeChanged(selection.first),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            today.dateLabel,
            style: theme.textTheme.titleMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    if (today.isAutomaticMode) {
      return _AutomaticDay(
        today: today,
        heading: heading,
        timeFormat: timeFormat,
        onItemTap: onEditSnippet,
        onItemDelete: onDeleteSnippet,
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xl,
        AppSpacing.xl,
        100,
      ),
      children: [
        heading,
        _LocationCover(
          today: today,
          use24Hour: timeFormat == TimeFormat.hour24,
        ),
        const SizedBox(height: AppSpacing.xxl),
        TextField(
          controller: titleController,
          style: theme.textTheme.headlineSmall,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => onManualContentChanged(),
          onTapOutside: (_) {
            FocusManager.instance.primaryFocus?.unfocus();
            onTextEditingFinished();
          },
          decoration: journalTitleDecoration(context),
        ),
        const SizedBox(height: AppSpacing.lg),
        JournalEditor(controller: textController, images: today.imageLocations),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            MoodPicker(selectedMood: today.mood, onSelected: onMoodSelected),
            const SizedBox(width: AppSpacing.md),
            IconButton.filledTonal(
              tooltip: 'Record voice memo',
              onPressed: onRecordVoiceMemo,
              icon: Icon(Icons.mic_none_rounded, color: colors.primary),
            ),
            const SizedBox(width: AppSpacing.md),
            IconButton.filledTonal(
              tooltip: 'Add images',
              onPressed: today.isPickingImages ? null : onPickImages,
              icon: today.isPickingImages
                  ? SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.primary,
                      ),
                    )
                  : Icon(
                      Icons.add_photo_alternate_outlined,
                      color: colors.primary,
                    ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Align(
          alignment: Alignment.centerRight,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Text(
              today.isSavingText ? 'Saving...' : 'Changes save automatically',
              key: ValueKey(today.isSavingText),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
        if (today.voiceMemoLocations.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxxl),
          Text(
            'Voice memos',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          for (
            var index = 0;
            index < today.voiceMemoLocations.length;
            index++
          ) ...[
            VoiceMemoPlayer(
              audioLocation: today.voiceMemoLocations[index],
              memoNumber: index + 1,
              showProgress: true,
              onDelete: () =>
                  onDeleteVoiceMemo(today.voiceMemoLocations[index]),
            ),
            if (index != today.voiceMemoLocations.length - 1)
              const SizedBox(height: AppSpacing.sm),
          ],
        ],
        if (today.imageLocations.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxxl),
          Text(
            'Photos',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            height: 190,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: today.imageLocations.length,
              separatorBuilder: (context, index) =>
                  const SizedBox(width: AppSpacing.md),
              itemBuilder: (context, index) => _DiaryImage(
                imageLocation: today.imageLocations[index],
                onDelete: () => onDeleteImage(today.imageLocations[index]),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

enum _MomentFilter {
  all('All moments'),
  places('Places'),
  personal('Personal');

  const _MomentFilter(this.label);
  final String label;
}

class _AutomaticDay extends StatefulWidget {
  const _AutomaticDay({
    required this.today,
    required this.heading,
    required this.timeFormat,
    required this.onItemTap,
    required this.onItemDelete,
  });
  final TodayState today;
  final Widget heading;
  final TimeFormat timeFormat;
  final ValueChanged<TimelineItem> onItemTap;
  final ValueChanged<List<TimelineItem>> onItemDelete;
  @override
  State<_AutomaticDay> createState() => _AutomaticDayState();
}

class _AutomaticDayState extends State<_AutomaticDay>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  _MomentFilter _filter = _MomentFilter.all;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)..addListener(_changeTab);
  }

  void _changeTab() => setState(() {});

  @override
  void dispose() {
    _tabs.removeListener(_changeTab);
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
    final use24Hour = widget.timeFormat == TimeFormat.hour24;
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
              const _AlwaysLocationBanner(),
              _LocationCover(
                today: today,
                use24Hour: use24Hour,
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
                  if (!mapOpen)
                    PopupMenuButton<_MomentFilter>(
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
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (mapOpen)
                DayRouteMap(
                  items: items,
                  use24Hour: use24Hour,
                  onOpenMoment: widget.onItemTap,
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
              itemBuilder: (_, index) {
                final isLast = index == entries.length - 1;
                switch (entries[index]) {
                  case StayEntry(
                    :final head?,
                    :final updates,
                    :final merged,
                    :final items,
                  ):
                    return JournalEventCard(
                      key: ValueKey(head.id),
                      item: head,
                      updates: updates,
                      merged: merged,
                      use24Hour: use24Hour,
                      isLast: isLast,
                      onEdit: () => widget.onItemTap(head),
                      onEditUpdate: widget.onItemTap,
                      onDelete: () => widget.onItemDelete(items),
                    );
                  case TripEntry trip:
                    return TripCard(
                      key: ValueKey('trip-${trip.items.first.id}'),
                      trip: trip,
                      use24Hour: use24Hour,
                      isLast: isLast,
                      onEditItem: widget.onItemTap,
                      onDelete: () => widget.onItemDelete(trip.items),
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
                      onEditItem: widget.onItemTap,
                      onDelete: () => widget.onItemDelete(stay.items),
                    );
                  case SingleEntry(:final item):
                    final editable = !item.source.startsWith('health:');
                    return JournalEventCard(
                      key: ValueKey(item.id),
                      item: item,
                      use24Hour: use24Hour,
                      isLast: isLast,
                      onEdit: editable ? () => widget.onItemTap(item) : null,
                      onDelete: editable
                          ? () => widget.onItemDelete([item])
                          : null,
                    );
                }
              },
            ),
          ),
        if (!mapOpen &&
            _filter == _MomentFilter.all &&
            today.currentStaySince != null)
          SliverToBoxAdapter(
            child: _HereSinceStatus(
              since: today.currentStaySince!,
              timeFormat: widget.timeFormat,
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }
}

// Asks for "Allow all the time" while tracking is limited without it. It
// hides itself once the permission is granted (checked when the app resumes).
class _AlwaysLocationBanner extends ConsumerStatefulWidget {
  const _AlwaysLocationBanner();

  @override
  ConsumerState<_AlwaysLocationBanner> createState() =>
      _AlwaysLocationBannerState();
}

class _AlwaysLocationBannerState extends ConsumerState<_AlwaysLocationBanner> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(
      backgroundTrackingControllerProvider.select((state) => state.value),
    );
    if (_dismissed || status == null || !status.wantsAlwaysPermission) {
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
            const SizedBox(height: AppSpacing.xs),
            Text(
              'In app settings: $steps',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSecondaryContainer,
              ),
            ),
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

class _LocationCover extends ConsumerWidget {
  const _LocationCover({
    required this.today,
    required this.use24Hour,
    this.footer,
  });
  final TodayState today;
  final bool use24Hour;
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
    final latitude = today.latitude;
    final longitude = today.longitude;
    final current = latitude == null || longitude == null
        ? null
        : LatLng(latitude, longitude);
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

    Widget cover(ImageProvider? background) {
      if (current == null && place != null) {
        final time = formatClockTime(place.occurredAt, use24Hour: use24Hour);
        return JournalCover(
          caption: 'Last recorded location',
          title: _placeName(place),
          detail: [
            time,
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

    return cover(
      googlePhoto == null ? null : placePhotoImage(googlePhoto.image),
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

// Shows the beginning of the current stationary period below the latest event.
class _HereSinceStatus extends StatelessWidget {
  const _HereSinceStatus({required this.since, required this.timeFormat});

  final DateTime since;
  final TimeFormat timeFormat;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final localSince = since.toLocal();
    final now = DateTime.now();
    final isToday =
        localSince.year == now.year &&
        localSince.month == now.month &&
        localSince.day == now.day;
    final clock = formatClockTime(
      localSince,
      use24Hour: timeFormat == TimeFormat.hour24,
    );
    final label = isToday
        ? clock
        : '${MaterialLocalizations.of(context).formatMediumDate(localSince)}, '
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

class _TimelineContext extends StatelessWidget {
  const _TimelineContext({
    required this.locationLabel,
    required this.weatherLabel,
  });

  final String locationLabel;
  final String weatherLabel;

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          if (locationLabel.isNotEmpty)
            _TimelineContextRow(
              icon: Icons.location_on_outlined,
              label: locationLabel,
              textStyle: textStyle,
            ),
          if (locationLabel.isNotEmpty && weatherLabel.isNotEmpty)
            const SizedBox(width: AppSpacing.lg),
          if (weatherLabel.isNotEmpty)
            _TimelineContextRow(
              icon: Icons.cloud_outlined,
              label: weatherLabel,
              textStyle: textStyle,
            ),
        ],
      ),
    );
  }
}

class _TimelineContextRow extends StatelessWidget {
  const _TimelineContextRow({
    required this.icon,
    required this.label,
    required this.textStyle,
  });

  final IconData icon;
  final String label;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: AppSpacing.sm),
        Text(label, maxLines: 1, style: textStyle),
      ],
    );
  }
}

// Opens the same editor from a timeline card or a photo notification.
Future<void> showTimelineItemEditor(
  BuildContext context,
  WidgetRef ref,
  TimelineItem item,
) async {
  final timeFormat =
      ref.read(settingsViewModelProvider).value?.timeFormat ??
      TimeFormat.hour24;
  final draft = await showDialog<_SnippetDraft>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _SnippetDialog(
      dateKey: item.dateKey,
      timeFormat: timeFormat,
      locationLabel: item.locationLabel,
      weatherLabel: item.weatherLabel,
      item: item,
    ),
  );
  if (draft == null) return;
  if (!context.mounted) {
    await deleteFilesIfPresent(draft.newVoiceMemoLocations);
    return;
  }

  try {
    await ref
        .read(todayViewModelProvider.notifier)
        .updateSnippet(
          original: item,
          occurredAt: draft.occurredAt,
          text: draft.text,
          mood: draft.mood,
          retainedImageLocations: draft.retainedImageLocations,
          newImages: draft.newImages,
          retainedVoiceMemoLocations: draft.retainedVoiceMemoLocations,
          newVoiceMemoLocations: draft.newVoiceMemoLocations,
          place: draft.place,
        );
    if (context.mounted) ref.invalidate(diaryViewModelProvider(item.dateKey));
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save that snippet.')),
      );
    }
  }
}

// Temporary form values returned by the add/edit snippet dialog.
class _SnippetDraft {
  const _SnippetDraft({
    required this.occurredAt,
    required this.text,
    required this.mood,
    required this.retainedImageLocations,
    required this.newImages,
    required this.retainedVoiceMemoLocations,
    required this.newVoiceMemoLocations,
    this.place,
  });

  final DateTime occurredAt;
  final String text;
  final String mood;
  final List<String> retainedImageLocations;
  final List<XFile> newImages;
  final List<String> retainedVoiceMemoLocations;
  final List<String> newVoiceMemoLocations;

  /// Where the user says this really happened, when the GPS got it wrong.
  final ChosenPlace? place;
}

// Popup used to add a new timeline snippet or edit an existing one.
class _SnippetDialog extends StatefulWidget {
  const _SnippetDialog({
    required this.dateKey,
    required this.timeFormat,
    required this.locationLabel,
    required this.weatherLabel,
    this.item,
    this.timeline = const [],
    this.near,
  });

  final String dateKey;
  final TimeFormat timeFormat;
  final String locationLabel;
  final String weatherLabel;
  final TimelineItem? item;

  /// The day so far, used to show where the user was and the weather when a
  /// new note is moved to an earlier time.
  final List<TimelineItem> timeline;

  /// Where the phone is, so place search starts nearby for a new note.
  final LatLng? near;

  @override
  State<_SnippetDialog> createState() => _SnippetDialogState();
}

class _SnippetDialogState extends State<_SnippetDialog> {
  final ImagePicker _imagePicker = ImagePicker();
  late final TextEditingController _controller;
  late DateTime _occurredAt;
  late final DateTime _openedAt;
  late final List<String> _retainedImageLocations;
  final List<XFile> _newImages = [];
  late final List<String> _retainedVoiceMemoLocations;
  final List<String> _newVoiceMemoLocations = [];
  late String _mood;
  ChosenPlace? _place;
  bool _isClosing = false;
  bool _keepNewVoiceMemos = false;

  // Automatic items can be saved empty, which removes the user's additions.
  bool get _canSave =>
      (widget.item?.hasUserAdditions ?? false) ||
      _place != null ||
      _controller.text.trim().isNotEmpty ||
      _mood.isNotEmpty ||
      _retainedImageLocations.isNotEmpty ||
      _newImages.isNotEmpty ||
      _retainedVoiceMemoLocations.isNotEmpty ||
      _newVoiceMemoLocations.isNotEmpty;

  bool get _hasAttachments =>
      _retainedImageLocations.isNotEmpty ||
      _newImages.isNotEmpty ||
      _retainedVoiceMemoLocations.isNotEmpty ||
      _newVoiceMemoLocations.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    // On an automatic item the user edits only their own note.
    _controller = TextEditingController(
      text: item == null
          ? ''
          : item.isAutomatic
          ? item.userNote
          : item.text,
    );
    _openedAt = DateTime.now();
    _occurredAt = item?.occurredAt ?? _openedAt;
    _mood = item?.mood ?? '';
    _retainedImageLocations = [...?item?.imageLocations];
    _retainedVoiceMemoLocations = [...?item?.voiceMemoLocations];
  }

  // A note's time can change to any time on its day up to now. Automatic
  // events keep the time they were recorded.
  bool get _canChangeTime => widget.item?.isAutomatic != true;

  // Notes and stops can be moved to the right place. Saved places (Home,
  // Work…) are named by the user already; weather updates have no place.
  bool get _canChangeLocation {
    final item = widget.item;
    if (item == null) return true;
    if (item.atSavedPlace) return false;
    return !item.isAutomatic || item.isPlaceEvent;
  }

  Future<void> _changeLocation(String currentName) async {
    final place = await showLocationPicker(
      context,
      currentName: currentName,
      near: widget.item?.position ?? widget.near,
    );
    if (place != null && mounted) setState(() => _place = place);
  }

  bool get _isEarlier => _openedAt.difference(_occurredAt).inMinutes >= 1;

  Future<void> _pickTime() async {
    final use24Hour = widget.timeFormat == TimeFormat.hour24;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
      helpText: 'When did this happen?',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: use24Hour),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    final day = DateTime.parse(widget.dateKey);
    final chosen = DateTime(
      day.year,
      day.month,
      day.day,
      picked.hour,
      picked.minute,
    );
    final now = DateTime.now();
    if (chosen.isAfter(now)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Pick a time up to now.')));
      return;
    }
    setState(() => _occurredAt = chosen);
  }

  // Where the user was and the weather at the chosen time, from the day's
  // timeline; the current values while the note is for now.
  ({String location, String weather}) get _contextAtTime {
    final place = _place;
    if (place != null) {
      return (location: place.name, weather: _timeContext.weather);
    }
    return _timeContext;
  }

  ({String location, String weather}) get _timeContext {
    final item = widget.item;
    if (item != null && item.occurredAt == _occurredAt) {
      return (location: item.locationLabel, weather: item.weatherLabel);
    }
    if (!_isEarlier) {
      return (location: widget.locationLabel, weather: widget.weatherLabel);
    }
    final before = widget.timeline
        .where((item) => !item.occurredAt.isAfter(_occurredAt))
        .toList()
        .reversed;
    String latest(String Function(TimelineItem item) label) => before
        .map(label)
        .firstWhere((text) => text.isNotEmpty, orElse: () => '');
    return (
      location: latest((item) => item.locationLabel),
      weather: latest((item) => item.weatherLabel),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    if (!_keepNewVoiceMemos) unawaited(_deleteNewVoiceMemoDrafts());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_discard());
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 430,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              AppSpacing.lg,
              AppSpacing.xl,
              AppSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: colors.primaryContainer,
                      foregroundColor: colors.onPrimaryContainer,
                      child: const Icon(Icons.edit_note_rounded),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        widget.item == null ||
                                (widget.item!.isAutomatic &&
                                    !widget.item!.hasUserAdditions)
                            ? 'Add note'
                            : 'Edit note',
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close snippet',
                      onPressed: _isClosing ? null : _discard,
                      icon: Icon(Icons.close_rounded, color: colors.primary),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Tapping the time of a new note moves it earlier.
                        InkWell(
                          onTap: _canChangeTime ? _pickTime : null,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.xs,
                            ),
                            child: Wrap(
                              spacing: AppSpacing.sm,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Icon(
                                  Icons.schedule_rounded,
                                  size: 16,
                                  color: colors.primary,
                                ),
                                Text(
                                  formatClockTime(
                                    _occurredAt,
                                    use24Hour:
                                        widget.timeFormat == TimeFormat.hour24,
                                  ),
                                  style: theme.textTheme.labelLarge,
                                ),
                                Text(
                                  formatFriendlyDate(
                                    DateTime.parse(widget.dateKey),
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                                if (_canChangeTime)
                                  Text(
                                    _isEarlier ? 'Change' : 'Change time',
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: colors.primary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (_contextAtTime
                            case (:final location, :final weather)
                            when location.isNotEmpty || weather.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.sm),
                          _TimelineContext(
                            locationLabel: location,
                            weatherLabel: weather,
                          ),
                        ],
                        // Wrong place? Pick where the user really was.
                        if (_canChangeLocation)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _isClosing
                                  ? null
                                  : () => _changeLocation(
                                      _contextAtTime.location,
                                    ),
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(
                                Icons.edit_location_alt_outlined,
                                size: 18,
                              ),
                              label: Text(
                                _place == null
                                    ? 'Change location'
                                    : 'Location changed · Change again',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                TextField(
                  controller: _controller,
                  autofocus: widget.item == null,
                  minLines: 3,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'What do you want to remember?',
                    filled: true,
                    fillColor: colors.surfaceContainerLow,
                    contentPadding: const EdgeInsets.all(AppSpacing.lg),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide(color: colors.primary, width: 2),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    MoodPicker(
                      selectedMood: _mood,
                      onSelected: (mood) => setState(() => _mood = mood),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    IconButton.filledTonal(
                      tooltip: 'Record voice memo',
                      onPressed: _isClosing ? null : _recordVoiceMemo,
                      icon: Icon(Icons.mic_none_rounded, color: colors.primary),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    IconButton.filledTonal(
                      tooltip: 'Add images',
                      onPressed: _isClosing ? null : _pickImages,
                      icon: Icon(
                        Icons.add_photo_alternate_outlined,
                        color: colors.primary,
                      ),
                    ),
                  ],
                ),
                if (_hasAttachments) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _buildAttachments(),
                ],
                const SizedBox(height: AppSpacing.xl),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _isClosing || !_canSave ? null : _save,
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAttachments() {
    final colors = Theme.of(context).colorScheme;
    final imageCount = _retainedImageLocations.length + _newImages.length;
    final voiceMemoCount =
        _retainedVoiceMemoLocations.length + _newVoiceMemoLocations.length;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 138),
      child: ListView(
        shrinkWrap: true,
        children: [
          if (imageCount > 0)
            SizedBox(
              height: 74,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: imageCount,
                separatorBuilder: (context, index) =>
                    const SizedBox(width: AppSpacing.sm),
                itemBuilder: (context, index) {
                  final isRetained = index < _retainedImageLocations.length;
                  final filePath = isRetained
                      ? _retainedImageLocations[index]
                      : _newImages[index - _retainedImageLocations.length].path;
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 96,
                          height: 74,
                          child: EncryptedMediaImage(filePath: filePath),
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: IconButton.filled(
                          tooltip: 'Remove image',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() {
                            if (isRetained) {
                              _retainedImageLocations.removeAt(index);
                            } else {
                              _newImages.removeAt(
                                index - _retainedImageLocations.length,
                              );
                            }
                          }),
                          style: IconButton.styleFrom(
                            backgroundColor: colors.surfaceContainerHighest,
                          ),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          if (imageCount > 0 && voiceMemoCount > 0)
            const SizedBox(height: AppSpacing.sm),
          if (voiceMemoCount > 0)
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (var index = 0; index < voiceMemoCount; index++)
                  InputChip(
                    avatar: const Icon(Icons.mic_rounded, size: 18),
                    label: Text('Voice memo ${index + 1}'),
                    deleteIcon: Icon(
                      Icons.close_rounded,
                      color: colors.primary,
                    ),
                    onDeleted: () => _removeVoiceMemo(index),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _pickImages() async {
    final images = await _imagePicker.pickMultiImage(
      maxWidth: diaryImageMaxDimension,
      maxHeight: diaryImageMaxDimension,
      imageQuality: diaryImageQuality,
      limit: 10,
      requestFullMetadata: false,
    );
    if (mounted && images.isNotEmpty) {
      setState(() => _newImages.addAll(images));
    }
  }

  Future<void> _recordVoiceMemo() async {
    final memo = await showVoiceMemoDialog(context, dateKey: widget.dateKey);
    if (mounted && memo != null) {
      setState(() => _newVoiceMemoLocations.add(memo));
    }
  }

  Future<void> _removeVoiceMemo(int index) async {
    if (index < _retainedVoiceMemoLocations.length) {
      setState(() => _retainedVoiceMemoLocations.removeAt(index));
      return;
    }

    final newIndex = index - _retainedVoiceMemoLocations.length;
    final location = _newVoiceMemoLocations.removeAt(newIndex);
    setState(() {});
    await deleteFileIfPresent(location);
  }

  Future<void> _discard() async {
    if (_isClosing) return;
    setState(() => _isClosing = true);
    await _deleteNewVoiceMemoDrafts();
    _newVoiceMemoLocations.clear();
    if (mounted) Navigator.pop(context);
  }

  void _save() {
    if (_isClosing || !_canSave) return;
    _isClosing = true;
    _keepNewVoiceMemos = true;
    Navigator.pop(
      context,
      _SnippetDraft(
        occurredAt: _occurredAt,
        text: _controller.text,
        mood: _mood,
        retainedImageLocations: List.unmodifiable(_retainedImageLocations),
        newImages: List.unmodifiable(_newImages),
        retainedVoiceMemoLocations: List.unmodifiable(
          _retainedVoiceMemoLocations,
        ),
        newVoiceMemoLocations: List.unmodifiable(_newVoiceMemoLocations),
        place: _place,
      ),
    );
  }

  Future<void> _deleteNewVoiceMemoDrafts() async {
    for (final location in _newVoiceMemoLocations) {
      await deleteFileIfPresent(location);
    }
  }
}

class _DiaryImage extends StatelessWidget {
  const _DiaryImage({required this.imageLocation, required this.onDelete});

  final String imageLocation;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return SizedBox(
      width: 280,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: EncryptedMediaImage(filePath: imageLocation),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: IconButton.filled(
              tooltip: 'Delete image',
              onPressed: onDelete,
              style: IconButton.styleFrom(
                backgroundColor: colors.scrim.withValues(alpha: 0.62),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

class _TodayError extends StatelessWidget {
  const _TodayError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40),
            const SizedBox(height: AppSpacing.md),
            const Text('Today could not be loaded.'),
            const SizedBox(height: AppSpacing.md),
            FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
