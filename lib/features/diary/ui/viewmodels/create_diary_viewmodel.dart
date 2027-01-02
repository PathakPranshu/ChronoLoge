import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/diary_media_service.dart';
import '../../../../core/utils/date_formatters.dart';
import '../../../authentication/shared/providers/auth_provider.dart';
import '../../data/models/create_diary_models.dart';
import '../../data/models/diary_mood.dart';
import '../../data/repositories/create_diary_repository.dart';
import '../../shared/providers/create_diary_provider.dart';
import '../../../../core/services/diary_ai_service.dart';

class CreateDiaryState {
  const CreateDiaryState({
    required this.date,
    this.userName = '',
    this.selectedMood = DiaryMood.neutral,
    this.personalNote = '',
    this.tags = const [],
    this.photos = const [],
    this.pendingDayPhotoPaths = const [],
    this.thumbnailPath,
    this.voiceMemos = const [],
    this.locations = const [],
    this.weatherSnapshots = const [],
    this.moments = const [],
    this.isLoading = true,
    this.isBusy = false,
    this.isGenerating = false,
    this.isEntryFinalized = false,
    this.isEntryTrashed = false,
    this.errorMessage,
    this.statusMessage,
  });

  final String date;
  final String userName;
  final DiaryMood selectedMood;
  final String personalNote;
  final List<String> tags;
  final List<DayPhotoItem> photos;
  final List<String> pendingDayPhotoPaths;
  final String? thumbnailPath;
  final List<DayAudioItem> voiceMemos;
  final List<TrackedLocationItem> locations;
  final List<WeatherSnapshotItem> weatherSnapshots;
  final List<DayMomentItem> moments;
  final bool isLoading;
  final bool isBusy;
  final bool isGenerating;
  final bool isEntryFinalized;
  final bool isEntryTrashed;
  final String? errorMessage;
  final String? statusMessage;

  double? get averageTemperatureC {
    if (weatherSnapshots.isEmpty) return null;
    final total = weatherSnapshots.fold<double>(
      0,
      (sum, item) => sum + item.temperatureC,
    );
    return total / weatherSnapshots.length;
  }

  /// Merges tracked locations and captured moments chronologically.
  List<DayTimelineEntry> get timelineItems {
    final weatherByLocation = <int, List<WeatherSnapshotItem>>{};
    for (final weather in weatherSnapshots) {
      final locId = weather.locationId;
      if (locId != null) {
        weatherByLocation.putIfAbsent(locId, () => []).add(weather);
      }
    }

    final items = <DayTimelineEntry>[
      for (final location in locations)
        LocationTimelineEntry(
          location: location,
          weatherSnapshots: weatherByLocation[location.id] ?? const [],
        ),
      for (final moment in moments) MomentTimelineEntry(moment: moment),
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    return items;
  }

  /// True when the user has at least one input or tracked context item.
  /// When false, the submit split button stays disabled.
  bool get hasAnyInput =>
      personalNote.trim().isNotEmpty ||
      photos.isNotEmpty ||
      voiceMemos.isNotEmpty ||
      locations.isNotEmpty ||
      moments.isNotEmpty ||
      tags.isNotEmpty;

  /// True when there is text/context suitable for AI diary generation
  /// (voice memos and photos are kept local and not sent to AI).
  bool get hasAiContext =>
      personalNote.trim().isNotEmpty ||
      locations.isNotEmpty ||
      moments.isNotEmpty ||
      tags.isNotEmpty;

  bool get canSubmit =>
      hasAnyInput &&
      !isLoading &&
      !isBusy &&
      !isGenerating &&
      !isEntryFinalized &&
      !isEntryTrashed;

  CreateDiaryState copyWith({
    String? date,
    String? userName,
    DiaryMood? selectedMood,
    String? personalNote,
    List<String>? tags,
    List<DayPhotoItem>? photos,
    List<String>? pendingDayPhotoPaths,
    String? thumbnailPath,
    List<DayAudioItem>? voiceMemos,
    List<TrackedLocationItem>? locations,
    List<WeatherSnapshotItem>? weatherSnapshots,
    List<DayMomentItem>? moments,
    bool? isLoading,
    bool? isBusy,
    bool? isGenerating,
    bool? isEntryFinalized,
    bool? isEntryTrashed,
    String? errorMessage,
    String? statusMessage,
    bool clearThumbnail = false,
    bool clearError = false,
    bool clearStatus = false,
  }) {
    return CreateDiaryState(
      date: date ?? this.date,
      userName: userName ?? this.userName,
      selectedMood: selectedMood ?? this.selectedMood,
      personalNote: personalNote ?? this.personalNote,
      tags: tags ?? this.tags,
      photos: photos ?? this.photos,
      pendingDayPhotoPaths: pendingDayPhotoPaths ?? this.pendingDayPhotoPaths,
      thumbnailPath: clearThumbnail
          ? null
          : (thumbnailPath ?? this.thumbnailPath),
      voiceMemos: voiceMemos ?? this.voiceMemos,
      locations: locations ?? this.locations,
      weatherSnapshots: weatherSnapshots ?? this.weatherSnapshots,
      moments: moments ?? this.moments,
      isLoading: isLoading ?? this.isLoading,
      isBusy: isBusy ?? this.isBusy,
      isGenerating: isGenerating ?? this.isGenerating,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
    );
  }
}

final createDiaryViewModelProvider =
    NotifierProvider.autoDispose<CreateDiaryViewModel, CreateDiaryState>(
      CreateDiaryViewModel.new,
    );

class CreateDiaryViewModel extends Notifier<CreateDiaryState> {
  Timer? _noteDebounce;
  bool _disposed = false;

