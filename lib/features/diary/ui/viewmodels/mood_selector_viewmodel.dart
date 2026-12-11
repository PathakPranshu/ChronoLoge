import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/database_providers.dart';
import '../../shared/diary_mood.dart';

class MoodSelectorState {
  const MoodSelectorState({
    this.selectedMood = DiaryMood.neutral,
    this.isSaving = false,
    this.errorMessage,
  });

  final DiaryMood selectedMood;
  final bool isSaving;
  final String? errorMessage;

  MoodSelectorState copyWith({
    DiaryMood? selectedMood,
    bool? isSaving,
    String? errorMessage,
    bool clearError = false,
  }) {
    return MoodSelectorState(
      selectedMood: selectedMood ?? this.selectedMood,
      isSaving: isSaving ?? this.isSaving,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final moodSelectorViewModelProvider =
    NotifierProvider.autoDispose<MoodSelectorViewModel, MoodSelectorState>(
      MoodSelectorViewModel.new,
    );

class MoodSelectorViewModel extends Notifier<MoodSelectorState> {
  @override
  MoodSelectorState build() => const MoodSelectorState();

  /// Sets the initial mood when entering the screen (e.g., edit mode).
  void initialize(DiaryMood initialMood) {
    state = state.copyWith(selectedMood: initialMood, clearError: true);
  }

  /// Selects a specific mood directly (pill bar tap).
  void selectMood(DiaryMood mood) {
    if (state.isSaving || state.selectedMood == mood) return;
    state = state.copyWith(selectedMood: mood, clearError: true);
  }

  /// Moves one step left or right along the 5-mood scale (horizontal swipe).
  /// Returns true if the mood actually changed (used to trigger haptics).
  bool stepMood(int delta) {
    if (state.isSaving) return false;
    final nextIndex = (state.selectedMood.index + delta).clamp(
      0,
      DiaryMood.values.length - 1,
    );

    // Infinite scroll
    /*
    final nextIndex;
    if ((state.selectedMood.index + delta) > DiaryMood.values.length) {
      nextIndex = 0;
    } else if ((state.selectedMood.index + delta) < 0) {
      nextIndex = DiaryMood.values.length - 1;
    } else {
      nextIndex = state.selectedMood.index + delta;
    } */

    final nextMood = DiaryMood.values[nextIndex];
    if (nextMood == state.selectedMood) return false;

    state = state.copyWith(selectedMood: nextMood, clearError: true);
    return true;
  }

  /// Persists the selected mood directly to SQLite when editing an existing diary.
  Future<bool> saveMoodForDate(String date) async {
    if (state.isSaving) return false;
    state = state.copyWith(isSaving: true, clearError: true);

    try {
      final diaryDb = ref.read(diaryDatabaseProvider);
      await diaryDb.changeMood(date, state.selectedMood.storageKey);
      state = state.copyWith(isSaving: false);
      return true;
    } catch (e) {
      state = state.copyWith(
        isSaving: false,
        errorMessage: 'Could not update mood. Please try again.',
      );
      return false;
    }
  }
}
