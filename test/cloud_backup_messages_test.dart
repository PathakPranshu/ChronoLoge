import 'package:chronologe/core/backup/cloud_backup_service.dart';
import 'package:chronologe/features/settings/viewmodels/cloud_backup_view_model.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _BackupService extends Fake implements CloudBackupService {
  _BackupService(this.error);
  final Object error;

  @override
  Future<CloudBackupInfo?> getLatestBackup() async => throw error;
}

Future<String?> _messageFor(Object error) async {
  final container = ProviderContainer(
    overrides: [
      cloudBackupServiceProvider.overrideWithValue(_BackupService(error)),
    ],
  );
  addTearDown(container.dispose);
  return (await container.read(cloudBackupViewModelProvider.future)).message;
}

void main() {
  test('backup errors are shown as plain sentences', () async {
    expect(
      await _messageFor(StateError('No cloud backup was found.')),
      'No cloud backup was found.',
    );
    expect(
      await _messageFor(
        FirebaseException(plugin: 'storage', code: 'unauthorized'),
      ),
      'Sign in again to use cloud backups.',
    );
    expect(
      await _messageFor(const FormatException('Unexpected character')),
      'Cloud backup failed. Please try again.',
    );
  });
}
