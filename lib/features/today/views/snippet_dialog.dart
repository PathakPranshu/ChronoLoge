import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/constants/media_constants.dart';
import '../../../core/models/timeline_item.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/utils/file_helpers.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/encrypted_media_image.dart';
import '../../../core/widgets/journal_toolbar.dart';
import '../../../core/widgets/messages.dart';
import '../../entries/viewmodels/diary_view_model.dart';
import '../../places/services/place_search_service.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../models/snippet_draft.dart';
import '../viewmodels/today_view_model.dart';
import 'location_picker_dialog.dart';
import 'voice_memo_dialog.dart';

/// Opens the dialog for a new note on Today.
Future<void> showNewSnippetDialog(BuildContext context, TodayState today) {
  final container = ProviderScope.containerOf(context, listen: false);
  return _showSnippetDialog(
    context,
    _SnippetDialog(
      dateKey: today.dateKey,
      use24Hour: container.read(use24HourProvider),
      locationLabel: today.locationLabel,
      weatherLabel: today.weatherLabel,
      timeline: today.timelineItems,
      near: TimelineItem.mapPoint(today.latitude, today.longitude),
      onSave: (draft) =>
          container.read(todayViewModelProvider.notifier).addSnippet(draft),
    ),
  );
}

/// Opens the same dialog for an existing note or automatic item, from its
/// card or from a photo notification.
Future<void> showTimelineItemEditor(
  BuildContext context,
  TimelineItem item,
) async {
  // The card may be gone by the time the user saves (new tracking points
  // regroup the timeline), so this doesn't rely on the card's own ref.
  final container = ProviderScope.containerOf(context, listen: false);
  await _showSnippetDialog(
    context,
    _SnippetDialog(
      dateKey: item.dateKey,
      use24Hour: container.read(use24HourProvider),
      locationLabel: item.locationLabel,
      weatherLabel: item.weatherLabel,
      item: item,
      onSave: (draft) => container
          .read(todayViewModelProvider.notifier)
          .updateSnippet(item, draft),
    ),
  );
  container.invalidate(diaryViewModelProvider(item.dateKey));
}

Future<void> _showSnippetDialog(BuildContext context, _SnippetDialog dialog) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => dialog,
    );

class _SnippetDialog extends StatefulWidget {
  const _SnippetDialog({
    required this.dateKey,
    required this.use24Hour,
    required this.locationLabel,
    required this.weatherLabel,
    required this.onSave,
    this.item,
    this.timeline = const [],
    this.near,
  });

  final String dateKey;
  final bool use24Hour;
  final String locationLabel;
  final String weatherLabel;
  final Future<void> Function(SnippetDraft draft) onSave;

  /// The item being edited, or null for a new note.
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
  // On an automatic item the user edits only their own note.
  String get _savedText => switch (widget.item) {
    null => '',
    final item => item.isAutomatic ? item.userNote : item.text,
  };
  late final _controller = TextEditingController(text: _savedText);
  final _openedAt = DateTime.now();
  late DateTime _occurredAt = widget.item?.occurredAt ?? _openedAt;
  late String _mood = widget.item?.mood ?? '';
  ChosenPlace? _place;

  // Attachments the item already had, and the ones added in this dialog.
  late final List<String> _oldImages = [...?widget.item?.imageLocations];
  late final List<String> _oldMemos = [...?widget.item?.voiceMemoLocations];
  final List<XFile> _newImages = [];
  final List<String> _newMemos = [];

  bool _isBusy = false; // Saving, or closing.
  // Recordings made here are deleted with the dialog unless they were saved.
  bool _keepNewMemos = false;
  String? _error;

  bool get _hasAttachments =>
      _oldImages.isNotEmpty ||
      _newImages.isNotEmpty ||
      _oldMemos.isNotEmpty ||
      _newMemos.isNotEmpty;

  // Whether closing now would lose something the user wrote or added.
  bool get _hasChanges =>
      _controller.text.trim() != _savedText.trim() ||
      _mood != (widget.item?.mood ?? '') ||
      _occurredAt != (widget.item?.occurredAt ?? _openedAt) ||
      _place != null ||
      _newImages.isNotEmpty ||
      _newMemos.isNotEmpty ||
      _oldImages.length != (widget.item?.imageLocations.length ?? 0) ||
      _oldMemos.length != (widget.item?.voiceMemoLocations.length ?? 0);

