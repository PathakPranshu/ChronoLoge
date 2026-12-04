import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/automatic_diary_summary_service.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/encrypted_media_image.dart';
import '../../../core/widgets/journal_editor.dart';
import '../../../core/widgets/mood_picker.dart';
import '../../../core/widgets/voice_memo_player.dart';
import '../../today/views/voice_memo_dialog.dart';
import '../../today/viewmodels/today_view_model.dart';
import '../viewmodels/diary_entry_view_model.dart';
import '../../../core/themes/app_tokens.dart';

/// Edits the manual summary for one date.
///
/// It can be shown alone for an empty date or embedded in DiaryViewPage.
class DiaryEntryPage extends ConsumerStatefulWidget {
  const DiaryEntryPage({required this.date, this.embedded = false, super.key});

  final DateTime date;
  final bool embedded;

  @override
  ConsumerState<DiaryEntryPage> createState() => _DiaryEntryPageState();
}

class _DiaryEntryPageState extends ConsumerState<DiaryEntryPage>
    with AutomaticKeepAliveClientMixin<DiaryEntryPage> {
  final TextEditingController _titleController = TextEditingController();
  final _textController = JournalController();
  bool _initializedControllers = false;
  bool _isGeneratingSummary = false;

  String get _dateKey => formatDateKey(widget.date);

  String get _dateLabel => formatFriendlyDate(widget.date);

  @override
  bool get wantKeepAlive => widget.embedded;

  @override
  void dispose() {
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final entry = ref.watch(diaryEntryViewModelProvider(_dateKey));
    final entryValue = entry.value;

    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              title: Text(
                entryValue?.dateLabel ?? _dateLabel,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.normal),
              ),
            ),
      body: SafeArea(
        top: false,
        child: entry.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stackTrace) => _EntryError(
            onRetry: () =>
                ref.invalidate(diaryEntryViewModelProvider(_dateKey)),
          ),
          data: (entry) {
            if (!_initializedControllers) {
              _titleController.text = entry.title;
              _textController.load(entry.text, entry.richText);
              _initializedControllers = true;
            }
            return _EntryEditor(
              entry: entry,
              titleController: _titleController,
              textController: _textController,
              onGenerateSummary: widget.embedded ? _generateSummary : null,
              isGeneratingSummary: _isGeneratingSummary,
              onMoodSelected: (mood) => ref
                  .read(diaryEntryViewModelProvider(_dateKey).notifier)
                  .setMood(mood),
              onPickImages: _pickImages,
              onRecordVoiceMemo: () => _recordVoiceMemo(entry),
            );
          },
        ),
      ),
      bottomNavigationBar: entryValue == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.sm,
                  AppSpacing.xl,
                  AppSpacing.md,
                ),
                child: SizedBox(
                  height: 72,
                  child: Center(
                    child: IconButton.filled(
                      tooltip: 'Save entry',
                      onPressed:
                          entryValue.isSaving ||
                              entryValue.isAddingMedia ||
                              _isGeneratingSummary
                          ? null
                          : _save,
                      iconSize: 32,
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      icon: entryValue.isSaving
                          ? const SizedBox.square(
                              dimension: 28,
                              child: CircularProgressIndicator(strokeWidth: 3),
                            )
                          : const Icon(Icons.save_rounded),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Future<void> _generateSummary() async {
    if (_isGeneratingSummary) return;
    final hasText =
        _titleController.text.trim().isNotEmpty ||
        _textController.text.trim().isNotEmpty;
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Generate an AI summary?',
      message: hasText
          ? 'Send this day’s timeline to Gemini. The generated draft will replace the title and text in the editor. Your saved entry will update when you save.'
          : 'Send this day’s timeline to Gemini for an editable title and summary.',
      confirmLabel: 'Generate draft',
      icon: Icons.auto_awesome_outlined,
    );
    if (!mounted || !confirmed || _isGeneratingSummary) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isGeneratingSummary = true);

    try {
      final draft = await ref
          .read(diaryEntryViewModelProvider(_dateKey).notifier)
          .generateSummary();
      if (!mounted) return;
      if (draft == null) {
        _showMessage('Add a timeline event before generating a summary.');
        return;
      }
      _titleController.text = draft.title;
      _textController.load(draft.summary, null);
    } on DiarySummaryRequestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) {
        _showMessage('Could not generate a summary. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isGeneratingSummary = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickImages() async {
    try {
      final paths = await ref
          .read(diaryEntryViewModelProvider(_dateKey).notifier)
          .pickImages();
      if (mounted) _textController.insertPhotos(paths);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not add those images.')),
      );
    }
  }

  Future<void> _recordVoiceMemo(DiaryEntryState entry) async {
    try {
      final memoPath = await showVoiceMemoDialog(
        context,
        dateKey: entry.dateKey,
      );
      if (memoPath == null || !mounted) return;
      await ref
          .read(diaryEntryViewModelProvider(_dateKey).notifier)
          .addVoiceMemoDraft(memoPath);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not add that voice memo.')),
      );
    }
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      await ref
          .read(diaryEntryViewModelProvider(_dateKey).notifier)
          .save(
            title: _titleController.text,
            text: _textController.text,
            richText: _textController.json,
          );
      if (!mounted) return;
      if (_dateKey == formatDateKey(DateTime.now())) {
        ref.invalidate(todayViewModelProvider);
      }
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save this diary entry.')),
      );
    }
  }
}

