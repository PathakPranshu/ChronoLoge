import 'package:chronologe/core/database/database_providers.dart';
import 'package:chronologe/core/database/diary_database.dart';
import 'package:chronologe/core/services/media_encryption_provider.dart';
import 'package:chronologe/core/services/media_encryption_service.dart';
import 'package:chronologe/features/entries/viewmodels/diary_view_model.dart';
import 'package:chronologe/features/settings/models/app_settings.dart';
import 'package:chronologe/features/settings/viewmodels/settings_view_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Database extends Fake implements DiaryDatabase {
  final deleted = <String>[];

  @override
  Future<List<DiaryEntryMap>> getTimelineItems(
    String date, {
    int? itemId,
  }) async => [];

  @override
  Future<void> deleteEntry(String date) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    deleted.add(date);
  }
}

class _Encryption extends Fake implements MediaEncryptionService {
  @override
  Future<void> encryptFiles(Iterable<String> paths) async {}
}

class _Settings extends SettingsViewModel {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

void main() {
  // On the Summary tab nothing watches the day's timeline, so its view model
  // used to go away mid-deletion and the app reported a failure.
  test('a day can be deleted while its timeline is not on screen', () async {
    final database = _Database();
    final container = ProviderContainer(
      overrides: [
        diaryDatabaseProvider.overrideWithValue(database),
        mediaEncryptionServiceProvider.overrideWithValue(_Encryption()),
        settingsViewModelProvider.overrideWith(_Settings.new),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(diaryViewModelProvider('2027-01-01').notifier)
        .moveToTrash();
    expect(database.deleted, ['2027-01-01']);
  });
}
