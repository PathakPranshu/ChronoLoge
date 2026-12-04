import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/models/timeline_item.dart';
import '../../../core/services/landmark_recognition_service.dart';
import '../../../core/services/media_encryption_provider.dart';
import '../../search/viewmodels/search_view_model.dart';
import 'entries_view_model.dart';
import 'trash_view_model.dart';

final diaryViewModelProvider = AsyncNotifierProvider.autoDispose
    .family<DiaryViewModel, DiaryViewState, String>(DiaryViewModel.new);

/// Everything needed to draw the read-only Timeline tab.
class DiaryViewState {
  const DiaryViewState({required this.timelineItems});

  final List<TimelineItem> timelineItems;
}

/// Loads a single day's automatic timeline from SQLite.
class DiaryViewModel extends AsyncNotifier<DiaryViewState> {
  DiaryViewModel(this.dateKey);

  final String dateKey;

  @override
  Future<DiaryViewState> build() async {
    final rows = await ref
        .watch(diaryDatabaseProvider)
        .getTimelineItems(dateKey);
    final items = rows.map(TimelineItem.fromRow).toList(growable: false);
    await ref.read(mediaEncryptionServiceProvider).encryptFiles([
      for (final item in items) ...item.imageLocations,
      for (final item in items) ...item.voiceMemoLocations,
    ]);
    return DiaryViewState(timelineItems: items);
  }

  Future<void> refresh() async {
    await ref
        .read(landmarkRecognitionServiceProvider)
        .enrichLocationsForDay(dateKey);
    if (!ref.mounted) return;
    ref.invalidateSelf();
    await future;
  }

  // Hides this day from the diary until it is restored from Trash.
  Future<void> moveToTrash() async {
    await ref.read(diaryDatabaseProvider).deleteEntry(dateKey);
    ref.invalidate(trashViewModelProvider);
    ref.invalidate(entriesViewModelProvider);
    ref.invalidate(searchViewModelProvider);
  }
}
