import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/models/timeline_item.dart';
import '../../../core/services/place_namer.dart';
import '../../../core/services/media_encryption_provider.dart';
import '../../search/viewmodels/search_view_model.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../../today/viewmodels/today_view_model.dart';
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
    final useFahrenheit = ref.watch(useFahrenheitProvider);
    final rows = await ref
        .watch(diaryDatabaseProvider)
        .getTimelineItems(dateKey);
    final items = [
      for (final row in rows)
        TimelineItem.fromRow(row, useFahrenheit: useFahrenheit),
    ];
    await ref.read(mediaEncryptionServiceProvider).encryptFiles([
      for (final item in items) ...item.imageLocations,
      for (final item in items) ...item.voiceMemoLocations,
    ]);
    return DiaryViewState(timelineItems: items);
  }

  Future<void> refresh() async {
    await ref.read(placeNamerProvider).nameUnnamedStops(dateKey);
    if (!ref.mounted) return;
    ref.invalidateSelf();
    await future;
  }

  // Hides this day from the diary until it is restored from Trash.
  Future<void> moveToTrash() async {
    // While the Summary tab is open nothing else uses this view model, so it
    // would be gone before the deletion is done.
    final link = ref.keepAlive();
    try {
      await ref.read(diaryDatabaseProvider).deleteEntry(dateKey);
      ref.invalidate(trashViewModelProvider);
      ref.invalidate(entriesViewModelProvider);
      ref.invalidate(searchViewModelProvider);
      refreshTodayFor(ref, dateKey);
    } finally {
      link.close();
    }
  }
}
