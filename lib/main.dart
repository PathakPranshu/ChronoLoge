import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/database/database_owner.dart';
import 'core/themes/startup_theme.dart';
import 'core/themes/theme.dart';
import 'core/services/device_fonts.dart';
import 'core/services/diagnostic_log_service.dart';
import 'core/services/frame_stats.dart';
import 'core/services/hourly_background_worker.dart';
import 'features/authentication/views/authentication_gate.dart';
import 'features/notifications/viewmodels/notification_view_model.dart';
import 'firebase_options.dart';

// The app starts here: initialize Flutter/Firebase, then create Riverpod.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before the hourly worker can start: it skips its run while the app is open.
  claimDatabase(DatabaseOwner.app);
  await DiagnosticLogService.record(
    'app',
    'App process started; platform=${Platform.operatingSystem}',
  );
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      await initializeHourlyBackgroundWorker();
    } catch (_) {
      // The foreground app remains usable and the failure is in diagnostics.
    }
  }
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    await DiagnosticLogService.record('app', 'Firebase initialized');
  } catch (error) {
    await DiagnosticLogService.record(
      'app',
      'Firebase initialization failed',
      error: error,
    );
    rethrow;
  }
  await RememberedTheme.load();
  FrameStats.start();
  runApp(const ProviderScope(child: MainApp()));
}

/// Builds the Material app and applies the saved light/dark theme.
class MainApp extends ConsumerWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(notificationViewModelProvider.select((_) => 0));
    // Signed in: the account's look, remembered for the next launch.
    // Signed out: back to the default.
    ref.listen(
      appThemeLookProvider,
      (_, look) => RememberedTheme.remember(look),
    );
    final themeSettings = ref.watch(appThemeLookProvider);
    final accentColor = Color(themeSettings.accentColorValue);

    final family = ref
        .watch(effectiveFontProvider(themeSettings.fontFamily))
        .value;
    return MaterialApp(
      localizationsDelegates: FlutterQuillLocalizations.localizationsDelegates,
      title: 'ChronoLoge',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(accentColor, fontFamily: family),
      darkTheme: AppTheme.dark(accentColor, fontFamily: family),
      themeMode: themeSettings.isDarkMode ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: Duration.zero,
      // The text size from Personalization, on top of the phone's own.
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final phoneScale = media.textScaler.scale(1);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(phoneScale * themeSettings.textScale),
          ),
          child: child!,
        );
      },
      home: const AuthenticationGate(),
    );
  }
}
