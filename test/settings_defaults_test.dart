import 'package:chronologe/core/database/database_constants.dart';
import 'package:chronologe/core/database/database_providers.dart';
import 'package:chronologe/core/database/settings_database.dart';
import 'package:chronologe/core/utils/display_helpers.dart';
import 'package:chronologe/features/authentication/viewmodels/authentication_view_model.dart';
import 'package:chronologe/features/settings/viewmodels/settings_view_model.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SettingsStore extends Fake implements SettingsDatabase {
  final values = <String, String>{};
  @override
  Future<Map<String, String>> getAllSettings() async => {...values};
  @override
  Future<void> setSetting(String key, String value) async {
    values[key] = value;
  }
}

class _User extends Fake implements User {
  @override
  String get uid => 'user-1';
}

Future<ProviderContainer> _load(_SettingsStore store) async {
  final container = ProviderContainer(
    overrides: [
      authenticatedUserProvider.overrideWith((ref) => Stream.value(_User())),
      settingsDatabaseProvider.overrideWithValue(store),
    ],
  );
  // Keeps the account and settings loaded while the test reads them.
  container.listen(authenticatedUserProvider, (_, _) {});
  container.listen(settingsViewModelProvider, (_, _) {});
  await container.read(authenticatedUserProvider.future);
  return container;
}

void main() {
  final summaryKey = DiarySettingsKeys.automaticSummaryStart('user-1');

  test('place names and AI summaries are on for a new account', () async {
    final store = _SettingsStore();
    final container = await _load(store);
    addTearDown(container.dispose);
    final settings = await container.read(settingsViewModelProvider.future);
    expect(settings.landmarkRecognitionEnabled, isTrue);
    expect(settings.automaticSummariesEnabled, isTrue);
    // Summaries start from the day the account first opened the app.
    expect(store.values[summaryKey], formatDateKey(DateTime.now()));
  });

  test('both stay off once the user turned them off', () async {
    final store = _SettingsStore()
      ..values[DiarySettingsKeys.landmarkRecognition] = 'false'
      ..values[summaryKey] = '';
    final container = await _load(store);
    addTearDown(container.dispose);
    final settings = await container.read(settingsViewModelProvider.future);
    expect(settings.landmarkRecognitionEnabled, isFalse);
    expect(settings.automaticSummariesEnabled, isFalse);
    expect(store.values[summaryKey], '');
  });
}
