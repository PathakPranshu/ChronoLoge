import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/timeline_entry.dart';
import '../models/trip_report.dart';
import '../models/timeline_item.dart';
import '../utils/display_helpers.dart';
import 'journal_event_card.dart';
import 'route_backdrop.dart';
import '../themes/app_tokens.dart';

/// Background check-ins at the same place add noise to a route. Keep the
/// actual movement events and pinned personal moments, in their saved order.
/// Places passed on the way between two stops are only drawn in the line.
List<TimelineItem> routeEvents(List<TimelineItem> items) {
  final onTheWay = {
    for (final entry in groupTimeline(items))
      if (entry is TripEntry) ...entry.items.map((item) => item.id),
  };
  final positioned = items.where((item) => item.position != null);
  final route = positioned
      .where(
        (item) =>
            item.isPersonal ||
            (item.isPlaceEvent && !onTheWay.contains(item.id)),
      )
      .toList();
  if (route.isEmpty && positioned.isNotEmpty) route.add(positioned.first);
  return route;
}

class DayRouteMap extends StatefulWidget {
  const DayRouteMap({
    required this.items,
    required this.use24Hour,
    this.currentPosition,
    this.currentLabel,
    this.onOpenMoment,
    super.key,
  });

  final List<TimelineItem> items;
  final bool use24Hour;
  final LatLng? currentPosition;
  final String? currentLabel;
  final ValueChanged<TimelineItem>? onOpenMoment;

  @override
  State<DayRouteMap> createState() => _DayRouteMapState();
}

class _DayRouteMapState extends State<DayRouteMap> {
  final _map = MapController();
  int? _selectedId;
  bool _followCurrent = false;
  bool _tileLoadFailed = false;
  int _tileRequest = 0;

