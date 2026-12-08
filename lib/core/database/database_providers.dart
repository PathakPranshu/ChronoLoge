import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/authentication/viewmodels/authentication_view_model.dart';
import 'account_storage.dart';
import 'app_database.dart';
import 'diary_database.dart';
import 'settings_database.dart';
import 'tracking_database.dart';

/// The signed-in account's storage on this phone; null when signed out.
/// Everything below rebuilds when a different account signs in.
final accountProvider = Provider<AccountStorage?>((ref) {
  final userId = ref.watch(
    authenticatedUserProvider.select((user) => user.value?.uid),
  );
  return userId == null ? null : AccountStorage(userId);
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final account = ref.watch(accountProvider);
  if (account == null) throw StateError('Sign in to open a diary.');
  final database = AppDatabase(account);
  ref.onDispose(database.close);
  return database;
});

final diaryDatabaseProvider = Provider<DiaryDatabase>((ref) {
  return DiaryDatabase(ref.watch(appDatabaseProvider));
});

final settingsDatabaseProvider = Provider<SettingsDatabase>((ref) {
  return SettingsDatabase(ref.watch(appDatabaseProvider));
});

final trackingDatabaseProvider = Provider<TrackingDatabase>((ref) {
  return TrackingDatabase(ref.watch(appDatabaseProvider));
});
