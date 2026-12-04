import 'package:latlong2/latlong.dart';

import '../services/neighbourhood.dart';
import 'timeline_item.dart';

/// One card on a day's timeline: a single item, or a stay that collects the
/// automatic updates recorded while the user stayed at one place.
sealed class TimelineEntry {
  const TimelineEntry();

  List<TimelineItem> get items;

  /// Place context shown at the top of the card, if any.
  Neighbourhood? get neighbourhood;
}

final class SingleEntry extends TimelineEntry {
  const SingleEntry(this.item);

  final TimelineItem item;

  @override
  List<TimelineItem> get items => [item];

  @override
  Neighbourhood? get neighbourhood =>
      item.imageLocations.isEmpty ? item.neighbourhood : null;
}

/// A stay: optionally headed by the place event that started it (arriving
/// or moving somewhere), followed by the updates recorded there.
final class StayEntry extends TimelineEntry {
  StayEntry({this.head, this.merged = const [], required this.updates})
    : assert(
        head != null
            ? updates.isNotEmpty || merged.isNotEmpty
            : updates.length > 1 && merged.isEmpty,
      );

  final TimelineItem? head;

  /// Earlier location updates for the same spot that [head] (the arrival or
  /// first visit confirmed later) replaces on screen.
  final List<TimelineItem> merged;
  final List<TimelineItem> updates;

  @override
  List<TimelineItem> get items => [...merged, ?head, ...updates];

  /// When the stay began: the first merged location update, if any.
  DateTime get startedAt => items.first.occurredAt;

  @override
  Neighbourhood? get neighbourhood {
    if (head case final head?) {
      if (head.imageLocations.isNotEmpty) return null;
      return head.neighbourhood ??
          merged
              .map((item) => item.neighbourhood)
              .firstWhere((place) => place != null, orElse: () => null);
    }
    return updates
        .map((item) => item.neighbourhood)
        .firstWhere((place) => place != null, orElse: () => null);
  }

  String get placeName =>
      neighbourhood?.name ??
      items
          .map((item) => item.locationLabel)
          .firstWhere((label) => label.isNotEmpty, orElse: () => '');
}

// Automatic updates that only say "still here": the day starting, weather
// changing and hourly check-ins.
const _stayUpdateEvents = {'day_baseline', 'weather', 'hourly_checkin'};

// Automatic events that put the user somewhere new; updates after them at the
// same spot are shown inside their card.
const _placeEvents = {'arrival', 'new_place', 'location_change'};

// A stay confirmed at a spot the user just moved to: it takes over that
// location update's card.
const _confirmedStayEvents = {'arrival', 'new_place'};

// Updates this close to where the stay started count as the same place.
const _samePlaceMetres = 250.0;

/// Collects consecutive stay updates at the same place into one [StayEntry],
/// headed by the place event they follow when there is one. A location update
/// followed by an arrival or first visit at the same spot becomes one card,
/// headed by the arrival. Updates the user added notes or media to stay
/// inside. Everything else keeps its own card.
List<TimelineEntry> groupTimeline(List<TimelineItem> items) {
  final entries = <TimelineEntry>[];
  TimelineItem? head;
  var merged = <TimelineItem>[];
  var updates = <TimelineItem>[];

  void flush() {
    final current = head;
    if (current != null && updates.isEmpty && merged.isEmpty) {
      entries.add(SingleEntry(current));
    } else if (current == null && updates.length == 1) {
      entries.add(SingleEntry(updates.single));
    } else if (current != null || updates.isNotEmpty) {
      entries.add(
        StayEntry(
          head: current,
          merged: List.unmodifiable(merged),
          updates: List.unmodifiable(updates),
        ),
      );
    }
    head = null;
    merged = [];
    updates = [];
  }

  for (final item in items) {
    final anchor = head ?? updates.firstOrNull;
    if (_isStayUpdate(item)) {
      if (anchor != null && _samePlace(anchor, item)) {
        updates.add(item);
      } else {
        flush();
        updates.add(item);
      }
      continue;
    }
    final current = head;
    if (current != null &&
        item.isAutomatic &&
        _confirmedStayEvents.contains(item.eventType) &&
        current.eventType == 'location_change' &&
        _samePlace(current, item)) {
      merged.add(current);
      head = item;
      continue;
    }
    flush();
    if (item.isAutomatic && _placeEvents.contains(item.eventType)) {
      head = item;
    } else {
      entries.add(SingleEntry(item));
    }
  }
  flush();
  return entries;
}

bool _isStayUpdate(TimelineItem item) =>
    item.isAutomatic && _stayUpdateEvents.contains(item.eventType);

bool _samePlace(TimelineItem anchor, TimelineItem item) {
  final anchorVisit = anchor.visitId;
  final itemVisit = item.visitId;
  if (anchorVisit != null && itemVisit != null) return anchorVisit == itemVisit;
  final from = anchor.position;
  final to = item.position;
  if (from != null && to != null) {
    return const Distance().as(LengthUnit.Meter, from, to) <= _samePlaceMetres;
  }
  final label = _placeLabel(anchor);
  return label.isNotEmpty && label == _placeLabel(item);
}

String _placeLabel(TimelineItem item) =>
    (item.neighbourhood?.name ?? item.locationLabel).toLowerCase();
