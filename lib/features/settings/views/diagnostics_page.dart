import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/services/diagnostic_log_service.dart';
import '../../../core/services/sample_week_seeder.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/messages.dart';
import '../../entries/viewmodels/entries_view_model.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';
import '../viewmodels/settings_view_model.dart';

/// Settings > Storage > Diagnostics: demo mode and the tracking log.
class DiagnosticsPage extends StatelessWidget {
  const DiagnosticsPage({super.key});

  @override
  Widget build(BuildContext context) => const AppPage(
    title: 'Diagnostics',
    children: [
      _DemoModeCard(),
      if (kDebugMode) _SampleWeekCard(),
      _DiagnosticsCard(),
    ],
  );
}

/// For demos with simulated location jumps: stops show up after 1 minute.
class _DemoModeCard extends ConsumerWidget {
  const _DemoModeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled =
        ref.watch(settingsViewModelProvider).value?.demoModeEnabled ?? false;
    return Card(
      child: SwitchListTile.adaptive(
        secondary: const Icon(Icons.slideshow_outlined),
        title: const Text('Demo mode'),
        subtitle: const Text(
          'Count a stop after 1 minute standing still instead of 5 '
          'minutes, so location jumps show up quickly. Turn it off for real '
          'use, or traffic lights will show up as visits.',
        ),
        value: enabled,
        onChanged: ref
            .read(settingsViewModelProvider.notifier)
            .setDemoModeEnabled,
      ),
    );
  }
}

/// Debug builds only: fills the last seven days with sample Bangalore days,
/// for demos and screenshots.
class _SampleWeekCard extends ConsumerStatefulWidget {
  const _SampleWeekCard();

  @override
  ConsumerState<_SampleWeekCard> createState() => _SampleWeekCardState();
}

class _SampleWeekCardState extends ConsumerState<_SampleWeekCard> {
  bool _adding = false;

  Future<void> _addWeek() async {
    setState(() => _adding = true);
    await tryOrShow(context, () async {
      final result = await SampleWeekSeeder(
        ref.read(diaryDatabaseProvider),
        ref.read(trackingDatabaseProvider),
      ).addLastWeek();
      ref.invalidate(entriesViewModelProvider);
      if (!mounted) return;
      final skipped = result.skipped.isEmpty
          ? ''
          : ' Skipped ${result.skipped.join(', ')}: they already have entries.';
      showMessage(context, 'Added ${result.added.length} sample days.$skipped');
    }, 'Could not add the sample week.');
    if (mounted) setState(() => _adding = false);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.date_range_outlined),
        title: const Text('Add a sample week'),
        subtitle: const Text(
          'Fills the last 7 days with made-up Bangalore days: stops, '
          'drives, walks, weather and notes. Days that already have '
          'entries are skipped.',
        ),
        trailing: _adding
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : null,
        onTap: _adding ? null : _addWeek,
      ),
    );
  }
}

/// Runs a tracking check and shares or clears the diagnostic log.
class _DiagnosticsCard extends ConsumerStatefulWidget {
  const _DiagnosticsCard();

  @override
  ConsumerState<_DiagnosticsCard> createState() => _DiagnosticsCardState();
}

class _DiagnosticsCardState extends ConsumerState<_DiagnosticsCard> {
  late Future<DiagnosticLogInfo> _info = DiagnosticLogService.getInfo();
  bool _isBusy = false;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Temporary log for the foreground location service, movement '
              'changes, hourly backup worker, cached-location fallback, '
              'weather, and Android battery restrictions. It does not include '
              'exact coordinates, diary text, media paths, passwords, or '
              'encryption keys.',
            ),
            const SizedBox(height: AppSpacing.md),
            FutureBuilder<DiagnosticLogInfo>(
              future: _info,
              builder: (context, snapshot) {
                final info = snapshot.data;
                if (info == null) {
                  return const Text('Reading log details...');
                }
                final size = info.bytes < 1024
                    ? '${info.bytes} bytes'
                    : '${(info.bytes / 1024).toStringAsFixed(1)} KB';
                final updated = info.lastUpdated;
                final updatedText = updated == null
                    ? 'No entries yet'
                    : 'Last updated ${TimeOfDay.fromDateTime(updated.toLocal()).format(context)}';
                return Text('$size • $updatedText');
              },
            ),
            if (_isBusy) ...[
              const SizedBox(height: AppSpacing.md),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _isBusy ? null : _runCheck,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Run check now'),
                ),
                OutlinedButton.icon(
                  onPressed: _isBusy ? null : _shareLog,
                  icon: const Icon(Icons.ios_share_outlined),
                  label: const Text('Share log'),
                ),
                TextButton.icon(
                  onPressed: _isBusy ? null : _clearLog,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Clear'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // Runs one action with the buttons off, then reads the log size again. A
  // failure is written to the log itself, so it can still be shared.
  Future<void> _run(Future<void> Function() action, String failure) async {
    setState(() => _isBusy = true);
    await tryOrShow(context, () async {
      try {
        await action();
      } catch (error) {
        await DiagnosticLogService.record('diagnostics', failure, error: error);
        rethrow;
      }
    }, failure);
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _info = DiagnosticLogService.getInfo();
    });
  }

  Future<void> _runCheck() => _run(() async {
    final succeeded = await ref
        .read(backgroundTrackingControllerProvider.notifier)
        .runDiagnosticCheck();
    if (!mounted) return;
    showMessage(
      context,
      succeeded
          ? 'Test completed. Check Today, then share the log if needed.'
          : 'Test failed. Share the log to see where it stopped.',
    );
  }, 'Test failed. Please share the log.');

  Future<void> _shareLog() => _run(() async {
    final logFile = await DiagnosticLogService.createShareCopy();
    if (!mounted) return;
    // Tablets open the share sheet next to this card.
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        subject: 'ChronoLoge diagnostic log',
        text: 'Temporary background tracking diagnostic log.',
        files: [XFile(logFile.path, mimeType: 'text/plain')],
        fileNameOverrides: const ['chronologe-diagnostics.log'],
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }, 'Could not share the diagnostic log.');

  Future<void> _clearLog() async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Clear diagnostic log?',
      message:
          'Clear it before a fresh background test so the next log is easier '
          'to read.',
      confirmLabel: 'Clear',
      icon: Icons.delete_outline,
    );
    if (!confirmed || !mounted) return;
    await _run(DiagnosticLogService.clear, 'Could not clear the log.');
  }
}
