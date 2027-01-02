import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_owner.dart';
import '../../../core/services/automatic_diary_summary_service.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import 'diary_entry_view_model.dart';
import 'entries_view_model.dart';

/// Writes the AI summary of a finished day that has none yet. Runs when the
/// diary opens or comes back into view, and hourly while the app is alive.
final pendingSummaryProvider = Provider<Future<void> Function()>((ref) {
  var running = false;
  Future<void> generate() async {
    if (running) return;
    running = true;
    try {
      final settings = await ref.read(settingsViewModelProvider.future);
      if (!settings.automaticSummariesEnabled) return;
      final date = await ref
          .read(automaticDiarySummaryServiceProvider)
          .generatePendingDay();
      if (date == null || !ref.mounted) return;
      ref.invalidate(diaryEntryViewModelProvider(date));
      ref.invalidate(entriesViewModelProvider);
    } catch (_) {
      // The next run tries again.
    } finally {
      running = false;
    }
  }

  onWorkerSkipped = generate;
  ref.onDispose(() => onWorkerSkipped = null);
  return generate;
});
