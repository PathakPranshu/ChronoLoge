import 'dart:async';

import 'package:chronologe/core/themes/startup_theme.dart';
import 'package:chronologe/features/authentication/viewmodels/authentication_view_model.dart';
import 'package:chronologe/features/settings/models/app_settings.dart';
import 'package:chronologe/features/settings/viewmodels/settings_view_model.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _User extends Fake implements User {
  @override
  String get uid => 'theme-test';
}

class _Settings extends SettingsViewModel {
  @override
  Future<AppSettings> build() async =>
      const AppSettings(isDarkMode: true, accentColorValue: 0xff3366cc);
}

void main() {
  test('remembered look while loading, account look when signed in, '
      'default after sign-out', () async {
    const remembered = (
      isDarkMode: true,
      fontFamily: '',
      accentColorValue: 0xff00aa55,
      textScale: 1.3,
    );
    RememberedTheme.look = remembered;
    final users = StreamController<User?>();
    addTearDown(users.close);
    final container = ProviderContainer(
      overrides: [
        authenticatedUserProvider.overrideWith((ref) => users.stream),
        settingsViewModelProvider.overrideWith(_Settings.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(appThemeLookProvider, (_, _) {});

    // Firebase hasn't said who is signed in yet.
    expect(container.read(appThemeLookProvider), remembered);

    users.add(_User());
    await container.read(authenticatedUserProvider.future);
    await container.read(settingsViewModelProvider.future);
    expect(container.read(appThemeLookProvider).accentColorValue, 0xff3366cc);

    users.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(appThemeLookProvider), defaultThemeLook);
  });
}
