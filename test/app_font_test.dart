import 'package:chronologe/core/database/database_providers.dart';
import 'package:chronologe/core/database/settings_database.dart';
import 'package:chronologe/core/services/device_fonts.dart';
import 'package:chronologe/core/themes/theme.dart';
import 'package:chronologe/features/authentication/viewmodels/authentication_view_model.dart';
import 'package:chronologe/features/settings/viewmodels/settings_view_model.dart';
import 'package:chronologe/features/settings/views/app_font_setting.dart';
import 'package:flutter/material.dart';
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

void main() {
  testWidgets('search, save, reopen and reset a device font', (tester) async {
    final store = _SettingsStore();
    final container = ProviderContainer(
      overrides: [
        authenticatedUserProvider.overrideWith((ref) => Stream.value(null)),
        settingsDatabaseProvider.overrideWithValue(store),
        deviceFontsProvider.overrideWith((ref) async => ['serif', 'monospace']),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => AppFontSetting(
                selected:
                    ref.watch(settingsViewModelProvider).value?.fontFamily ??
                    '',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('App font'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'mono');
    await tester.pumpAndSettle();
    expect(find.text('serif'), findsNothing);
    await tester.tap(find.text('monospace'));
    await tester.pumpAndSettle();
    expect(
      (await container.refresh(settingsViewModelProvider.future)).fontFamily,
      'monospace',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('App font'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System default'));
    await tester.pumpAndSettle();
    expect(
      (await container.refresh(settingsViewModelProvider.future)).fontFamily,
      '',
    );
  });

  test(
    'both themes use the selected face for headings, labels and body text',
    () {
      for (final theme in [
        AppTheme.light(Colors.blue, fontFamily: 'monospace'),
        AppTheme.dark(Colors.blue, fontFamily: 'monospace'),
      ]) {
        for (final style in [
          theme.textTheme.displaySmall,
          theme.textTheme.bodyLarge,
          theme.textTheme.labelMedium,
          theme.primaryTextTheme.titleMedium,
          theme.snackBarTheme.contentTextStyle,
        ]) {
          expect(style?.fontFamily, 'monospace');
        }
      }
    },
  );
}
