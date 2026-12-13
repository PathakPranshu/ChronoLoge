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
  @override
  String? get photoURL => null;
  @override
  List<UserInfo> get providerData => const [];
}

class _Settings extends SettingsViewModel {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

void main() {
  testWidgets('sections open as pages; account stays editable', (tester) async {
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
    expect(find.text('Backups'), findsNothing);
    await tester.scrollUntilVisible(find.text('Storage'), 240);
    await tester.tap(find.text('Storage'));
    await tester.pumpAndSettle();
    // Storage opens its own page holding both cloud backups and the trash.
    expect(find.widgetWithText(AppBar, 'Storage'), findsOneWidget);
    expect(find.text('Cloud backups').hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('Trash'));
    expect(find.text('Trash').hitTestable(), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(email), position);
    // The name is edited on the account page, not from a pencil here.
    expect(find.byTooltip('Edit display name'), findsNothing);
    await tester.tap(email);
    await tester.pumpAndSettle();
    expect(find.text('Account'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      'Alex Chen',
    );
    // Signing out is a text button in the profile card.
    expect(find.widgetWithText(TextButton, 'Sign out'), findsOneWidget);
    // It asks first, and Cancel keeps you signed in.
    await tester.tap(find.widgetWithText(TextButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsNothing);
    expect(find.text('Account'), findsOneWidget);
    // Every option is on the page itself, without pop-ups.
    for (final section in ['Display name', 'Email', 'Password']) {
      expect(find.text(section), findsOneWidget);
    }
    // Deleting needs the "I understand" box ticked, right on the page.
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.text('I understand this can’t be undone'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
  });
}
