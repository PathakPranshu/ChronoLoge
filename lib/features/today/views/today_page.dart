import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/timeline_item.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/journal_editor.dart';
import '../../../core/widgets/journal_toolbar.dart';
import '../../../core/widgets/messages.dart';
import '../viewmodels/today_view_model.dart';
import 'automatic_day.dart';
import 'location_cover.dart';
import 'snippet_dialog.dart';
import 'voice_memo_dialog.dart';

/// The main diary page for the current day.
///
/// Automatic mode shows the timeline and map ([AutomaticDay]). Manual mode
/// shows the editable summary, which saves itself while the user types. All
/// saving work is passed to [TodayViewModel].
class TodayPage extends ConsumerStatefulWidget {
  const TodayPage({super.key});

  @override
  ConsumerState<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends ConsumerState<TodayPage> {
  static const _autoSaveDelay = Duration(milliseconds: 750);

  final TextEditingController _titleController = TextEditingController();
  final _textController = JournalController();
  Timer? _autoSaveTimer;
  String? _loadedDate;
  // The day with edits not saved yet. The document is only serialized when
  // saving, not on every keystroke.
  String? _draftDate;
  (String, String, String?)? _loadedContent;
  StreamSubscription<dynamic>? _documentChanges;
  late TodayViewModel _model; // Kept for dispose(), where ref can't be used.
  bool _saveInProgress = false;

  @override
  void dispose() {
    _documentChanges?.cancel();
    _autoSaveTimer?.cancel();
    final save = _saveDraft();
    if (save != null) unawaited(save);
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _model = ref.read(todayViewModelProvider.notifier);
    final today = ref.watch(todayViewModelProvider);
    final todayValue = today.value;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: today.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stackTrace) => RetryView(
            message: 'Today could not be loaded.',
            onRetry: _model.refresh,
          ),
          data: (today) {
            _loadManualText(today);
            if (!today.isAutomaticMode) return _buildManualDay(today);
            return RefreshIndicator(
              onRefresh: _model.refreshNeighbourhoods,
              child: AutomaticDay(
                today: today,
                heading: _buildHeading(today),
                onDelete: _deleteItems,
              ),
            );
          },
        ),
      ),
      floatingActionButton: todayValue == null || !todayValue.isAutomaticMode
          ? null
          : FloatingActionButton.extended(
              tooltip: 'Add snippet',
              label: const Text('Add note'),
              onPressed: () => showNewSnippetDialog(context, todayValue),
              icon: const Icon(Icons.edit_note_rounded),
            ),
    );
  }

  // Puts the saved text in the editor: when a day is opened, and when it was
  // changed elsewhere while nothing is being typed here.
  void _loadManualText(TodayState today) {
    final saved = (today.title, today.text, today.richText);
    final isNewDay = _loadedDate != today.dateKey;
    if (isNewDay ||
        (_loadedContent != saved && _draftDate == null && !_saveInProgress)) {
      if (isNewDay) {
        // Midnight passed: save what was typed before the editor is cleared.
        final save = _saveDraft();
        if (save != null) unawaited(save);
      }
      _loadedDate = today.dateKey;
      _titleController.text = today.title;
      _documentChanges?.cancel();
      _textController.load(today.text, today.richText);
      _documentChanges = _textController.document.changes.listen(
        (_) => _queueAutoSave(),
      );
    }
    _loadedContent = saved;
  }

  Widget _buildHeading(TodayState today) {
    final theme = Theme.of(context);
    return Padding(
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
                onSelectionChanged: (selection) => _changeMode(selection.first),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            today.dateLabel,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildManualDay(TodayState today) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xl,
        AppSpacing.xl,
        100,
      ),
      children: [
        _buildHeading(today),
        LocationCover(today: today),
        const SizedBox(height: AppSpacing.xxl),
        TextField(
          controller: _titleController,
          style: theme.textTheme.headlineSmall,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => _queueAutoSave(),
          onTapOutside: (_) {
            FocusManager.instance.primaryFocus?.unfocus();
            _flushAutoSave();
          },
          decoration: journalTitleDecoration(context),
        ),
        const SizedBox(height: AppSpacing.lg),
        JournalEditor(
          controller: _textController,
          images: today.imageLocations,
        ),
        const SizedBox(height: AppSpacing.md),
        JournalToolbar(
          mood: today.mood,
          onMoodSelected: _model.setMood,
          onRecordVoiceMemo: () => _recordVoiceMemo(today.dateKey),
          onPickImages: _pickImages,
          isAddingImages: today.isPickingImages,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          today.isSavingText ? 'Saving...' : 'Changes save automatically',
          textAlign: TextAlign.end,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        JournalAttachments(
          voiceMemos: today.voiceMemoLocations,
          images: today.imageLocations,
          onDeleteVoiceMemo: _deleteVoiceMemo,
          onDeleteImage: _deleteImage,
        ),
      ],
    );
  }

  // ---- Saving what the user types ----

  void _queueAutoSave() {
    _draftDate = _loadedDate;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(_autoSaveDelay, _flushAutoSave);
  }

  // Saves the unsaved edits, or returns null when there are none.
  Future<void>? _saveDraft() {
    final date = _draftDate;
    if (date == null) return null;
    _draftDate = null;
    return _model.saveManualContent(
      dateKey: date,
      title: _titleController.text,
      text: _textController.text,
      richText: _textController.json,
    );
  }

  // One save at a time; edits made meanwhile are saved right after it.
  Future<void> _flushAutoSave() async {
    _autoSaveTimer?.cancel();
    final date = _draftDate;
    if (_saveInProgress || date == null) return;
    _saveInProgress = true;
    try {
      await _saveDraft();
    } catch (_) {
      // Try again, unless the editor shows another day by now.
      if (_loadedDate == date) _draftDate ??= date;
      if (mounted) showMessage(context, 'Could not autosave your changes.');
    } finally {
      _saveInProgress = false;
      if (_draftDate != null && mounted) {
        _autoSaveTimer = Timer(_autoSaveDelay, _flushAutoSave);
      }
    }
  }

  // ---- Buttons ----

  Future<void> _changeMode(bool isAutomatic) async {
    if (isAutomatic) await _flushAutoSave();
    await _model.setAutomaticMode(isAutomatic);
  }

  Future<void> _pickImages() => tryOrShow(context, () async {
    final date = _loadedDate;
    final paths = await _model.pickImages();
    if (mounted && date == _loadedDate) _textController.insertPhotos(paths);
  }, 'Could not add those images. Please try again.');

  Future<void> _recordVoiceMemo(String dateKey) => tryOrShow(context, () async {
    final recording = await showVoiceMemoDialog(context, dateKey: dateKey);
    if (recording != null) await _model.addVoiceMemo(recording);
  }, 'Could not add that voice memo.');

  Future<void> _deleteImage(String location) async {
    if (!await _confirmDelete('image') || !mounted) return;
    await tryOrShow(context, () async {
      await _model.deleteImage(location);
      if (mounted) _textController.removePhoto(location);
    }, 'Could not delete that image.');
  }

  Future<void> _deleteVoiceMemo(String location) async {
    if (!await _confirmDelete('voice memo') || !mounted) return;
    await tryOrShow(
      context,
      () => _model.deleteVoiceMemo(location),
      'Could not delete that voice memo.',
    );
  }

  Future<void> _deleteItems(List<TimelineItem> items) async {
    final many = items.length > 1;
    final what = many ? '${items.length} updates' : 'snippet';
    if (!await _confirmDelete(what) || !mounted) return;
    await tryOrShow(
      context,
      () => _model.deleteSnippets(items),
      many
          ? 'Could not delete those updates.'
          : 'Could not delete that snippet.',
    );
  }

  Future<bool> _confirmDelete(String what) => showConfirmationDialog(
    context,
    title: 'Delete $what?',
    message: 'This can’t be undone.',
    confirmLabel: 'Delete',
    icon: Icons.delete_outline_rounded,
    isDestructive: true,
  );
}
