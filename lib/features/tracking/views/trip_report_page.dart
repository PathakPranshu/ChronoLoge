import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/models/timeline_entry.dart';
import '../../../core/models/trip_report.dart';
import '../../../core/services/trip_transport.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/utils/display_helpers.dart';
import '../../../core/widgets/day_route_map.dart';
import '../../settings/viewmodels/settings_view_model.dart';

/// A trip in detail: the route with slow stretches marked, the distance,
/// time and speeds, how the traffic was (when driving) and the weather.
class TripReportPage extends ConsumerStatefulWidget {
  const TripReportPage({required this.trip, super.key});

  final TripEntry trip;

  @override
  ConsumerState<TripReportPage> createState() => _TripReportPageState();
}

class _TripReportPageState extends ConsumerState<TripReportPage> {
  late final DateTime _start =
      (widget.trip.from ?? widget.trip.items.first).occurredAt;
  late final DateTime _end =
      (widget.trip.to ?? widget.trip.items.last).occurredAt;
  late final Future<TripReport> _report = ref
      .read(trackingDatabaseProvider)
      .getLocationSamples(from: _start, to: _end)
      .then(
        (samples) => TripReport.fromSamples(
          samples,
          start: _start,
          end: _end,
          from: widget.trip.from?.position,
          to: widget.trip.to?.position,
          routeMetres: widget.trip.metres,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final trip = widget.trip;
    final transport = trip.transport;
    final theme = Theme.of(context);
    final from = (trip.from ?? trip.items.first).locationLabel;
    final to = (trip.to ?? trip.items.last).locationLabel;
    final use24Hour = ref.watch(use24HourProvider);
    final useMiles = ref.watch(useMilesProvider);
    String clock(DateTime time) => formatClockTime(time, use24Hour: use24Hour);
    String speed(double kmh) => formatSpeed(kmh, useMiles: useMiles);
    return Scaffold(
      appBar: AppBar(title: Text('${transport?.label ?? 'Trip'} report')),
      body: FutureBuilder(
        future: _report,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('This trip could not be loaded.'));
          }
          final report = snapshot.data;
          if (report == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final driving = transport == TripTransport.driving;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              Text(
                [from, to].where((label) => label.isNotEmpty).join(' → '),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${clock(_start)} – ${clock(_end)}',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TripRouteMap(
                trip: trip,
                height: 300,
                stretches: driving ? report.stretches : const [],
                interactive: true,
              ),
              if (driving)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Text(
                    'Red parts of the line are below ${speed(slowKmh)}.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: AppSpacing.lg),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: 2.2,
                mainAxisSpacing: AppSpacing.sm,
                crossAxisSpacing: AppSpacing.sm,
                children: [
                  _Stat(
                    Icons.straighten_rounded,
                    'Distance',
                    formatDistance(report.metres, useMiles: useMiles),
                  ),
                  _Stat(Icons.timer_outlined, 'Time', _duration(report.time)),
                  _Stat(
                    Icons.speed_rounded,
                    'Average speed',
                    speed(report.averageKmh),
                  ),
                  _Stat(
                    Icons.trending_up_rounded,
                    'Top speed',
                    report.topKmh > 0 ? speed(report.topKmh) : '–',
                  ),
                ],
              ),
              if (driving) ...[
                const SizedBox(height: AppSpacing.md),
                _Section(
                  icon: Icons.traffic_rounded,
                  title: 'Traffic',
                  lines: [_traffic(report, speed(slowKmh))],
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              _Section(
                icon: Icons.cloud_outlined,
                title: 'Weather',
                lines: _weather(trip, clock),
              ),
              if (report.stretches.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.md),
                  child: Text(
                    'Speed details are kept for 14 days, so only the '
                    'distance is shown for this trip.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  String _traffic(TripReport report, String slowSpeed) {
    if (report.stretches.isEmpty) return 'Not enough GPS readings to tell.';
    final slow = _duration(report.slow);
    if (report.heavyTraffic) {
      return 'Heavy traffic: about $slow of the trip was below $slowSpeed.';
    }
    if (report.slow >= const Duration(minutes: 1)) {
      return 'Mostly clear roads, with about $slow at a crawl '
          '(lights or short queues).';
    }
    return 'Clear roads the whole way.';
  }

  // The weather when leaving, on the way and on arriving, without repeats.
  List<String> _weather(TripEntry trip, String Function(DateTime) clock) {
    final readings = [
      ?trip.from,
      ...trip.items,
      ?trip.to,
    ].where((item) => item.weatherLabel.isNotEmpty).toList();
    final lines = <String>[];
    String? previous;
    for (final item in readings) {
      if (item.weatherLabel == previous) continue;
      previous = item.weatherLabel;
      final when = item == trip.from
          ? 'Leaving'
          : item == trip.to
          ? 'Arriving'
          : clock(item.occurredAt);
      lines.add('$when: ${item.weatherLabel}');
    }
    return lines.isEmpty ? ['No weather was recorded on this trip.'] : lines;
  }
}

String _duration(Duration time) {
  final minutes = time.inMinutes;
  if (minutes < 1) return '${time.inSeconds} s';
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${minutes % 60} min';
}

class _Stat extends StatelessWidget {
  const _Stat(this.icon, this.label, this.value);

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            Icon(icon, color: theme.colorScheme.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(label, style: theme.textTheme.labelMedium),
                  Text(
                    value,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.lines,
  });

  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final line in lines) Text(line),
          ],
        ),
      ),
    );
  }
}
