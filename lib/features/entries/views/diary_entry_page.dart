import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/automatic_diary_summary_service.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/journal_editor.dart';
import '../../../core/widgets/journal_toolbar.dart';
import '../../../core/widgets/messages.dart';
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
  (String, String, String, int)? _savedContent;
  bool _touched = false;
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
    return PopScope(
      canPop: !_touched,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: _buildPage(entry),
    );
  }

  DiaryEntryViewModel get _model =>
      ref.read(diaryEntryViewModelProvider(_dateKey).notifier);

  // From the first edit (or tap in the text) on, going back is checked.
  void _markTouched() {
    if (!_touched) setState(() => _touched = true);
  }

  // Everything the user can change here, to tell whether they did.
  (String, String, String, int) _content(DiaryEntryState entry) => (
    _titleController.text,
    _textController.json,
    entry.mood,
    entry.imageLocations.length + entry.voiceMemoLocations.length,
  );

  // Going back asks first when something would be lost.
  Future<void> _leave() async {
    final entry = ref.read(diaryEntryViewModelProvider(_dateKey)).value;
    if (entry != null &&
        _content(entry) != _savedContent &&
        !await showConfirmationDialog(
          context,
          title: 'Discard changes?',
          message: 'What you changed in this entry hasn’t been saved.',
          confirmLabel: 'Discard',
          icon: Icons.edit_off_outlined,
          isDestructive: true,
        )) {
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  Widget _buildPage(AsyncValue<DiaryEntryState> entry) {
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
          error: (error, stackTrace) => RetryView(
            onRetry: () =>
                ref.invalidate(diaryEntryViewModelProvider(_dateKey)),
          ),
          data: (entry) {
            if (!_initializedControllers) {
              _titleController.text = entry.title;
              _textController.load(entry.text, entry.richText);
              _initializedControllers = true;
              _savedContent = _content(entry);
              _titleController.addListener(_markTouched);
              _textController.addListener(_markTouched);
            }
            return _EntryEditor(
              entry: entry,
              titleController: _titleController,
              textController: _textController,
              onGenerateSummary: widget.embedded ? _generateSummary : null,
              isGeneratingSummary: _isGeneratingSummary,
              onMoodSelected: (mood) {
                _markTouched();
                _model.setMood(mood);
              },
              onPickImages: _pickImages,
              onRecordVoiceMemo: _recordVoiceMemo,
            );
          },
        ),
      ),
      bottomNavigationBar: entryValue == null
          ? null
          : SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.sm,
                  AppSpacing.xl,
                  // Keeps Save above the keyboard.
                  AppSpacing.md + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: FilledButton(
                  onPressed:
                      entryValue.isSaving ||
                          entryValue.isAddingMedia ||
                          _isGeneratingSummary
                      ? null
                      : _save,
                  child: Text(entryValue.isSaving ? 'Saving…' : 'Save'),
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
      final draft = await _model.generateSummary();
      if (!mounted) return;
      if (draft == null) {
        showMessage(
          context,
          'Add a timeline event before generating a summary.',
        );
        return;
      }
      _titleController.text = draft.title;
      _textController.load(draft.summary, null);
    } on DiarySummaryRequestException catch (error) {
      if (mounted) showMessage(context, error.message);
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Could not generate a summary. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isGeneratingSummary = false);
    }
  }

  Future<void> _pickImages() => tryOrShow(context, () async {
    _markTouched();
    final paths = await _model.pickImages();
    if (mounted) _textController.insertPhotos(paths);
  }, 'Could not add those images.');

  Future<void> _recordVoiceMemo() => tryOrShow(context, () async {
    final memo = await showVoiceMemoDialog(context, dateKey: _dateKey);
    if (memo == null || !mounted) return;
    _markTouched();
    await _model.addVoiceMemoDraft(memo);
  }, 'Could not add that voice memo.');

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final saved = await tryOrShow(
      context,
      () => _model.save(
        title: _titleController.text,
        text: _textController.text,
        richText: _textController.json,
      ),
      'Could not save this diary entry.',
    );
    if (!saved || !mounted) return;
    if (_dateKey == formatDateKey(DateTime.now())) {
      ref.invalidate(todayViewModelProvider);
    }
    Navigator.pop(context, true);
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
          style: Theme.of(context).textTheme.headlineSmall,
          readOnly: isGeneratingSummary,
          textCapitalization: TextCapitalization.sentences,
          decoration: journalTitleDecoration(context),
        ),
        const SizedBox(height: AppSpacing.xl),
        JournalEditor(
          controller: textController,
          images: entry.imageLocations,
          readOnly: isGeneratingSummary,
        ),
        const SizedBox(height: AppSpacing.xl),
        JournalToolbar(
          mood: entry.mood,
          onMoodSelected: onMoodSelected,
          onRecordVoiceMemo: entry.isAddingMedia ? null : onRecordVoiceMemo,
          onPickImages: entry.isSaving || isGeneratingSummary
              ? null
              : onPickImages,
          isAddingImages: entry.isAddingMedia,
        ),
        JournalAttachments(
          voiceMemos: entry.voiceMemoLocations,
          images: entry.imageLocations,
        ),
      ],
    );
  }
}
