import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../services/neighbourhood.dart';
import '../services/trip_transport.dart';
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

/// The way from one place to the next: the location updates recorded while
/// moving, shown as one card with the route. [from] (the departure) and [to]
/// (the arrival) keep their own cards and only add the route's two ends.
final class TripEntry extends TimelineEntry {
  const TripEntry({required this.items, this.from, this.to, this.transport});

  @override
  final List<TimelineItem> items;
  final TimelineItem? from;
  final TimelineItem? to;

  /// How the user travelled, known once they arrive.
  final TripTransport? transport;

  @override
  Neighbourhood? get neighbourhood => null;

  /// The places passed on the way, in order.
  List<TimelineItem> get points => [
    for (final item in items)
      if (item.eventType == 'location_change' && item.position != null) item,
  ];

  /// The places the card lists: one every 5 minutes or so, so a long drive
  /// isn't a long list. The map's line still follows every point.
  List<TimelineItem> get listed {
    final shown = <TimelineItem>[];
    for (final point in points) {
      if (shown.isEmpty ||
          point.hasUserAdditions ||
          point.occurredAt.difference(shown.last.occurredAt) >=
              const Duration(minutes: 5)) {
        shown.add(point);
      }
    }
    return shown;
  }

  List<LatLng> get route => [
    ?from?.position,
    for (final point in points) point.position!,
    ?to?.position,
  ];

  /// The distance measured on the whole trip. While travelling, or when a
  /// note splits the trip, the line on the map, which cuts corners.
  double get metres {
    var total = 0.0;
    for (var i = 1; i < route.length; i++) {
      total += const DistanceHaversine().as(
        LengthUnit.Meter,
        route[i - 1],
        route[i],
      );
    }
    final measured = from == null ? 0.0 : to?.tripMetres ?? 0;
    return math.max(total, measured);
  }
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
/// inside. Location updates on the way between two places become one
/// [TripEntry]. Everything else keeps its own card.
List<TimelineEntry> groupTimeline(List<TimelineItem> items) =>
    _joinTrips(_groupStays(items));

List<TimelineEntry> _groupStays(List<TimelineItem> items) {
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

/// Puts the location updates after a departure (or two or more in a row) into
/// one [TripEntry]. Weather and check-ins between them, or between the
/// departure and the first of them, join it too.
List<TimelineEntry> _joinTrips(List<TimelineEntry> entries) {
  final joined = <TimelineEntry>[];
  var trip = <TimelineEntry>[];
  var after = <TimelineEntry>[]; // stay updates since the last move

  // Ends the trip so far, before the entry at [index].
  void flush(int index) {
    final from = _departure(joined.lastOrNull);
    if (trip.where(_isMove).length >= (from == null ? 2 : 1)) {
      joined.add(
        TripEntry(
          items: [for (final entry in trip) ...entry.items],
          from: from,
          to: _arrival(entries.elementAtOrNull(index)),
          transport: _nextArrival(entries.skip(index))?.transport,
        ),
      );
    } else {
      joined.addAll(trip);
    }
    joined.addAll(after);
    trip = [];
    after = [];
  }

  for (final (index, entry) in entries.indexed) {
    if (_isMove(entry)) {
      trip
        ..addAll(after)
        ..add(entry);
      after = [];
    } else if ((trip.isNotEmpty || _departure(joined.lastOrNull) != null) &&
        _isStayOnly(entry)) {
      after.add(entry);
    } else {
      flush(index);
      joined.add(entry);
    }
  }
  flush(entries.length);
  return joined;
}

// The arrival that ends the trip. A note written on the way splits the trip
// into two cards but doesn't end it.
TimelineItem? _nextArrival(Iterable<TimelineEntry> following) {
  for (final entry in following) {
    if (_departure(entry) != null) return null;
    if (_arrival(entry) case final arrival?) return arrival;
  }
  return null;
}

TimelineItem? _departure(TimelineEntry? entry) => switch (entry) {
  SingleEntry(:final item) when item.eventType == 'departure' => item,
  _ => null,
};

bool _isMove(TimelineEntry entry) => switch (entry) {
  SingleEntry(:final item) || StayEntry(head: final item?, merged: []) =>
    item.isAutomatic && item.eventType == 'location_change',
  _ => false,
};

bool _isStayOnly(TimelineEntry entry) => switch (entry) {
  SingleEntry(:final item) => _isStayUpdate(item),
  StayEntry(head: null) => true,
  _ => false,
};

TimelineItem? _arrival(TimelineEntry? entry) => switch (entry) {
  SingleEntry(:final item) || StayEntry(head: final item?)
      when _confirmedStayEvents.contains(item.eventType) =>
    item,
  _ => null,
};

bool _isStayUpdate(TimelineItem item) =>
    item.isAutomatic && _stayUpdateEvents.contains(item.eventType);

bool _samePlace(TimelineItem anchor, TimelineItem item) {
  final anchorVisit = anchor.visitId;
  final itemVisit = item.visitId;
  if (anchorVisit != null && itemVisit != null) return anchorVisit == itemVisit;
  final from = anchor.position;
  final to = item.position;
  if (from != null && to != null) {
    return const DistanceHaversine().as(LengthUnit.Meter, from, to) <=
        _samePlaceMetres;
  }
  final label = _placeLabel(anchor);
  return label.isNotEmpty && label == _placeLabel(item);
}

String _placeLabel(TimelineItem item) =>
    (item.neighbourhood?.name ?? item.locationLabel).toLowerCase();
