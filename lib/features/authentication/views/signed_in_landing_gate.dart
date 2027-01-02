import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backup/cloud_backup_service.dart';
import '../../../core/database/database_constants.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/services/diagnostic_log_service.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../navigation/views/app_shell.dart';
import '../../settings/viewmodels/cloud_backup_view_model.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../../today/viewmodels/today_view_model.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';
import '../viewmodels/authentication_view_model.dart';
import 'location_access_page.dart';
import 'restore_landing_page.dart';

/// Offers cloud restore when a signed-in user has no diary on this phone.
class SignedInLandingGate extends ConsumerStatefulWidget {
  const SignedInLandingGate({
    required this.userId,
    this.displayName,
    super.key,
  });

  final String userId;
  final String? displayName;

  @override
  ConsumerState<SignedInLandingGate> createState() =>
      _SignedInLandingGateState();
}

class _SignedInLandingGateState extends ConsumerState<SignedInLandingGate> {
  static const _locationPending = 'location_pending';
  late Future<_LandingCheck> _check = _checkForBackup();
  bool _openApp = false;
  // Null until the user restored a backup (true) or chose to start fresh.
  bool? _backupWasRestored;
  bool _isRestoring = false;
  String? _restoreError;

  String get _handledSetting => 'restore_landing_handled_${widget.userId}';

  @override
  void didUpdateWidget(covariant SignedInLandingGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId == widget.userId) return;
    _openApp = false;
    _backupWasRestored = null;
    _isRestoring = false;
    _restoreError = null;
    _check = _checkForBackup();
  }

  @override
  Widget build(BuildContext context) {
    if (_openApp) return _SignedInApp(userId: widget.userId);

    return FutureBuilder<_LandingCheck>(
      future: _check,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LandingLoadingPage();
        }
        if (snapshot.hasError) {
          final isCloudFailure = snapshot.error is _CloudBackupCheckFailure;
          return LandingErrorPage(
            isCloudFailure: isCloudFailure,
            onRetry: _retry,
            onContinue: isCloudFailure ? _startWithoutBackup : null,
            onSignOut: _signOut,
          );
        }

        final check = snapshot.requireData;
        if (check.openApp) return _SignedInApp(userId: widget.userId);
        if (check.needsLocationSetup) {
          return LocationAccessPage(onComplete: _finishLocationSetup);
        }
        return RestoreLandingPage(
          backup: check.backup,
          displayName: widget.displayName,
          isRestoring: _isRestoring,
          progress: _restoreProgress,
          errorMessage: _restoreError,
          onRestore: check.backup == null ? null : _restore,
          onStartFresh: () =>
              _confirmStartFresh(hasCloudBackup: check.backup != null),
          onSignOut: _signOut,
        );
      },
    );
  }

  double get _restoreProgress {
    if (!_isRestoring) return 0;
    return ref.watch(cloudBackupViewModelProvider).value?.progress ?? 0;
  }

  Future<_LandingCheck> _checkForBackup() async {
    try {
      final localCheck = await _checkLocalDiary();
      if (localCheck != null) return localCheck;
    } catch (error) {
      await DiagnosticLogService.record(
        'restore',
        'Local diary check failed (${error.runtimeType})',
      );
      rethrow;
    }
    try {
      final backup = await ref
          .read(cloudBackupServiceProvider)
          .getLatestBackup();
      return _LandingCheck(backup: backup);
    } catch (error) {
      final reason = error is FirebaseException
          ? error.code
          : error.runtimeType;
      await DiagnosticLogService.record(
        'restore',
        'Cloud backup check failed ($reason)',
      );
      throw const _CloudBackupCheckFailure();
    }
  }

  // Decides from what is already on this phone; null means there is no diary
  // yet, so the cloud is checked next.
  Future<_LandingCheck?> _checkLocalDiary() async {
    final settings = ref.read(settingsDatabaseProvider);
    final restored = _backupWasRestored;
    if (restored != null) {
      // A restored diary that had tracking off needs no location setup.
      final trackingWasOff =
          restored &&
          await settings.getSetting(DiarySettingsKeys.automaticTracking) ==
              'false';
      if (trackingWasOff) {
        await settings.setSetting(_handledSetting, 'true');
        return const _LandingCheck(openApp: true);
      }
      await settings.setSettings({
        _handledSetting: _locationPending,
        DiarySettingsKeys.automaticTracking: 'false',
      });
      ref.invalidate(settingsViewModelProvider);
      return const _LandingCheck(needsLocationSetup: true);
    }

    final landingStatus = await settings.getSetting(_handledSetting);
    if (landingStatus == _locationPending) {
      return const _LandingCheck(needsLocationSetup: true);
    }
    if (landingStatus == 'true') {
      return const _LandingCheck(openApp: true);
    }
    if (await ref.read(diaryDatabaseProvider).hasAnyEntries()) {
      return const _LandingCheck(openApp: true);
    }
    return null;
  }

  void _retry() {
    setState(() {
      _restoreError = null;
      _check = _checkForBackup();
    });
  }

  Future<void> _restore() async {
    if (_isRestoring) return;
    setState(() {
      _isRestoring = true;
      _restoreError = null;
    });

    final restored = await ref
        .read(cloudBackupViewModelProvider.notifier)
        .restore();
    if (!mounted) return;
    if (!restored) {
      setState(() {
        _isRestoring = false;
        _restoreError = ref.read(cloudBackupViewModelProvider).value?.message;
      });
      return;
    }

    _advanceToLocationSetup(restored: true);
  }

  Future<void> _confirmStartFresh({required bool hasCloudBackup}) async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Start a new diary?',
      message: hasCloudBackup
          ? 'Your cloud backup will stay available. You can restore it later from Settings.'
          : 'ChronoLoge will create a new local diary on this phone.',
      confirmLabel: 'Start fresh',
      icon: Icons.auto_stories_outlined,
    );
    if (confirmed && mounted) _startWithoutBackup();
  }

  void _startWithoutBackup() => _advanceToLocationSetup(restored: false);

  void _advanceToLocationSetup({required bool restored}) {
    _backupWasRestored = restored;
    _isRestoring = false;
    _retry();
  }

  Future<void> _finishLocationSetup(bool enabled) async {
    await ref.read(settingsDatabaseProvider).setSettings({
      _handledSetting: 'true',
      DiarySettingsKeys.automaticTracking: enabled.toString(),
      DiarySettingsKeys.mode: enabled ? 'auto' : 'manual',
    });
    if (!mounted) return;
    ref.invalidate(settingsViewModelProvider);
    ref.invalidate(todayViewModelProvider);
    setState(() => _openApp = true);
  }

  Future<void> _signOut() async {
    await ref.read(authenticationViewModelProvider.notifier).signOut();
  }
}

// The cloud could not be reached; unlike a broken local diary, the user may
// carry on without it.
class _CloudBackupCheckFailure implements Exception {
  const _CloudBackupCheckFailure();
}

/// Where to go after signing in: the app, location setup, or (when both are
/// false) the page that offers to restore [backup] or start fresh.
class _LandingCheck {
  const _LandingCheck({
    this.openApp = false,
    this.needsLocationSetup = false,
    this.backup,
  });

  final bool openApp;
  final bool needsLocationSetup;
  final CloudBackupInfo? backup;
}

/// The app itself. Watching the tracker here starts it with the app.
class _SignedInApp extends ConsumerWidget {
  const _SignedInApp({required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(backgroundTrackingControllerProvider);
    return AppShell(userId: userId);
  }
}
