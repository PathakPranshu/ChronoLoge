import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/services/media_encryption_service.dart';
import 'features/settings/shared/providers/theme_mode_provider.dart';
import 'core/notifications/notification_service.dart';
import 'features/settings/shared/providers/notification_settings_provider.dart';
import 'core/routing/router.dart';
import 'core/themes/theme.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  await NotificationService.instance.initialize();

  await MediaEncryptionService.cleanupTempDecryptedMedia();

  runApp(ProviderScope(child: const MainApp()));
}

class MainApp extends ConsumerWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goRouter = ref.watch(goRouterProvider);
    final themeMode = ref.watch(themeModeProvider);

    // Load the saved daily reminder preference.
    ref.watch(notificationSettingsProvider);

    return MaterialApp.router(
      theme: CustomTheme.lightThemeData(context),
      darkTheme: CustomTheme.darkThemeData(context),
      themeMode: themeMode,
      routerConfig: goRouter,
    );
  }
}

// JJSHH
// ChronoLoge Main App Dev : 30-09-2026
