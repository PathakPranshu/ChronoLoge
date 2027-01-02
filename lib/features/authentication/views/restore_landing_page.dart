import 'package:flutter/material.dart';

import '../../../core/backup/cloud_backup_service.dart';
import '../../../core/themes/app_tokens.dart';

class LandingLoadingPage extends StatelessWidget {
  const LandingLoadingPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: AppSpacing.lg),
              Text('Checking for your diary...'),
            ],
          ),
        ),
      ),
    );
  }
}

/// Offers the cloud backup when there is one, and a fresh start either way.
class RestoreLandingPage extends StatelessWidget {
  const RestoreLandingPage({
    required this.backup,
    required this.displayName,
    required this.isRestoring,
    required this.progress,
    required this.errorMessage,
    required this.onRestore,
    required this.onStartFresh,
    required this.onSignOut,
    super.key,
  });

  final CloudBackupInfo? backup;
  final String? displayName;
  final bool isRestoring;
  final double progress;
  final String? errorMessage;
  final VoidCallback? onRestore;
  final VoidCallback onStartFresh;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cleanName = displayName?.trim() ?? '';
    final backup = this.backup;
    final hasBackup = backup != null;

    return _CenteredPage(
      children: [
        Container(
          width: 88,
          height: 88,
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            hasBackup
                ? Icons.cloud_download_outlined
                : Icons.auto_stories_outlined,
            size: 42,
            color: colors.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: AppSpacing.xxl),
        Text(
          cleanName.isEmpty ? 'Welcome' : 'Welcome, $cleanName',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineMedium,
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          hasBackup
              ? 'We found a cloud backup for this account.'
              : 'There is no diary on this phone yet.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        if (backup != null) ...[
          const SizedBox(height: AppSpacing.xl),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                children: [
                  _BackupDetail(
                    icon: Icons.schedule_outlined,
                    label: _formatBackupTime(context, backup.createdAt),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _BackupDetail(
                    icon: Icons.photo_library_outlined,
                    label: backup.mediaCount == 1
                        ? '1 media file'
                        : '${backup.mediaCount} media files',
                  ),
                ],
              ),
            ),
          ),
        ],
        if (isRestoring) ...[
          const SizedBox(height: AppSpacing.xxl),
          LinearProgressIndicator(value: progress > 0 ? progress : null),
          const SizedBox(height: AppSpacing.sm),
          Text(
            progress > 0
                ? 'Downloading your diary... ${(progress * 100).round()}%'
                : 'Preparing your download...',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (errorMessage != null) ...[
          const SizedBox(height: AppSpacing.xl),
          Text(
            errorMessage!,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.error),
          ),
        ],
        const SizedBox(height: AppSpacing.xxl),
        if (hasBackup)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: isRestoring ? null : onRestore,
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(isRestoring ? 'Restoring...' : 'Restore backup'),
            ),
          ),
        if (hasBackup) const SizedBox(height: AppSpacing.md),
        SizedBox(
          width: double.infinity,
          child: hasBackup
              ? OutlinedButton(
                  onPressed: isRestoring ? null : onStartFresh,
                  child: const Text('Start fresh'),
                )
              : FilledButton(
                  onPressed: isRestoring ? null : onStartFresh,
                  child: const Text('Start a new diary'),
                ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextButton(
          onPressed: isRestoring ? null : onSignOut,
          child: const Text('Use another account'),
        ),
      ],
    );
  }

  String _formatBackupTime(BuildContext context, DateTime dateTime) {
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatMediumDate(dateTime);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(dateTime),
    );
    return '$date at $time';
  }
}

class _BackupDetail extends StatelessWidget {
  const _BackupDetail({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: AppSpacing.md),
        Expanded(child: Text(label)),
      ],
    );
  }
}

/// Shown when the phone's diary or the cloud could not be checked.
class LandingErrorPage extends StatelessWidget {
  const LandingErrorPage({
    required this.isCloudFailure,
    required this.onRetry,
    required this.onContinue,
    required this.onSignOut,
    super.key,
  });

  final bool isCloudFailure;
  final VoidCallback onRetry;
  final VoidCallback? onContinue;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return _CenteredPage(
      children: [
        const Icon(Icons.cloud_off_outlined, size: 52),
        const SizedBox(height: AppSpacing.lg),
        Text(
          isCloudFailure
              ? 'Could not check for a cloud backup.'
              : 'Could not open your local diary.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: AppSpacing.sm),
        if (onContinue != null)
          const Text(
            'You can continue and restore later from Settings.',
            textAlign: TextAlign.center,
          ),
        const SizedBox(height: AppSpacing.xxl),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
        if (onContinue != null)
          TextButton(
            onPressed: onContinue,
            child: const Text('Continue without restoring'),
          ),
        TextButton(
          onPressed: onSignOut,
          child: const Text('Use another account'),
        ),
      ],
    );
  }
}

class _CenteredPage extends StatelessWidget {
  const _CenteredPage({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xxxl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    ),
  );
}
