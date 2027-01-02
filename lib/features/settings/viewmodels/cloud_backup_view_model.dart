import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backup/cloud_backup_service.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/services/media_encryption_provider.dart';
import '../../entries/viewmodels/diary_entry_view_model.dart';
import '../../entries/viewmodels/diary_view_model.dart';
import '../../entries/viewmodels/entries_view_model.dart';
import '../../search/viewmodels/search_view_model.dart';
import '../../today/viewmodels/today_view_model.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';
import 'settings_view_model.dart';

final cloudBackupServiceProvider = Provider<CloudBackupService>((ref) {
  return CloudBackupService(
    appDatabase: ref.watch(appDatabaseProvider),
    diaryDatabase: ref.watch(diaryDatabaseProvider),
    mediaEncryption: ref.watch(mediaEncryptionServiceProvider),
  );
});

final cloudBackupViewModelProvider =
    AsyncNotifierProvider<CloudBackupViewModel, CloudBackupState>(
      CloudBackupViewModel.new,
    );

enum CloudBackupStatus { ready, uploading, restoring, success, error }

class CloudBackupState {
  const CloudBackupState({
    this.status = CloudBackupStatus.ready,
    this.progress = 0,
    this.lastBackup,
    this.mediaCount = 0,
    this.message,
  });

  final CloudBackupStatus status;
  final double progress;
  final DateTime? lastBackup;
  final int mediaCount;
  final String? message;

  bool get isBusy =>
      status == CloudBackupStatus.uploading ||
      status == CloudBackupStatus.restoring;

  CloudBackupState copyWith({
    CloudBackupStatus? status,
    double? progress,
    DateTime? lastBackup,
    int? mediaCount,
    String? message,
    bool clearMessage = false,
  }) {
    return CloudBackupState(
      status: status ?? this.status,
      progress: progress ?? this.progress,
      lastBackup: lastBackup ?? this.lastBackup,
      mediaCount: mediaCount ?? this.mediaCount,
      message: clearMessage ? null : message ?? this.message,
    );
  }
}

/// Keeps the Settings backup card separate from upload and restore work.
class CloudBackupViewModel extends AsyncNotifier<CloudBackupState> {
  CloudBackupService get _service => ref.read(cloudBackupServiceProvider);

  @override
  Future<CloudBackupState> build() async {
    try {
      // Firebase Storage retries for minutes on a bad connection; don't
      // leave the backup card loading that long.
      final backup = await _service.getLatestBackup().timeout(
        const Duration(seconds: 15),
      );
      return CloudBackupState(
        lastBackup: backup?.createdAt,
        mediaCount: backup?.mediaCount ?? 0,
      );
    } catch (error) {
      return CloudBackupState(
        status: CloudBackupStatus.error,
        message: _friendlyError(error),
      );
    }
  }

  // Creates one latest cloud backup and discards the older cloud copy.
  Future<bool> backUp() => _transfer(
    CloudBackupStatus.uploading,
    () => _service.backUp(onProgress: _setProgress),
    doneMessage: 'Cloud backup completed.',
  );

  // Restores the latest backup after the user confirms replacement.
  Future<bool> restore() => _transfer(CloudBackupStatus.restoring, () async {
    final backup = await _service.restore(onProgress: _setProgress);
    // Everything on screen came from the old database.
    ref.invalidate(settingsViewModelProvider);
    ref.invalidate(todayViewModelProvider);
    ref.invalidate(entriesViewModelProvider);
    ref.invalidate(diaryEntryViewModelProvider);
    ref.invalidate(diaryViewModelProvider);
    ref.invalidate(searchViewModelProvider);
    return backup;
  }, doneMessage: 'Cloud backup restored.');

  // Tracking is paused meanwhile, so the database doesn't change halfway.
  Future<bool> _transfer(
    CloudBackupStatus status,
    Future<CloudBackupInfo> Function() work, {
    required String doneMessage,
  }) async {
    final before = state.value ?? const CloudBackupState();
    state = AsyncData(
      before.copyWith(status: status, progress: 0, clearMessage: true),
    );
    await ref.read(backgroundLocationServiceProvider).stop();
    try {
      final backup = await work();
      state = AsyncData(
        CloudBackupState(
          status: CloudBackupStatus.success,
          progress: 1,
          lastBackup: backup.createdAt,
          mediaCount: backup.mediaCount,
          message: doneMessage,
        ),
      );
      return true;
    } catch (error) {
      state = AsyncData(
        before.copyWith(
          status: CloudBackupStatus.error,
          progress: 0,
          message: _friendlyError(error),
        ),
      );
      return false;
    } finally {
      ref.invalidate(backgroundTrackingControllerProvider);
    }
  }

  void _setProgress(double progress) {
    final current = state.value;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(progress: progress.clamp(0, 1).toDouble()),
    );
  }

  // The backup service throws StateErrors written for the user; anything else
  // (Firebase, files) is too technical to show.
  String _friendlyError(Object error) => switch (error) {
    StateError() => error.message,
    TimeoutException() || FirebaseException(code: 'retry-limit-exceeded') =>
      'Could not reach cloud backups. Check your connection.',
    FirebaseException(code: 'unauthenticated' || 'unauthorized') =>
      'Sign in again to use cloud backups.',
    FirebaseException(code: 'quota-exceeded') =>
      'Cloud backup storage is full.',
    _ => 'Cloud backup failed. Please try again.',
  };
}
