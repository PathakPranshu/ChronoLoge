import 'package:chronologe/features/settings/ui/views/change_pin_screen.dart';
import 'package:chronologe/features/settings/ui/views/diary_generation_settings_screen.dart';
import 'package:chronologe/features/settings/ui/views/privacy_security_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../demo.dart';
import '../../features/authentication/shared/providers/auth_provider.dart';
import '../../features/authentication/shared/providers/secure_storage_provider.dart';
import '../../features/authentication/ui/login/login_screen.dart';
import '../../features/authentication/ui/register/register_screen.dart';
import '../../features/authentication/ui/security/views/pin_setup_screen.dart';
import '../../features/authentication/ui/security/views/unlock_screen.dart';
import '../../features/diary/data/models/diary_mood.dart';
import '../../features/diary/ui/diary_screen.dart';
import '../../features/diary/ui/views/create_diary_screen.dart';
import '../../features/diary/ui/views/day_timeline_review_screen.dart';
import '../../features/diary/ui/views/diary_view_screen.dart';
import '../../features/diary/ui/views/moments_story_screen.dart';
import '../../features/diary/ui/views/mood_selector_screen.dart';
import '../../features/diary/ui/views/photo_viewer_screen.dart';
import '../../features/diary_drafts/ui/draft_editor_screen.dart';
import '../../features/diary_drafts/ui/drafts_screen.dart';
import '../../features/settings/ui/views/account_screen.dart';
import '../../features/settings/ui/views/notification_settings_screen.dart';
import '../../features/settings/ui/views/preferences_screen.dart';
import '../../features/settings/ui/views/settings_screen.dart';
import '../../features/trash/ui/views/trash_screen.dart';
import '../utils/date_formatters.dart';
import 'router_provider.dart';
import 'routes.dart';

final goRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = ValueNotifier<int>(0);

  ref.listen(authStateProvider, (_, _) => refreshNotifier.value++);
  ref.listen(sessionUnlockedProvider, (_, _) => refreshNotifier.value++);
  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    initialLocation: Routes.home,
    refreshListenable: refreshNotifier,
    redirect: (context, state) => _redirect(context, state, ref),
    routes: [
      GoRoute(
        path: Routes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: Routes.register,
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: Routes.pinSetup,
        builder: (context, state) => const PinSetupScreen(),
      ),
      GoRoute(
        path: Routes.unlock,
        builder: (context, state) => const UnlockScreen(),
      ),
      GoRoute(
        path: Routes.settings,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: Routes.preferences,
        builder: (context, state) => const PreferencesScreen(),
      ),
      GoRoute(
        path: Routes.notifications,
        builder: (context, state) => const NotificationSettingsScreen(),
      ),
      GoRoute(
        path: Routes.privacySecuritySettings,
        builder: (context, state) => const PrivacySecurityScreen(),
      ),
      GoRoute(
        path: Routes.changePin,
        builder: (context, state) => const ChangePinScreen(),
      ),
      GoRoute(
        path: Routes.diaryGenerationSettings,
        builder: (context, state) => const DiaryGenerationScreen(),
      ),
      GoRoute(
        path: Routes.trash,
        builder: (context, state) => const TrashScreen(),
      ),
      GoRoute(
        path: Routes.account,
        builder: (context, state) => const AccountScreen(),
      ),
      GoRoute(
        path: Routes.drafts,
        builder: (context, state) => const DraftsScreen(),
      ),
      GoRoute(
        path: Routes.diary,
        builder: (context, state) => const DiaryScreen(),
      ),
      GoRoute(
        path: Routes.diaryView,
        builder: (context, state) {
          final rawDate = state.uri.queryParameters['date'];
          final date = (rawDate != null && rawDate.isNotEmpty)
              ? rawDate
              : AppDateFormatters.dbKey(DateTime.now());
          return DiaryViewScreen(date: date);
        },
      ),
      GoRoute(
        path: Routes.moodSelector,
        builder: (context, state) {
          final initialMood = DiaryMood.fromStorageKey(
            state.uri.queryParameters['mood'],
          );
          final editDate = state.uri.queryParameters['date'];
          final isEdit = editDate != null && editDate.isNotEmpty;
          final pickOnly = state.uri.queryParameters['pickOnly'] == 'true';

          return MoodSelectorScreen(
            initialMood: initialMood,
            title: isEdit || pickOnly ? 'Update Mood' : 'Create New Diary',
            confirmLabel: isEdit
                ? 'Save Mood'
                : (pickOnly ? 'Select Mood' : 'Proceed'),
            editDate: isEdit ? editDate : null,
            onMoodConfirmed: (isEdit || pickOnly)
                ? null // Pops with the selected DiaryMood
                : (mood) {
                    context.push(
                      '${Routes.createDiary}?mood=${mood.storageKey}',
                    );
                  },
          );
        },
      ),
      GoRoute(
        path: Routes.createDiary,
        builder: (context, state) {
          final initialMood = DiaryMood.fromStorageKey(
            state.uri.queryParameters['mood'],
          );
          final date = state.uri.queryParameters['date'];
          return CreateDiaryScreen(
            initialMood: initialMood,
            date: (date != null && date.isNotEmpty) ? date : null,
          );
        },
      ),
      GoRoute(
        path: Routes.dayTimeline,
        builder: (context, state) {
          final date = state.uri.queryParameters['date'];
          final readOnly = state.uri.queryParameters['readOnly'] == 'true';
          return DayTimelineReviewScreen(date: date, readOnly: readOnly);
        },
      ),
      GoRoute(
        path: Routes.photoViewer,
        builder: (context, state) {
          final args = state.extra is PhotoViewerArgs
              ? state.extra! as PhotoViewerArgs
              : const PhotoViewerArgs(photos: []);
          return PhotoViewerScreen(
            photos: args.photos,
            initialIndex: args.initialIndex,
          );
        },
      ),
      GoRoute(
        path: Routes.momentStories,
        builder: (context, state) {
          final args = state.extra is MomentsStoryArgs
              ? state.extra! as MomentsStoryArgs
              : const MomentsStoryArgs(date: '', moments: []);
          return MomentsStoryScreen(
            date: args.date,
            moments: args.moments,
            initialIndex: args.initialIndex,
          );
        },
      ),
      GoRoute(
        path: Routes.draftEditor,
        builder: (context, state) {
          final date = state.uri.queryParameters['date'];

          if (date == null || date.isEmpty) {
            return const Scaffold(
              body: Center(child: Text('Draft date is missing.')),
            );
          }

          return DraftEditorScreen(date: date);
        },
      ),
      GoRoute(
        path: Routes.home,
        builder: (context, state) => const DemoWelcome(),
      ),
    ],
  );
});

Future<String?> _redirect(
  BuildContext context,
  GoRouterState state,
  Ref ref,
) async {
  final authState = ref.read(authStateProvider);
  final isUnlocked = ref.read(sessionUnlockedProvider);

  if (authState.isLoading) return null;

  final isLoggedIn = authState.value != null;
  final isAuthRoute =
      state.matchedLocation == Routes.login ||
      state.matchedLocation == Routes.register;

  if (!isLoggedIn) {
    return isAuthRoute ? null : Routes.login;
  }

  if (isLoggedIn) {
    final secureStorage = ref.read(secureStorageProvider);
    final hasPin = await secureStorage.hasPin();
    final settingPIN = state.matchedLocation == Routes.pinSetup;
    final unlocking = state.matchedLocation == Routes.unlock;

    // Must set up a PIN if they haven't.
    if (!hasPin) {
      return settingPIN ? null : Routes.pinSetup;
    }

    // Must unlock the app if the session is locked.
    if (!isUnlocked) {
      return unlocking ? null : Routes.unlock;
    }

    if (isAuthRoute || settingPIN || unlocking) {
      return Routes.home;
    }
  }

  return null;
}