  @override
  void didUpdateWidget(DayRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final position = widget.currentPosition;
    if (position != null &&
        oldWidget.currentPosition != null &&
        position != oldWidget.currentPosition &&
        _followCurrent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _followCurrent && widget.currentPosition == position) {
          _map.move(position, _map.camera.zoom);
        }
      });
    }
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  void _select(TimelineItem item) {
    _followCurrent = false;
    setState(() => _selectedId = item.id);
    _map.move(item.position!, 15);
  }

  String _name(TimelineItem item) {
    final place = item.neighbourhood?.name ?? item.locationLabel;
    if (place.isEmpty) return eventAppearance(item).label;
    return item.isNearby ? 'Near $place' : place;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final stops = routeEvents(widget.items);
    final current = widget.currentPosition;
    final points = [for (final stop in stops) stop.position!];
    // The line still follows every place passed, not just the stops.
    final line = [
      for (final item in widget.items)
        if (item.position != null && (item.isPlaceEvent || item.isPersonal))
          item.position!,
    ];
    final visible = <LatLng>{...points, ?current}.toList();
    if (visible.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xxxl),
          child: Column(
            children: [
              Icon(
                Icons.wrong_location_outlined,
                size: 36,
                color: colors.primary,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'No mapped locations yet',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                widget.currentLabel ?? 'This day has no saved coordinates.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    final fit = CameraFit.coordinates(
      coordinates: visible,
      padding: const EdgeInsets.all(48),
      maxZoom: 15,
    );
    final selectedIndex = stops.indexWhere((item) => item.id == _selectedId);
    final selected = selectedIndex < 0 ? null : stops[selectedIndex];
    // Return visits can share coordinates. Draw the active pin on top.
    final markerOrder = [
      for (var i = 0; i < stops.length; i++)
        if (i != selectedIndex) i,
      if (selectedIndex >= 0) selectedIndex,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          key: _mapAnchor,
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            height: 270,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    onMapReady: () =>
                        _followCurrent = points.isEmpty && current != null,
                    onPositionChanged: (_, gesture) {
                      if (gesture) _followCurrent = false;
                    },
                    initialCenter: visible.first,
                    initialZoom: 15,
                    initialCameraFit: visible.length > 1 ? fit : null,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                  ),
                  children: [
                    const RouteBackdrop(),
                    TileLayer(
                      key: ValueKey(_tileRequest),
                      errorTileCallback: (_, _, _) {
                        if (mounted && !_tileLoadFailed) {
                          setState(() => _tileLoadFailed = true);
                        }
                      },
                      evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.example.chronologe',
                      maxNativeZoom: 19,
                    ),
                    if (line.length > 1)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: line,
                            color: colors.primary,
                            strokeWidth: 3.5,
                            pattern: const StrokePattern.dotted(),
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        if (current != null)
                          Marker(
                            point: current,
                            width: 46,
                            height: 46,
                            child: Tooltip(
                              message:
                                  widget.currentLabel ?? 'Current location',
                              child: Center(
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: colors.primary.withValues(
                                      alpha: .25,
                                    ),
                                  ),
                                  child: Center(
                                    child: Container(
                                      width: 16,
                                      height: 16,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: colors.primary,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 3,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        for (final index in markerOrder)
                          Marker(
                            point: stops[index].position!,
                            width: 44,
                            height: 48,
                            alignment: Alignment.center,
                            child: Semantics(
                              button: true,
                              label:
                                  'Route point ${index + 1}, ${_name(stops[index])}',
                              child: InkResponse(
                                onTap: () => _select(stops[index]),
                                child: Center(
                                  child: _PointNumber(
                                    index + 1,
                                    selected: index == selectedIndex,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const MapCredit(),
                  ],
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Column(
                    children: [
                      if (_tileLoadFailed)
                        IconButton.filledTonal(
                          tooltip: 'Retry street map',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: () => setState(() {
                            _tileLoadFailed = false;
                            _tileRequest++;
                          }),
                        ),
                      IconButton.filledTonal(
                        tooltip: 'Fit entire route',
                        icon: const Icon(Icons.fit_screen_outlined),
                        onPressed: () {
                          _followCurrent = false;
                          setState(() => _selectedId = null);
                          if (visible.length == 1) {
                            _map.move(visible.first, 15);
                          } else {
                            _map.fitCamera(fit);
                          }
                        },
                      ),
                      if (current != null)
                        IconButton.filledTonal(
                          tooltip: 'Center on current location',
                          icon: const Icon(Icons.my_location_rounded),
                          onPressed: () {
                            _followCurrent = true;
                            setState(() => _selectedId = null);
                            _map.move(current, 16);
                          },
                        ),
                    ],
                  ),
                ),
                if (selected != null)
                  Positioned(
                    // Beside the map credit button, so it stays reachable.
                    bottom: 10,
                    left: 10,
                    right: 56,
                    child: Material(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(14),
                      elevation: 2,
                      child: ListTile(
                        dense: true,
                        title: AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          child: Align(
                            key: ValueKey(selected.id),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _name(selected),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        subtitle: Text(
                          '${formatClockTime(selected.occurredAt, use24Hour: widget.use24Hour)} · ${eventAppearance(selected).label}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (stops.length > 1) ...[
                              IconButton(
                                tooltip: 'Previous moment',
                                icon: const Icon(Icons.chevron_left),
                                onPressed: selectedIndex > 0
                                    ? () => _select(stops[selectedIndex - 1])
                                    : null,
                              ),
                              IconButton(
                                tooltip: 'Next moment',
                                icon: const Icon(Icons.chevron_right),
                                onPressed: selectedIndex < stops.length - 1
                                    ? () => _select(stops[selectedIndex + 1])
                                    : null,
                              ),
                            ],
                            IconButton(
                              tooltip: 'Close route detail',
                              icon: Icon(Icons.close, color: colors.primary),
                              onPressed: () =>
                                  setState(() => _selectedId = null),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (stops.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xl),
          Text('Along the way', style: Theme.of(context).textTheme.titleLarge),
          if (points.length > 1)
            Text(
              'The dotted line follows where you went.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: AppSpacing.sm),
          for (final (index, item) in stops.indexed)
            Card(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: ListTile(
                selected: selected?.id == item.id,
                selectedTileColor: colors.primaryContainer.withValues(
                  alpha: .30,
                ),
                leading: _PointNumber(
                  index + 1,
                  selected: item.id == selected?.id,
                ),
                title: Text(_name(item)),
                subtitle: Text(
                  '${formatClockTime(item.occurredAt, use24Hour: widget.use24Hour)} · ${eventAppearance(item).label}',
                ),
                onTap: () {
                  _select(item);
                  final mapContext = _mapAnchor.currentContext;
                  if (mapContext != null) {
                    Scrollable.ensureVisible(
                      mapContext,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 240),
                      alignment: .05,
                    );
                  }
                },
                trailing:
                    widget.onOpenMoment != null &&
                        !item.source.startsWith('health:')
                    ? IconButton(
                        tooltip: 'Edit moment',
                        icon: const Icon(Icons.edit_outlined, size: 19),
                        onPressed: () => widget.onOpenMoment!(item),
                      )
                    : null,
              ),
            ),
        ],
      ],
    );
  }

  final _mapAnchor = GlobalKey();
}

/// A small, still map of one trip: where it started (hollow dot), the line
/// through every point, the numbered places the card lists and where it
/// ended (filled dot).
///
/// With [stretches] (the trip report), the line follows every GPS reading
/// and stretches below [slowKmh] are red.
class TripRouteMap extends StatelessWidget {
  const TripRouteMap({
    required this.trip,
    this.height = 170,
    this.stretches = const [],
    this.interactive = false,
    super.key,
  });

  final TripEntry trip;
  final double height;
  final List<TripStretch> stretches;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final route = trip.route;
    if (route.isEmpty) return const SizedBox.shrink();
    final listed = trip.listed;
    final few = listed.length <= 9;
    Marker end(LatLng point, {required bool filled}) => Marker(
      point: point,
      width: 16,
      height: 16,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: filled ? colors.primary : colors.surface,
          border: Border.all(color: colors.primary, width: 3),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            // On the timeline it's a still picture: a tap opens the trip's card
            // and a swipe scrolls the list, as if the map wasn't there.
            IgnorePointer(
              ignoring: !interactive,
              child: FlutterMap(
                // A new map when the trip grows, so it fits the whole route again.
                key: ValueKey(Object.hashAll(route)),
                options: MapOptions(
                  initialCenter: route.first,
                  initialZoom: 15,
                  initialCameraFit: route.length > 1
                      ? CameraFit.coordinates(
                          coordinates: route,
                          padding: const EdgeInsets.all(28),
                          maxZoom: 16,
                        )
                      : null,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                ),
                children: [
                  const RouteBackdrop(),
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.example.chronologe',
                    maxNativeZoom: 19,
                  ),
                  if (stretches.isNotEmpty)
                    PolylineLayer(
                      polylines: [
                        for (final stretch in stretches)
                          Polyline(
                            points: [stretch.from, stretch.to],
                            color: stretch.kmh < slowKmh
                                ? colors.error
                                : colors.primary,
                            strokeWidth: 4.5,
                          ),
                      ],
                    )
                  else if (route.length > 1)
                    PolylineLayer(
                      polylines: [
                        Polyline(
                          points: route,
                          color: colors.primary,
                          strokeWidth: 3.5,
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      if (trip.from?.position case final start?)
                        end(start, filled: false),
                      // Numbers match the list below; past 9 they overlap, so
                      // the places become small dots.
                      for (final (index, point) in listed.indexed)
                        Marker(
                          point: point.position!,
                          width: few ? 24 : 9,
                          height: few ? 24 : 9,
                          child: few
                              ? _PointNumber(
                                  index + 1,
                                  selected: true,
                                  size: 24,
                                )
                              : DecoratedBox(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: colors.primary,
                                  ),
                                ),
                        ),
                      if (trip.to?.position case final finish?)
                        end(finish, filled: true),
                    ],
                  ),
                ],
              ),
            ),
            const MapCredit(),
          ],
        ),
      ),
    );
  }
}

class _PointNumber extends StatelessWidget {
  const _PointNumber(this.number, {required this.selected, this.size = 36});
  final int number;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      alignment: Alignment.center,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: selected ? colors.primary : colors.surface,
        shape: BoxShape.circle,
        border: Border.all(color: colors.primary, width: selected ? 3 : 1.5),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '$number',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: selected ? colors.onPrimary : colors.primary,
          ),
        ),
      ),
    );
  }
}

/// The credit OpenStreetMap's tiles need, as an "i" button in the corner
/// like the Google Maps photo credits. Tapping it shows the credit and a
/// link to their copyright page.
class MapCredit extends StatelessWidget {
  const MapCredit({super.key});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomRight,
      child: IconButton(
        tooltip: 'Map credits',
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Map credits'),
            content: const Text('Map data © OpenStreetMap contributors'),
            actions: [
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse('https://www.openstreetmap.org/copyright'),
                ),
                child: const Text('Learn more'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
        icon: const CircleAvatar(
          radius: 13,
          backgroundColor: Colors.black54,
          child: Icon(Icons.info_outline, size: 16, color: Colors.white),
        ),
      ),
    );
  }
}
