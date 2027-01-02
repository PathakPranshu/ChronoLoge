import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/timeline_entry.dart';
import '../../../core/models/timeline_item.dart';
import '../../../core/widgets/journal_event_card.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../../tracking/views/trip_report_page.dart';
import 'snippet_dialog.dart';

/// Picks the right card for one timeline entry: an event, a stay or a trip.
/// Used by Today and by saved days.
class TimelineEntryCard extends ConsumerWidget {
  TimelineEntryCard({required this.entry, required this.isLast, this.onDelete})
    : super(key: ValueKey((entry.runtimeType, entry.items.first.id)));

  final TimelineEntry entry;
  final bool isLast;

  /// Deletes everything on the card. Saved days leave this out.
  final ValueChanged<List<TimelineItem>>? onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final use24Hour = ref.watch(use24HourProvider);
    final delete = onDelete;
    final deleteAll = delete == null ? null : () => delete(entry.items);
    void edit(TimelineItem item) => showTimelineItemEditor(context, item);

    switch (entry) {
      case StayEntry(:final head?, :final updates, :final merged):
        return JournalEventCard(
          item: head,
          updates: updates,
          merged: merged,
          use24Hour: use24Hour,
          isLast: isLast,
          onEdit: () => edit(head),
          onEditUpdate: edit,
          onDelete: deleteAll,
        );
      case StayEntry stay:
        return StayCard(
          stay: stay,
          use24Hour: use24Hour,
          isLast: isLast,
          onEditItem: edit,
          onDelete: deleteAll,
        );
      case TripEntry trip:
        return TripCard(
          trip: trip,
          use24Hour: use24Hour,
          useMiles: ref.watch(useMilesProvider),
          isLast: isLast,
          onEditItem: edit,
          onDelete: deleteAll,
          onOpen: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => TripReportPage(trip: trip)),
          ),
        );
      case SingleEntry(:final item):
        // Steps and workouts come from the phone's health app.
        final editable = !item.source.startsWith('health:');
        return JournalEventCard(
          item: item,
          use24Hour: use24Hour,
          isLast: isLast,
          onEdit: editable ? () => edit(item) : null,
          onDelete: editable ? deleteAll : null,
        );
    }
  }
}