  // Automatic items can be saved empty, which removes the user's additions.
  bool get _canSave =>
      (widget.item?.hasUserAdditions ?? false) ||
      _place != null ||
      _controller.text.trim().isNotEmpty ||
      _mood.isNotEmpty ||
      _hasAttachments;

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
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
      helpText: 'When did this happen?',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(alwaysUse24HourFormat: widget.use24Hour),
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
    setState(() {
      if (chosen.isAfter(DateTime.now())) {
        _error = 'Pick a time up to now.';
      } else {
        _error = null;
        _occurredAt = chosen;
      }
    });
  }

  // The place and weather at the chosen time. A note moved to earlier takes
  // them from the day's timeline; otherwise they are the item's own, or the
  // current ones.
  ({String location, String weather}) get _context {
    final item = widget.item;
    String latest(String Function(TimelineItem item) label) => widget
        .timeline
        .reversed
        .where((item) => !item.occurredAt.isAfter(_occurredAt))
        .map(label)
        .firstWhere((text) => text.isNotEmpty, orElse: () => '');

    final atTime = item?.occurredAt == _occurredAt || !_isEarlier
        ? (location: widget.locationLabel, weather: widget.weatherLabel)
        : (
            location: latest((item) => item.locationLabel),
            weather: latest((item) => item.weatherLabel),
          );
    return (location: _place?.name ?? atTime.location, weather: atTime.weather);
  }

  @override
  void dispose() {
    _controller.dispose();
    if (!_keepNewMemos) unawaited(deleteFilesIfPresent(_newMemos));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_close());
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
                _buildHeading(theme),
                const SizedBox(height: AppSpacing.lg),
                _buildTimeAndPlace(theme),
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
                JournalToolbar(
                  mood: _mood,
                  onMoodSelected: (mood) => setState(() => _mood = mood),
                  onRecordVoiceMemo: _isBusy ? null : _recordVoiceMemo,
                  onPickImages: _isBusy ? null : _pickImages,
                ),
                if (_hasAttachments) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _buildAttachments(),
                ],
                if (_error case final error?) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(error, style: TextStyle(color: colors.error)),
                ],
                const SizedBox(height: AppSpacing.xl),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _isBusy || !_canSave ? null : _save,
                    child: Text(_isBusy ? 'Saving…' : 'Save'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeading(ThemeData theme) {
    final colors = theme.colorScheme;
    final item = widget.item;
    final isNew = item == null || (item.isAutomatic && !item.hasUserAdditions);
    return Row(
      children: [
        CircleAvatar(
          backgroundColor: colors.primaryContainer,
          foregroundColor: colors.onPrimaryContainer,
          child: const Icon(Icons.edit_note_rounded),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            isNew ? 'Add note' : 'Edit note',
            style: theme.textTheme.headlineSmall,
          ),
        ),
        IconButton(
          tooltip: 'Close snippet',
          onPressed: _isBusy ? null : _close,
          icon: Icon(Icons.close_rounded, color: colors.primary),
        ),
      ],
    );
  }

  // The grey box: when and where this happened, with buttons to correct both.
  Widget _buildTimeAndPlace(ThemeData theme) {
    final colors = theme.colorScheme;
    final (:location, :weather) = _context;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: _canChangeTime ? _pickTime : null,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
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
                      formatClockTime(_occurredAt, use24Hour: widget.use24Hour),
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      formatFriendlyDate(DateTime.parse(widget.dateKey)),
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
            if (location.isNotEmpty || weather.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: AppSpacing.lg,
                  children: [
                    if (location.isNotEmpty)
                      _Fact(Icons.location_on_outlined, location),
                    if (weather.isNotEmpty)
                      _Fact(Icons.cloud_outlined, weather),
                  ],
                ),
              ),
            ],
            if (_canChangeLocation)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _isBusy ? null : () => _changeLocation(location),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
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
    );
  }

  Widget _buildAttachments() {
    final primary = Theme.of(context).colorScheme.primary;
    final memoCount = _oldMemos.length + _newMemos.length;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 138),
      child: ListView(
        shrinkWrap: true,
        children: [
          if (_oldImages.isNotEmpty || _newImages.isNotEmpty)
            SizedBox(
              height: 74,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final image in _oldImages)
                    _buildThumbnail(image, () => _oldImages.remove(image)),
                  for (final image in _newImages)
                    _buildThumbnail(image.path, () => _newImages.remove(image)),
                ],
              ),
            ),
          if (memoCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (var index = 0; index < memoCount; index++)
                    InputChip(
                      avatar: const Icon(Icons.mic_rounded, size: 18),
                      label: Text('Voice memo ${index + 1}'),
                      deleteIcon: Icon(Icons.close_rounded, color: primary),
                      onDeleted: () => _removeMemo(index),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildThumbnail(String filePath, VoidCallback remove) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.sm),
      child: Stack(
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
              onPressed: () => setState(remove),
              style: IconButton.styleFrom(
                backgroundColor: colors.surfaceContainerHighest,
              ),
              icon: Icon(Icons.close_rounded, size: 16, color: colors.primary),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickImages() => tryOrShow(context, () async {
    final images = await ImagePicker().pickMultiImage(
      maxWidth: diaryImageMaxDimension,
      maxHeight: diaryImageMaxDimension,
      imageQuality: diaryImageQuality,
      limit: 10,
      requestFullMetadata: false,
    );
    if (mounted) setState(() => _newImages.addAll(images));
  }, 'Could not add those images.');

  Future<void> _recordVoiceMemo() async {
    final memo = await showVoiceMemoDialog(context, dateKey: widget.dateKey);
    if (mounted && memo != null) setState(() => _newMemos.add(memo));
  }

  void _removeMemo(int index) {
    final newIndex = index - _oldMemos.length;
    setState(() {
      if (newIndex < 0) {
        _oldMemos.removeAt(index);
      } else {
        unawaited(deleteFileIfPresent(_newMemos.removeAt(newIndex)));
      }
    });
  }

  // dispose() deletes the recordings made here.
  Future<void> _close() async {
    if (_isBusy) return;
    if (_hasChanges &&
        !await showConfirmationDialog(
          context,
          title: 'Discard this note?',
          message: 'What you wrote or added here hasn’t been saved.',
          confirmLabel: 'Discard',
          icon: Icons.edit_off_outlined,
          isDestructive: true,
        )) {
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  // Stays open when saving fails, so nothing the user wrote is lost.
  Future<void> _save() async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    _keepNewMemos = true;
    try {
      await widget.onSave(
        SnippetDraft(
          occurredAt: _occurredAt,
          text: _controller.text,
          mood: _mood,
          retainedImageLocations: _oldImages,
          newImages: _newImages,
          retainedVoiceMemoLocations: _oldMemos,
          newVoiceMemoLocations: _newMemos,
          place: _place,
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      _keepNewMemos = false;
      if (!mounted) return deleteFilesIfPresent(_newMemos);
      setState(() {
        _isBusy = false;
        _error = 'Could not save this note. Please try again.';
      });
    }
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: AppSpacing.sm),
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: color)),
      ],
    );
  }
}
