import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/routing/router_provider.dart';
import 'features/authentication/shared/providers/auth_provider.dart';
import 'core/routing/routes.dart';

class DemoWelcome extends ConsumerWidget {
  const DemoWelcome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorTheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final authState = ref.watch(authStateProvider);

    return Scaffold(
      backgroundColor: colorTheme.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.menu_book_outlined),
            tooltip: 'My Diary',
            onPressed: () => context.push(Routes.diary),
          ),
          IconButton(
            icon: const Icon(Icons.drafts_outlined),
            tooltip: 'Drafts',
            onPressed: () => context.push(Routes.drafts),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: () => context.push(Routes.settings),
          ),
          IconButton(
            icon: Icon(Icons.logout, color: colorTheme.error),
            tooltip: 'Sign Out',
            onPressed: () {
              ref.read(authRepositoryProvider).signOut();
              ref.read(sessionUnlockedProvider.notifier).lock();
            },
          ),
        ],
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0),
          child: authState.when(
            loading: () => const CircularProgressIndicator(),
            error: (error, stack) => Text("Error: $error"),
            data: (user) {
              if (user == null) {
                return const Text("Signing out...");
              }

              final displayName = user.displayName ?? "User";
              final email = user.email ?? "unknown email";

              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    "Welcome, $displayName to ChronoLoge",
                    style: textTheme.headlineSmall?.copyWith(
                      color: colorTheme.onSurface,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "logged in as $email",
                    style: textTheme.bodyLarge?.copyWith(
                      color: colorTheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24,),
                  GestureDetector(
                    onTap: () => context.push(Routes.moodSelector),
                    child: Text("Mood Selector", style: TextStyle(color: theme.colorScheme.secondary),),
                  )
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
