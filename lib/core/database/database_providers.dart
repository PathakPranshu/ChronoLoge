import 'package:chronologe/core/database/moments_database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/authentication/shared/providers/auth_provider.dart';
import 'account_storage.dart';
import 'app_database.dart';
import 'database_key_provider.dart';
import 'diary_database.dart';
import 'diary_draft_database.dart';
import 'settings_database.dart';
import 'tracking_database.dart';
import 'user_database.dart';

/// Active Firebase UID (or null when signed out), rebuilding only
/// when the actual account identity changes.
final activeAccountIdProvider = Provider<String?>((ref) {
  return ref.watch(authStateProvider.select((auth) => auth.value?.uid));
});

final accountStorageProvider = Provider<AccountStorage>((ref) {
  final userId = ref.watch(activeAccountIdProvider);
  AccountStorage.setActive(userId); // null when signed out
  return AccountStorage.forUser(userId);
});

final databaseKeyProvider = Provider<DatabaseKeyProvider>((ref) {
  final accountStorage = ref.watch(accountStorageProvider);
  return DatabaseKeyProvider(accountStorage: accountStorage);
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final accountStorage = ref.watch(accountStorageProvider);
  final keyProvider = ref.watch(databaseKeyProvider);

  final database = AppDatabase(
    accountStorage: accountStorage,
    keyProvider: keyProvider,
  );
  ref.onDispose(database.close);
  return database;
});

final diaryDatabaseProvider = Provider<DiaryDatabase>((ref) {
  return DiaryDatabase(ref.watch(appDatabaseProvider));
});

final diaryDraftDatabaseProvider = Provider<DiaryDraftDatabase>((ref) {
  return DiaryDraftDatabase(ref.watch(appDatabaseProvider));
});

final settingsDatabaseProvider = Provider<SettingsDatabase>((ref) {
  return SettingsDatabase(ref.watch(appDatabaseProvider));
});

final userDatabaseProvider = Provider<UserDatabase>((ref) {
  return UserDatabase(ref.watch(appDatabaseProvider));
});

final trackingDatabaseProvider = Provider<TrackingDatabase>((ref) {
  return TrackingDatabase(ref.watch(appDatabaseProvider));
});

final momentsDatabaseProvider = Provider<MomentsDatabase>((ref) {
  return MomentsDatabase(ref.watch(appDatabaseProvider));
});