class _EntryEditor extends StatelessWidget {
  const _EntryEditor({
    required this.entry,
    required this.titleController,
    required this.textController,
    required this.onGenerateSummary,
    required this.isGeneratingSummary,
    required this.onMoodSelected,
    required this.onPickImages,
    required this.onRecordVoiceMemo,
  });

  final DiaryEntryState entry;
  final TextEditingController titleController;
  final JournalController textController;
  final VoidCallback? onGenerateSummary;
  final bool isGeneratingSummary;
  final ValueChanged<String> onMoodSelected;
  final VoidCallback onPickImages;
  final VoidCallback onRecordVoiceMemo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.md,
        AppSpacing.xl,
        AppSpacing.xxxl,
      ),
      children: [
        if (onGenerateSummary != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: entry.isSaving || isGeneratingSummary
                  ? null
                  : onGenerateSummary,
              icon: isGeneratingSummary
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome_outlined),
              label: Text(
                isGeneratingSummary ? 'Generating…' : 'Generate AI summary',
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        TextField(
          controller: titleController,
          style: theme.textTheme.headlineSmall,
          readOnly: isGeneratingSummary,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Title'),
        ),
        const SizedBox(height: AppSpacing.xl),
        JournalEditor(
          controller: textController,
          images: entry.imageLocations,
          readOnly: isGeneratingSummary,
        ),
        const SizedBox(height: AppSpacing.xl),
        Row(
          children: [
            MoodPicker(selectedMood: entry.mood, onSelected: onMoodSelected),
            const SizedBox(width: AppSpacing.md),
            IconButton.filledTonal(
              tooltip: 'Record voice memo',
              onPressed: entry.isAddingMedia ? null : onRecordVoiceMemo,
              icon: Icon(Icons.mic_none_rounded, color: colors.primary),
            ),
            const SizedBox(width: AppSpacing.md),
            IconButton.filledTonal(
              tooltip: 'Add images',
              onPressed:
                  entry.isAddingMedia || entry.isSaving || isGeneratingSummary
                  ? null
                  : onPickImages,
              icon: entry.isAddingMedia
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
        if (entry.voiceMemoLocations.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxl),
          Text('Voice memos', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          for (
            var index = 0;
            index < entry.voiceMemoLocations.length;
            index++
          ) ...[
            VoiceMemoPlayer(
              audioLocation: entry.voiceMemoLocations[index],
              memoNumber: index + 1,
            ),
            if (index != entry.voiceMemoLocations.length - 1)
              const SizedBox(height: AppSpacing.sm),
          ],
        ],
        if (entry.imageLocations.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxl),
          Text('Photos', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            height: 170,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entry.imageLocations.length,
              separatorBuilder: (context, index) =>
                  const SizedBox(width: AppSpacing.md),
              itemBuilder: (context, index) => ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  width: 250,
                  child: EncryptedMediaImage(
                    filePath: entry.imageLocations[index],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _EntryError extends StatelessWidget {
  const _EntryError({required this.onRetry});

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
