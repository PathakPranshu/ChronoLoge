import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../../core/widgets/messages.dart';
import '../../entries/viewmodels/trash_view_model.dart';
import '../../entries/views/trash_page.dart';
import '../viewmodels/cloud_backup_view_model.dart';
import '../viewmodels/settings_view_model.dart';
import 'diagnostics_page.dart';

/// Settings > Storage: cloud backups, the trash and the diagnostic log.
class StorageSettings extends ConsumerWidget {
  const StorageSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        const _CloudBackupCard(),
        Card(
          child: ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: const Text('Trash'),
            subtitle: const Text('Deleted entries are kept for 30 days'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              ref.invalidate(trashViewModelProvider);
              Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (context) => const TrashPage()),
              );
            },
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Diagnostics'),
            subtitle: const Text('Tracking logs and device checks'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const DiagnosticsPage()),
            ),
          ),
        ),
      ],
    );
  }
}

/// Turns cloud backups on and runs a backup or restore by hand.
class _CloudBackupCard extends ConsumerWidget {
  const _CloudBackupCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled =
        ref.watch(settingsViewModelProvider).value?.backupsEnabled ?? false;
    final backupState = ref.watch(cloudBackupViewModelProvider);
    final backup = backupState.value;
    final isBusy = backupState.isLoading || (backup?.isBusy ?? false);
    // Turning backups on or off is a local setting: it only waits for an
    // upload or restore to finish, never for the cloud status to load.
    final isTransferring = backup?.isBusy ?? false;
    final lastBackup = backup?.lastBackup;

    return Card(
      child: Column(
        children: [
          SwitchListTile.adaptive(
            secondary: const Icon(Icons.cloud_outlined),
            title: const Text('Cloud backups'),
            subtitle: Text(
              backupState.isLoading
                  ? 'Checking cloud backup…'
                  : lastBackup == null
                  ? 'No cloud backup yet'
                  : 'Last backup: ${_formatBackupTime(context, lastBackup)}',
            ),
            value: enabled,
            onChanged: isTransferring
                ? null
                : (value) => tryOrShow(
                    context,
                    () => ref
                        .read(settingsViewModelProvider.notifier)
                        .setBackupsEnabled(value),
                    'Could not save the backup setting.',
                  ),
          ),
          if (enabled) ...[
            if (isBusy)
              LinearProgressIndicator(
                value: backup?.progress == 0 ? null : backup?.progress,
              ),
            if (backup?.message case final message?)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  0,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    message,
                    style: TextStyle(
                      color: backup?.status == CloudBackupStatus.error
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                0,
              ),
              child: Text(
                'Backups are private and linked to your signed-in account.',
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              // Both buttons take the height of the taller one.
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: isBusy ? null : () => _backUp(context, ref),
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: const Text('Backup now'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: isBusy || lastBackup == null
                            ? null
                            : () => _restore(context, ref),
                        icon: const Icon(Icons.cloud_download_outlined),
                        label: const Text('Restore'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatBackupTime(BuildContext context, DateTime dateTime) {
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatMediumDate(dateTime);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(dateTime),
    );
    return '$date, $time';
  }

  Future<void> _backUp(BuildContext context, WidgetRef ref) async {
    await ref.read(cloudBackupViewModelProvider.notifier).backUp();
    if (context.mounted) _showResult(context, ref);
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Replace local diary?',
      message:
          'Restoring replaces the current local database with the latest '
          'cloud backup. This cannot be undone.',
      confirmLabel: 'Replace',
      icon: Icons.cloud_download_outlined,
      isDestructive: true,
    );
    if (!confirmed) return;
    await ref.read(cloudBackupViewModelProvider.notifier).restore();
    if (context.mounted) _showResult(context, ref);
  }

  void _showResult(BuildContext context, WidgetRef ref) {
    final message = ref.read(cloudBackupViewModelProvider).value?.message;
    if (message != null) showMessage(context, message);
  }
}
