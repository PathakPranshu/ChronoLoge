import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../features/authentication/viewmodels/authentication_view_model.dart';
import '../../features/settings/models/app_settings.dart';
import '../../features/settings/viewmodels/settings_view_model.dart';

/// The parts of the settings that decide how the app looks.
typedef ThemeLook = ({
  bool isDarkMode,
  String fontFamily,
  int accentColorValue,
  double textScale,
});

const defaultThemeLook = (
  isDarkMode: false,
  fontFamily: '',
  accentColorValue: AppSettings.defaultAccentColorValue,
  textScale: 1.0,
);

/// The look the app shows right now:
/// - signed out: the default look
/// - signed in: the account's own look
/// - while either is still loading: the remembered look, so the app doesn't
///   flash the default before the account's encrypted settings open.
final appThemeLookProvider = Provider<ThemeLook>((ref) {
  final user = ref.watch(authenticatedUserProvider);
  if (user case AsyncData(value: null)) return defaultThemeLook;
  final settings = ref.watch(
    settingsViewModelProvider.select(
      (settings) => switch (settings) {
        // Only fully loaded settings, never a previous account's leftovers.
        AsyncData(:final value) => (
          isDarkMode: value.isDarkMode,
          fontFamily: value.fontFamily,
          accentColorValue: value.accentColorValue,
          textScale: value.textScale,
        ),
        _ => null,
      },
    ),
  );
  return settings ?? RememberedTheme.look;
});

/// Remembers the look in a small file on the device, so the next launch
/// starts in it. It holds only colours, a font name and a text size, so it isn't
/// encrypted.
abstract final class RememberedTheme {
  static ThemeLook look = defaultThemeLook;

  static Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/startup_theme.json',
  );

  /// Called once before the first frame.
  static Future<void> load() async {
    try {
      final json = jsonDecode(await (await _file()).readAsString()) as Map;
      look = (
        isDarkMode: json['dark'] == true,
        fontFamily: json['font'] as String? ?? '',
        accentColorValue:
            json['accent'] as int? ?? AppSettings.defaultAccentColorValue,
        textScale: (json['textScale'] as num?)?.toDouble() ?? 1.0,
      );
    } catch (_) {
      // First launch, or an unreadable file: keep the default.
    }
  }

  static Future<void> remember(ThemeLook next) async {
    if (next == look) return;
    look = next;
    try {
      await (await _file()).writeAsString(
        jsonEncode({
          'dark': next.isDarkMode,
          'font': next.fontFamily,
          'accent': next.accentColorValue,
          'textScale': next.textScale,
        }),
      );
    } catch (_) {
      // Only the next launch's first frame depends on this.
    }
  }
}
