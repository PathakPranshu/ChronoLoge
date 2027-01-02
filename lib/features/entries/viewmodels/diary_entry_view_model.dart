import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/constants/media_constants.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/database/diary_database.dart';
import '../../../core/database/database_constants.dart';
import '../../../core/services/automatic_diary_summary_service.dart';
import '../../../core/services/media_encryption_provider.dart';
import '../../../core/services/media_encryption_service.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/utils/file_helpers.dart';
import 'diary_view_model.dart';

final diaryEntryViewModelProvider = AsyncNotifierProvider.autoDispose
    .family<DiaryEntryViewModel, DiaryEntryState, String>(
      DiaryEntryViewModel.new,
    );

/// Everything needed to draw the editable Summary tab for one date.
class DiaryEntryState {
  const DiaryEntryState({
    required this.dateKey,
    required this.dateLabel,
    required this.title,
    required this.text,
    this.richText,
    required this.mood,
    required this.imageLocations,
    required this.voiceMemoLocations,
    this.isAddingMedia = false,
    this.isSaving = false,
  });

  final String dateKey;
  final String dateLabel;
  final String title;
  final String text;
  final String? richText;
  final String mood;
  final List<String> imageLocations;
  final List<String> voiceMemoLocations;
  final bool isAddingMedia;
  final bool isSaving;

  DiaryEntryState copyWith({
    String? title,
    String? text,
    String? richText,
    String? mood,
    List<String>? imageLocations,
    List<String>? voiceMemoLocations,
    bool? isAddingMedia,
    bool? isSaving,
  }) {
    return DiaryEntryState(
      dateKey: dateKey,
      dateLabel: dateLabel,
      title: title ?? this.title,
      text: text ?? this.text,
      richText: richText ?? this.richText,
      mood: mood ?? this.mood,
      imageLocations: imageLocations ?? this.imageLocations,
      voiceMemoLocations: voiceMemoLocations ?? this.voiceMemoLocations,
      isAddingMedia: isAddingMedia ?? this.isAddingMedia,
      isSaving: isSaving ?? this.isSaving,
    );
  }
}

/// Loads and saves one manual diary summary and its encrypted media.
class DiaryEntryViewModel extends AsyncNotifier<DiaryEntryState> {
  DiaryEntryViewModel(this.dateKey);

  final String dateKey;
  final ImagePicker _imagePicker = ImagePicker();

  // Files added since the last save. Leaving without saving deletes them.
  final List<String> _pendingImages = [];
  final List<String> _pendingVoiceMemos = [];

  MediaEncryptionService get _mediaEncryption =>
      ref.read(mediaEncryptionServiceProvider);

  @override
  Future<DiaryEntryState> build() async {
    ref.onDispose(() => unawaited(_discardPendingMedia()));
    final entry = await ref.watch(diaryDatabaseProvider).readEntry(dateKey);
    final date = DateTime.parse(dateKey);
    final imageLocations = entry?['images_loc'] as List<String>? ?? const [];
    final voiceMemoLocations =
        entry?['voice_memos_loc'] as List<String>? ?? const [];
    await _mediaEncryption.encryptFiles([
      ...imageLocations,
      ...voiceMemoLocations,
    ]);

    return DiaryEntryState(
      dateKey: dateKey,
      dateLabel: formatFriendlyDate(date),
      title: entry?['title'] as String? ?? '',
      richText: entry?['rich_text'] as String?,
      text: entry?['text_data'] as String? ?? '',
      mood: entry?['mood'] as String? ?? '',
      imageLocations: imageLocations,
      voiceMemoLocations: voiceMemoLocations,
    );
  }

  void setMood(String mood) {
    state = AsyncData(state.requireValue.copyWith(mood: mood));
  }

  // Returns a draft for the editor; nothing is saved until the user does.
  Future<DiarySummaryDraft?> generateSummary() async {
    try {
      return await ref
          .read(automaticDiarySummaryServiceProvider)
          .generateDraftForDate(dateKey);
    } finally {
      if (ref.mounted) ref.invalidate(diaryViewModelProvider(dateKey));
    }
  }

  Future<List<String>> pickImages() async {
    final current = state.requireValue;
    if (current.isAddingMedia) return [];
    final picked = <String>[];
    state = AsyncData(current.copyWith(isAddingMedia: true));

    try {
      final images = await _imagePicker.pickMultiImage(
        maxWidth: diaryImageMaxDimension,
        maxHeight: diaryImageMaxDimension,
        imageQuality: diaryImageQuality,
        limit: 10,
        requestFullMetadata: false,
      );
      await for (final destination in _mediaEncryption.storeDiaryImages(
        dateKey,
        images,
      )) {
        _pendingImages.add(destination);
        picked.add(destination);
      }
      return picked;
    } finally {
      final latest = state.requireValue;
      state = AsyncData(
        latest.copyWith(
          imageLocations: [
            ...latest.imageLocations,
            ..._newItems(latest.imageLocations, _pendingImages),
          ],
          isAddingMedia: false,
        ),
      );
    }
  }

  Future<void> addVoiceMemoDraft(String audioLocation) async {
    try {
      await _mediaEncryption.encryptFile(audioLocation);
    } catch (_) {
      await deleteFileIfPresent(audioLocation);
      rethrow;
    }
    _pendingVoiceMemos.add(audioLocation);
    final current = state.requireValue;
    state = AsyncData(
      current.copyWith(
        voiceMemoLocations: [...current.voiceMemoLocations, audioLocation],
      ),
    );
  }

  Future<void> save({
    required String title,
    required String text,
    String? richText,
  }) async {
    final current = state.requireValue;
    if (current.isSaving || current.isAddingMedia) return;
    // Closing the page mid-save must not throw this view model away.
    final keepAlive = ref.keepAlive();
    state = AsyncData(current.copyWith(isSaving: true));
    final database = ref.read(diaryDatabaseProvider);

    try {
      await database.changeManualContent(
        dateKey,
        title: title.trim(),
        textData: text,
        richText: richText,
        mood: current.mood,
        attachments: [
          for (final path in _pendingImages)
            DiaryMediaInput(location: path, type: DiaryMediaTable.imageType),
          for (final path in _pendingVoiceMemos)
            DiaryMediaInput(
              location: path,
              type: DiaryMediaTable.voiceMemoType,
            ),
        ],
      );
      _pendingImages.clear();
      _pendingVoiceMemos.clear();
      state = AsyncData(
        state.requireValue.copyWith(
          title: title.trim(),
          text: text,
          richText: richText,
          isSaving: false,
        ),
      );
    } catch (_) {
      state = AsyncData(state.requireValue.copyWith(isSaving: false));
      rethrow;
    } finally {
      keepAlive.close();
    }
  }

  Iterable<String> _newItems(List<String> current, List<String> pending) {
    final existing = current.toSet();
    return pending.where((item) => !existing.contains(item));
  }

  Future<void> _discardPendingMedia() async {
    await deleteFilesIfPresent([..._pendingImages, ..._pendingVoiceMemos]);
  }
}