  @override
  CreateDiaryState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _noteDebounce?.cancel();
    });

    final displayName = ref.watch(authStateProvider).value?.displayName ?? '';
    final firstName = displayName.trim().split(' ').first;
    return CreateDiaryState(
      date: AppDateFormatters.dbKey(DateTime.now()),
      userName: firstName,
    );
  }

  Future<void> initialize({
    required String date,
    required DiaryMood initialMood,
  }) async {
    state = state.copyWith(
      date: date,
      selectedMood: initialMood,
      isLoading: true,
      clearError: true,
    );

    await _reloadSnapshot(fallbackMood: initialMood);
    if (_disposed) return;

    try {
      final lostPaths = await ref
          .read(diaryMediaServiceProvider)
          .recoverLostPhotos();
      if (lostPaths.isNotEmpty && !_disposed) {
        await _registerDayPhotos(lostPaths);
      }
    } catch (_) {
      
    }
  }

  Future<void> refreshSnapshot() async {
    await _reloadSnapshot(fallbackMood: state.selectedMood);
  }

  Future<void> _reloadSnapshot({required DiaryMood fallbackMood}) async {
    try {
      final repo = ref.read(createDiaryRepositoryProvider);
      final entryStatus = await repo.checkEntryStatus(state.date);
      if (_disposed) return;

      if (entryStatus != EntryDateStatus.none) {
        state = state.copyWith(
          isLoading: false,
          isEntryFinalized: entryStatus == EntryDateStatus.active,
          isEntryTrashed: entryStatus == EntryDateStatus.trashed,
          errorMessage: entryStatus == EntryDateStatus.trashed
              ? 'A diary for this date is in Trash. Restore it from Recycle Bin.'
              : 'Diary for this date is already finalized.',
        );
        return;
      }

      final snapshot = await repo.loadDaySnapshot(
        date: state.date,
        fallbackMood: fallbackMood,
      );

      state = state.copyWith(
        selectedMood: snapshot.mood,
        personalNote: snapshot.personalNote,
        tags: snapshot.tags,
        photos: snapshot.photos,
        pendingDayPhotoPaths: snapshot.pendingDayPhotoPaths,
        voiceMemos: snapshot.voiceMemos,
        locations: snapshot.locations,
        weatherSnapshots: snapshot.weatherSnapshots,
        moments: snapshot.moments,
        isLoading: false,
        clearError: true,
      );
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: "Could not load today's context. Please try again.",
      );
    }
  }

  Future<void> updateMood(DiaryMood mood) async {
    if (state.selectedMood == mood) return;
    state = state.copyWith(selectedMood: mood, clearError: true);
    await _persistDraft();
  }

  void updatePersonalNote(String note) {
    state = state.copyWith(personalNote: note, clearError: true);
    _noteDebounce?.cancel();
    _noteDebounce = Timer(const Duration(milliseconds: 450), _persistDraft);
  }

  Future<void> flushDraft() async {
    _noteDebounce?.cancel();
    if (state.isEntryFinalized || state.isEntryTrashed || state.isLoading) {
      return;
    }
    await _persistDraft();
  }

  Future<void> _persistDraft() async {
    if (state.isEntryFinalized || state.isEntryTrashed) return;
    try {
      await ref
          .read(createDiaryRepositoryProvider)
          .saveDraftInputs(
            date: state.date,
            mood: state.selectedMood,
            personalNote: state.personalNote,
            pendingDayPhotoPaths: state.pendingDayPhotoPaths,
          );
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        errorMessage: 'Could not autosave your note right now.',
      );
    }
  }

  Future<void> toggleTag(String tag) async {
    final trimmed = tag.trim();
    if (trimmed.isEmpty) return;

    final updated = List<String>.from(state.tags);
    final existingIndex = updated.indexWhere(
      (item) => item.toLowerCase() == trimmed.toLowerCase(),
    );
    if (existingIndex >= 0) {
      updated.removeAt(existingIndex);
    } else {
      updated.add(trimmed);
    }
    await _saveTags(updated);
  }

  Future<void> addCustomTag(String rawTag) async {
    final trimmed = rawTag.trim();
    if (trimmed.isEmpty) return;

    final exists = state.tags.any(
      (item) => item.toLowerCase() == trimmed.toLowerCase(),
    );
    if (exists) return;

    await _saveTags([...state.tags, trimmed]);
  }

  Future<void> _saveTags(List<String> updatedTags) async {
    final previous = state.tags;
    state = state.copyWith(tags: updatedTags, clearError: true);
    try {
      await ref
          .read(createDiaryRepositoryProvider)
          .setTags(state.date, updatedTags);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        tags: previous,
        errorMessage: 'Could not update tags. Please try again.',
      );
    }
  }

  Future<void> pickPhotosFromGallery() async {
    if (state.isBusy || state.isGenerating) return;
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      final encryptedPaths = await ref
          .read(diaryMediaServiceProvider)
          .pickAndEncryptGalleryPhotos();
      if (_disposed) return;

      if (encryptedPaths.isNotEmpty) {
        await _registerDayPhotos(encryptedPaths);
      }
      if (_disposed) return;
      state = state.copyWith(isBusy: false);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not import selected photos. Please try again.',
      );
    }
  }

  Future<void> capturePhotoFromCamera() async {
    if (state.isBusy || state.isGenerating) return;
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      final encryptedPath = await ref
          .read(diaryMediaServiceProvider)
          .captureAndEncryptCameraPhoto();
      if (_disposed) return;

      if (encryptedPath != null) {
        await _registerDayPhotos([encryptedPath]);
      }
      if (_disposed) return;
      state = state.copyWith(isBusy: false);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not capture photo. Check camera permission.',
      );
    }
  }

  Future<void> _registerDayPhotos(List<String> encryptedPaths) async {
    final updatedPending = [...state.pendingDayPhotoPaths, ...encryptedPaths];
    final updatedPhotos = [
      ...state.photos,
      for (final path in encryptedPaths)
        DayPhotoItem(filePath: path, source: CreateDiaryMediaSource.dayInput),
    ];

    state = state.copyWith(
      pendingDayPhotoPaths: updatedPending,
      photos: updatedPhotos,
      clearError: true,
    );
    await _persistDraft();

    if (state.thumbnailPath == null && updatedPhotos.isNotEmpty) {
      await _syncThumbnailForFirstPhoto(updatedPhotos.first.filePath);
    }
  }

  Future<void> removePhoto(DayPhotoItem photo) async {
    if (state.isBusy) return;
    final wasFirstPhoto =
        state.photos.isNotEmpty &&
        state.photos.first.filePath == photo.filePath;
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      final updatedPending = photo.isFromMoment
          ? state.pendingDayPhotoPaths
          : state.pendingDayPhotoPaths
                .where((path) => path != photo.filePath)
                .toList(growable: false);

      await ref
          .read(createDiaryRepositoryProvider)
          .removePhoto(
            photo: photo,
            date: state.date,
            mood: state.selectedMood,
            personalNote: state.personalNote,
            updatedPendingDayPhotoPaths: updatedPending,
          );
      if (_disposed) return;

      await _reloadSnapshot(fallbackMood: state.selectedMood);
      if (_disposed) return;

      if (wasFirstPhoto) {
        await _syncThumbnailForFirstPhoto(
          state.photos.isEmpty ? null : state.photos.first.filePath,
        );
      }
      if (_disposed) return;
      state = state.copyWith(isBusy: false);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not remove photo. Please try again.',
      );
    }
  }

  /// Ensures a low-res encrypted thumbnail matches the current first photo,
  /// deleting any superseded thumbnail file.
  Future<void> _syncThumbnailForFirstPhoto(String? firstPhotoPath) async {
    final mediaService = ref.read(diaryMediaServiceProvider);
    final previousThumb = state.thumbnailPath;

    if (firstPhotoPath == null) {
      if (previousThumb != null) {
        try {
          await mediaService.deleteEncryptedMedia(previousThumb);
        } catch (_) {
          // Non-fatal cleanup failure.
        }
      }
      if (!_disposed) {
        state = state.copyWith(clearThumbnail: true);
      }
      return;
    }

    try {
      final newThumb = await mediaService.generateEncryptedThumbnail(
        firstPhotoPath,
      );
      if (previousThumb != null && previousThumb != newThumb) {
        try {
          await mediaService.deleteEncryptedMedia(previousThumb);
        } catch (_) {
          // Non-fatal cleanup failure.
        }
      }
      if (!_disposed) {
        state = state.copyWith(thumbnailPath: newThumb);
      }
    } catch (_) {
      
    }
  }

  Future<void> registerDayVoiceMemo({
    required String encryptedPath,
    required int durationMs,
    String transcriptLanguage = 'en',
    List<double> waveform = const [],
  }) async {
    try {
      await ref
          .read(createDiaryRepositoryProvider)
          .addDayVoiceMemo(
            date: state.date,
            encryptedPath: encryptedPath,
            durationMs: durationMs,
            transcriptLanguage: transcriptLanguage,
            waveform: waveform,
          );
      if (_disposed) return;
      await _reloadSnapshot(fallbackMood: state.selectedMood);
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        errorMessage: 'Could not save voice memo. Please try again.',
      );
    }
  }

  Future<void> removeVoiceMemo(DayAudioItem memo) async {
    if (state.isBusy) return;
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      await ref.read(createDiaryRepositoryProvider).removeVoiceMemo(memo);
      if (_disposed) return;
      await _reloadSnapshot(fallbackMood: state.selectedMood);
      if (_disposed) return;
      state = state.copyWith(isBusy: false);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not remove voice memo. Please try again.',
      );
    }
  }

  Future<void> updateVoiceMemoLanguage(
    DayAudioItem memo,
    String language,
  ) async {
    try {
      await ref
          .read(createDiaryRepositoryProvider)
          .updateVoiceMemoLanguage(memo, language);
      if (_disposed) return;

      final updated = state.voiceMemos
          .map(
            (item) => (item.id == memo.id && item.source == memo.source)
                ? item.copyWith(transcriptLanguage: language)
                : item,
          )
          .toList(growable: false);
      state = state.copyWith(voiceMemos: updated, clearError: true);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        errorMessage: 'Could not update transcript language.',
      );
    }
  }

  Future<void> removeLocation(int locationId) async {
    if (state.isBusy) return;
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      await ref.read(createDiaryRepositoryProvider).removeLocation(locationId);
      if (_disposed) return;
      await _reloadSnapshot(fallbackMood: state.selectedMood);
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        statusMessage: 'Location and its weather removed.',
      );
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not remove location. Please try again.',
      );
    }
  }

  Future<void> removeMoment(int momentId) async {
    if (state.isBusy) return;
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      await ref.read(createDiaryRepositoryProvider).removeMoment(momentId);
      if (_disposed) return;
      await _reloadSnapshot(fallbackMood: state.selectedMood);
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        statusMessage: 'Moment moved to Recycle Bin.',
      );
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not remove moment. Please try again.',
      );
    }
  }
  /// Calls the `generateDiarySummary` Cloud Function, commits the finalized
  /// diary on success, or saves an `unsaved` draft with failure reason on error.
  Future<bool> generateDiaryWithAi() async {
    if (!state.canSubmit) return false;
    _noteDebounce?.cancel();

    if (!state.hasAiContext) {
      state = state.copyWith(
        errorMessage:
            'Add a short note or tag to generate with AI, or choose "Save Diary".',
      );
      return false;
    }

    final repo = ref.read(createDiaryRepositoryProvider);
    final status = await repo.checkEntryStatus(state.date);
    if (_disposed) return false;

    if (status != EntryDateStatus.none) {
      state = state.copyWith(
        isEntryFinalized: status == EntryDateStatus.active,
        isEntryTrashed: status == EntryDateStatus.trashed,
        errorMessage: status == EntryDateStatus.trashed
            ? 'This date has a diary in Trash. Restore it from Recycle Bin.'
            : 'Diary for this date is already finalized.',
      );
      return false;
    }

    state = state.copyWith(isGenerating: true, clearError: true);

    try {
      final generated = await ref.read(diaryAiServiceProvider).generateDiary(
            date: state.date,
            overallMood: state.selectedMood,
            personalNote: state.personalNote,
            tags: state.tags,
            locations: state.locations,
            weatherSnapshots: state.weatherSnapshots,
            moments: state.moments,
            manual: true,
          );
      if (_disposed) return false;

      final thumbPath = await _ensureThumbnailReady();
      if (_disposed) return false;

      await repo.finalizeDiaryEntry(
        date: state.date,
        title: generated.title,
        content: generated.content,
        mood: state.selectedMood,
        pendingDayPhotoPaths: state.pendingDayPhotoPaths,
        thumbnailPath: thumbPath,
      );
      if (_disposed) return false;

      state = state.copyWith(
        isGenerating: false,
        isEntryFinalized: true,
        clearError: true,
      );
      return true;
    } on DiaryGenerationException catch (e) {
      await _recordFailureDraft(e.message);
      if (_disposed) return false;
      state = state.copyWith(isGenerating: false, errorMessage: e.message);
      return false;
    } on StateError catch (e) {
      if (_disposed) return false;
      state = state.copyWith(
        isGenerating: false,
        isEntryFinalized: true,
        errorMessage: e.message,
      );
      return false;
    } catch (_) {
      const msg = 'Could not generate your diary. Your inputs are saved as a draft.';
      await _recordFailureDraft(msg);
      if (_disposed) return false;
      state = state.copyWith(isGenerating: false, errorMessage: msg);
      return false;
    }
  }

  /// Finalizes the diary directly using the user's personal note and media
  /// without invoking AI.
  Future<bool> saveDiaryWithoutAi({required String title}) async {
    if (!state.canSubmit) return false;
    _noteDebounce?.cancel();

    final resolvedTitle = title.trim();
    if (resolvedTitle.isEmpty) {
      state = state.copyWith(errorMessage: 'Please enter a title to save.');
      return false;
    }

    final repo = ref.read(createDiaryRepositoryProvider);
    final status = await repo.checkEntryStatus(state.date);
    if (_disposed) return false;

    if (status != EntryDateStatus.none) {
      state = state.copyWith(
        isEntryFinalized: status == EntryDateStatus.active,
        isEntryTrashed: status == EntryDateStatus.trashed,
        errorMessage: status == EntryDateStatus.trashed
            ? 'This date has a diary in Trash. Restore it from Recycle Bin.'
            : 'Diary for this date is already finalized.',
      );
      return false;
    }

    state = state.copyWith(isBusy: true, clearError: true);

    try {
      final thumbPath = await _ensureThumbnailReady();
      if (_disposed) return false;

      await repo.finalizeDiaryEntry(
        date: state.date,
        title: resolvedTitle,
        content: state.personalNote.trim(),
        mood: state.selectedMood,
        pendingDayPhotoPaths: state.pendingDayPhotoPaths,
        thumbnailPath: thumbPath,
      );
      if (_disposed) return false;

      state = state.copyWith(
        isBusy: false,
        isEntryFinalized: true,
        clearError: true,
      );
      return true;
    } on StateError catch (e) {
      if (_disposed) return false;
      state = state.copyWith(
        isBusy: false,
        isEntryFinalized: true,
        errorMessage: e.message,
      );
      return false;
    } catch (_) {
      if (_disposed) return false;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not save your diary. Please try again.',
      );
      return false;
    }
  }

  Future<String?> _ensureThumbnailReady() async {
    if (state.photos.isEmpty) return null;
    if (state.thumbnailPath != null) return state.thumbnailPath;
    await _syncThumbnailForFirstPhoto(state.photos.first.filePath);
    return state.thumbnailPath;
  }

  Future<void> _recordFailureDraft(String reason) async {
    try {
      await ref.read(createDiaryRepositoryProvider).markDraftUnsaved(
            date: state.date,
            mood: state.selectedMood,
            personalNote: state.personalNote,
            pendingDayPhotoPaths: state.pendingDayPhotoPaths,
            failureReason: reason,
          );
    } catch (_) {
      
    }
  }
}
