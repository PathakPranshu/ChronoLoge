import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/database/diary_database.dart';
import '../../data/repositories/trash_repository.dart';
import '../../shared/providers/trash_provider.dart';

class TrashState {
  final List<DiaryEntryMap> diaryEntries;
  final List<Map<String, Object?>> mediaItems;

  const TrashState({required this.diaryEntries, required this.mediaItems});

  bool get isEmpty => diaryEntries.isEmpty && mediaItems.isEmpty;
}

final trashViewModelProvider =
    AsyncNotifierProvider<TrashViewModel, TrashState>(TrashViewModel.new);

class TrashViewModel extends AsyncNotifier<TrashState> {
  @override
  Future<TrashState> build() async {
    await _cleanupExpiredItems();
    return _loadTrash();
  }

  static const String _lastCleanupDateKey =
      'trash_last_successful_cleanup_date';

  Future<void> _cleanupExpiredItems() async {
    final repository = ref.read(trashRepositoryProvider);

    final now = DateTime.now();
    final today =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    SharedPreferences? preferences;

    try {
      preferences = await SharedPreferences.getInstance();

      if (preferences.getString(_lastCleanupDateKey) == today) {
        return;
      }
    } catch (_) {
      // Still attempt cleanup if preference storage is unavailable.
    }

    var cleanupSucceeded = true;

    try {
      await repository.permanentlyDeleteExpiredEntries();
    } catch (_) {
      cleanupSucceeded = false;
    }

    try {
      await repository.permanentlyDeleteExpiredImages();
    } catch (_) {
      cleanupSucceeded = false;
    }

    if (cleanupSucceeded && preferences != null) {
      try {
        await preferences.setString(_lastCleanupDateKey, today);
      } catch (_) {
        // Retry cleanup on a later opening if the date cannot be saved.
      }
    }
  }

  Future<TrashState> _loadTrash() async {
    final repository = ref.read(trashRepositoryProvider);

    final diaryEntries = await repository.getTrashedEntries();
    final mediaItems = await repository.getTrashedImages();

    return TrashState(
      diaryEntries: List.unmodifiable(diaryEntries),
      mediaItems: List.unmodifiable(mediaItems),
    );
  }

  Future<void> refresh() async {
    state = const AsyncLoading();

    try {
      await _cleanupExpiredItems();
      state = AsyncData(await _loadTrash());
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
    }
  }

  Future<bool> restoreDiary(String date) {
    return _performMutation((repository) => repository.restoreEntry(date));
  }

  Future<bool> permanentlyDeleteDiary(String date) {
    return _performMutation(
      (repository) => repository.permanentlyDeleteEntry(date),
    );
  }

  Future<bool> restoreMedia(int imageId) {
    return _performMutation((repository) => repository.restoreImage(imageId));
  }

  Future<bool> permanentlyDeleteMedia(int imageId) {
    return _performMutation(
      (repository) => repository.permanentlyDeleteImage(imageId),
    );
  }

  Future<bool> _performMutation(
    Future<void> Function(TrashRepository repository) operation,
  ) async {
    final current = state.value;
    if (current == null) return false;

    final repository = ref.read(trashRepositoryProvider);

    try {
      await operation(repository);
    } catch (_) {
      state = AsyncData(current);
      return false;
    }

    try {
      state = AsyncData(await _loadTrash());
    } catch (error, stackTrace) {
      // The database mutation succeeded; don't show the old item as if
      // the mutation had failed.
      state = AsyncError(error, stackTrace);
    }

    return true;
  }
}
