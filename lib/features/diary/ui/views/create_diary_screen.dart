import 'package:chronologe/core/utils/date_formatters.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/routes.dart';
import '../../../../core/services/media_encryption_service.dart';
import '../../../../core/services/voice_memo_service.dart';
import '../../data/models/create_diary_models.dart';
import '../../data/models/diary_mood.dart';
import '../viewmodels/create_diary_viewmodel.dart';
import 'widgets/create_diary_section.dart';
import 'widgets/voice_memo_recorder_sheet.dart';

class CreateDiaryScreen extends ConsumerStatefulWidget {
  const CreateDiaryScreen({super.key, required this.initialMood, this.date});

  final DiaryMood initialMood;
  final String? date;

  @override
  ConsumerState<CreateDiaryScreen> createState() => _CreateDiaryScreenState();
}

class _CreateDiaryScreenState extends ConsumerState<CreateDiaryScreen> {
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _noteFocusNode = FocusNode();
  bool _hasSyncedInitialNote = false;

  late final String _targetDate;

  late final VoiceMemoPlayerController _audioPlayer;

  @override
  void initState() {
    super.initState();
    _targetDate = widget.date ?? AppDateFormatters.dbKey(DateTime.now());
    _audioPlayer = VoiceMemoPlayerController(
      mediaEncryption: ref.read(mediaEncryptionServiceProvider),
    )..addListener(_onPlaybackStateChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(createDiaryViewModelProvider.notifier)
          .initialize(date: _targetDate, initialMood: widget.initialMood);
    });
  }

  void _onPlaybackStateChanged() {
    final error = _audioPlayer.state.errorMessage;
    if (error != null && mounted) {
      _showPlaceholderMessage(error);
    }
  }

  @override
  void dispose() {
    _audioPlayer
      ..removeListener(_onPlaybackStateChanged)
      ..dispose();
    _noteController.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  Future<void> _onMoodPillTap(DiaryMood currentMood) async {
    final picked = await context.push<DiaryMood>(
      '${Routes.moodSelector}?mood=${currentMood.storageKey}&pickOnly=true',
    );
    if (picked != null && mounted) {
      await ref.read(createDiaryViewModelProvider.notifier).updateMood(picked);
    }
  }

  Future<void> _onTimelineTap() async {
    await ref.read(createDiaryViewModelProvider.notifier).flushDraft();
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;
    await context.push('${Routes.dayTimeline}?date=$_targetDate');
    if (!mounted) return;
    await ref.read(createDiaryViewModelProvider.notifier).refreshSnapshot();
  }

  Future<void> _onAddPhoto() async {
    final notifier = ref.read(createDiaryViewModelProvider.notifier);

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from Gallery'),
                subtitle: const Text('Select one or more photos'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  notifier.pickPhotosFromGallery();
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Take a Photo'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  notifier.capturePhotoFromCamera();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Future<void> _onMicPressed() async {
    HapticFeedback.selectionClick();
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;

    final recorded = await VoiceMemoRecorderSheet.show(context);
    if (recorded == null || !mounted) return;

    await ref
        .read(createDiaryViewModelProvider.notifier)
        .registerDayVoiceMemo(
          encryptedPath: recorded.encryptedPath,
          durationMs: recorded.durationMs,
          transcriptLanguage: recorded.transcriptLanguage,
          waveform: recorded.waveform,
        );
  }

  Future<void> _onPlayMemo(DayAudioItem memo) async {
    await _audioPlayer.togglePlayback(
      encryptedPath: memo.filePath,
      fallbackDurationMs: memo.durationMs,
    );
  }

  Future<void> _onSeekMemo(DayAudioItem memo, double progress) async {
    await _audioPlayer.seekToProgress(
      encryptedPath: memo.filePath,
      progress: progress,
      fallbackDurationMs: memo.durationMs,
    );
  }

  Future<void> _onRemoveMemo(DayAudioItem memo) async {
    if (_audioPlayer.state.isActive(memo.filePath)) {
      await _audioPlayer.stopAndCleanup();
    }
    if (!mounted) return;
    await ref.read(createDiaryViewModelProvider.notifier).removeVoiceMemo(memo);
  }

  Future<void> _onGenerateDiary() async {
    FocusScope.of(context).unfocus();
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;

    final success = await ref
        .read(createDiaryViewModelProvider.notifier)
        .generateDiaryWithAi();

    if (success && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Diary generated and saved.')),
        );
      context.go('${Routes.diaryView}?date=$_targetDate');
    }
  }

  Future<void> _onSaveDiaryWithoutAi() async {
    FocusScope.of(context).unfocus();
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;

    final state = ref.read(createDiaryViewModelProvider);
    final parsedDate = DateTime.tryParse(state.date) ?? DateTime.now();
    final defaultTitle =
        '${AppDateFormatters.shortDate(parsedDate)} · ${state.selectedMood.label}';

    final controller = TextEditingController(text: defaultTitle);
    final chosenTitle = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Save Diary'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 100,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Diary Title',
            hintText: 'Give your day a short title',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (chosenTitle == null || !mounted) return;

    final success = await ref
        .read(createDiaryViewModelProvider.notifier)
        .saveDiaryWithoutAi(title: chosenTitle);

    if (success && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Diary saved.')));
      context.go('${Routes.diaryView}?date=$_targetDate');
    }
  }

  void _showPlaceholderMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final state = ref.watch(createDiaryViewModelProvider);
    final notifier = ref.read(createDiaryViewModelProvider.notifier);
    final glowColor = state.selectedMood.colorsOf(context).glowColor;

    ref.listen<CreateDiaryState>(createDiaryViewModelProvider, (prev, next) {
      if ((next.isEntryFinalized && !(prev?.isEntryFinalized ?? false)) ||
          (next.isEntryTrashed && !(prev?.isEntryTrashed ?? false))) {
        final wasSubmitting =
            (prev?.isGenerating ?? false) || (prev?.isBusy ?? false);
        if (!wasSubmitting) {
          // edge case: Opened directly for an already-finalized or trashed date.
          context.go(Routes.home);
        }
      }
      if (!_hasSyncedInitialNote && !next.isLoading) {
        _hasSyncedInitialNote = true;
        if (_noteController.text != next.personalNote) {
          _noteController.text = next.personalNote;
          _noteController.selection = TextSelection.collapsed(
            offset: _noteController.text.length,
          );
        }
      }

      if (next.errorMessage != null &&
          next.errorMessage != prev?.errorMessage) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(next.errorMessage!)));
      }
    });

    final parsedDate = DateTime.tryParse(state.date) ?? DateTime.now();
    final greeting = _timeOfDayGreeting(DateTime.now().hour);
    final greetingLine = state.userName.isNotEmpty
        ? '$greeting,\n${state.userName}'
        : greeting;

    return PopScope(
      onPopInvokedWithResult: (_, _) {
        _audioPlayer.stopAndCleanup();
        notifier.flushDraft();
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(
          backgroundColor: glowColor.withValues(alpha: 0.9),
          surfaceTintColor: Colors.transparent,
          bottomOpacity: 0,
          titleSpacing: 0,
          title: Text(AppDateFormatters.headerDate(parsedDate)),
        ),
        body: state.isLoading
            ? const Center(child: CircularProgressIndicator())
            : Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentGeometry.topCenter,
                    end: AlignmentGeometry.bottomCenter,
                    colors: [glowColor.withValues(alpha: 0.9), colors.surface],
                    stops: const [0.0, 0.48],
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      if (state.isBusy)
                        const LinearProgressIndicator(minHeight: 2),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                greetingLine,
                                style: textTheme.displaySmall?.copyWith(
                                  color: colors.onSurface,
                                  height: 1.12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                "Let's review the day",
                                style: textTheme.titleLarge?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                              const SizedBox(height: 20),

                              DaySnapshotSection(
                                mood: state.selectedMood,
                                averageTemperatureC: state.averageTemperatureC,
                                locationCount: state.locations.length,
                                momentCount: state.moments.length,
                                onMoodTap: () =>
                                    _onMoodPillTap(state.selectedMood),
                                onTimelineTap: _onTimelineTap,
                              ),

                              const SizedBox(height: 22),

                              Text(
                                'Your Personalized note',
                                style: textTheme.labelLarge?.copyWith(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: colors.outlineVariant,
                                  ),
                                ),
                                child: Stack(
                                  children: [
                                    TextField(
                                      controller: _noteController,
                                      focusNode: _noteFocusNode,
                                      minLines: 4,
                                      maxLines: 8,
                                      textCapitalization:
                                          TextCapitalization.sentences,
                                      onChanged: notifier.updatePersonalNote,
                                      style: textTheme.bodyMedium?.copyWith(
                                        color: colors.onSurface,
                                        height: 1.45,
                                      ),
                                      decoration: InputDecoration(
                                        hintText:
                                            'Add your personal thoughts, or use your keyboard mic...',
                                        hintStyle: textTheme.bodyMedium
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant
                                                  .withValues(alpha: 0.75),
                                            ),
                                        border: InputBorder.none,
                                        contentPadding:
                                            const EdgeInsets.fromLTRB(
                                              14,
                                              14,
                                              40,
                                              14,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(height: 20),

                              AddedPhotosSection(
                                photos: state.photos,
                                onAddPhoto: _onAddPhoto,
                                onRemovePhoto: notifier.removePhoto,
                              ),

                              const SizedBox(height: 20),

                              ListenableBuilder(
                                listenable: _audioPlayer,
                                builder: (context, _) {
                                  return VoiceMemosSection(
                                    memos: state.voiceMemos,
                                    playbackState: _audioPlayer.state,
                                    onPlayTap: _onPlayMemo,
                                    onRemoveMemo: _onRemoveMemo,
                                    onSeek: _onSeekMemo,
                                    onChangeLanguage:
                                        notifier.updateVoiceMemoLanguage,
                                  );
                                },
                              ),

                              const SizedBox(height: 20),

                              DiaryTagsSection(
                                selectedTags: state.tags,
                                onToggleTag: notifier.toggleTag,
                                onAddCustomTag: notifier.addCustomTag,
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Sticky bottom dock: Generate Diary + Circular Mic button.
                      Container(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          border: Border(
                            top: BorderSide(
                              color: colors.outlineVariant.withValues(
                                alpha: 0.35,
                              ),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: DiarySubmitSplitButton(
                                enabled: state.canSubmit,
                                isGenerating: state.isGenerating,
                                onGenerate: _onGenerateDiary,
                                onSaveWithoutAi: _onSaveDiaryWithoutAi,
                              ),
                            ),
                            const SizedBox(width: 12),
                            FloatingActionButton(
                              elevation: 1,
                              shape: CircleBorder(),
                              backgroundColor: colors.tertiaryFixedDim,
                              enableFeedback: true,
                              onPressed: state.isGenerating
                                  ? null
                                  : _onMicPressed,
                              child: Icon(
                                Icons.mic,
                                size: 26,
                                color: colors.onTertiaryFixedVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  String _timeOfDayGreeting(int hour) {
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }
}