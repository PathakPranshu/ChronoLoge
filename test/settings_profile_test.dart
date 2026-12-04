import 'package:chronologe/features/authentication/viewmodels/authentication_view_model.dart';
import 'package:chronologe/features/settings/models/app_settings.dart';
import 'package:chronologe/features/settings/viewmodels/settings_view_model.dart';
import 'package:chronologe/features/settings/views/settings_page.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _User extends Fake implements User {
  @override
  String get uid => 'settings-test';
  @override
  String get displayName => 'Alex Chen';
  @override
  String get email => 'alex@example.com';
}

class _Settings extends SettingsViewModel {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

void main() {
  testWidgets('account stays pinned and editable above expanded sections', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authenticatedUserProvider.overrideWith(
            (ref) => Stream.value(_User()),
          ),
          settingsViewModelProvider.overrideWith(_Settings.new),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    await tester.pumpAndSettle();
    final email = find.text('alex@example.com');
    final position = tester.getTopLeft(email);
    await tester.scrollUntilVisible(find.text('Storage'), 240);
    await tester.tap(find.text('Storage'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Trash'));
    expect(find.text('Trash').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(email), position);
    await tester.tap(find.byTooltip('Edit display name'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'Alex Chen',
    );
  });
}
