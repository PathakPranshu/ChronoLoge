import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/messages.dart';
import '../../authentication/viewmodels/authentication_view_model.dart';
import '../../authentication/views/authentication_page.dart';
import '../../integrations/health/viewmodels/health_integration_view_model.dart';
import '../../places/views/saved_places_settings.dart';
import '../../security/views/app_lock_settings_card.dart';
import '../viewmodels/settings_view_model.dart';
import 'automatic_diary_settings.dart';
import 'notification_settings.dart';
import 'personalization_settings.dart';
import 'storage_settings.dart';

/// The Settings tab: the account, then one row per group of settings.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsViewModelProvider);
    final signedInUser = ref.watch(authenticatedUserProvider).value;
    final name = signedInUser?.displayName?.trim() ?? '';
    final email = signedInUser?.email?.trim() ?? '';
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // A phone held sideways has little height left for the header.
          final compact = constraints.maxHeight < 420;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact)
                const Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.xl,
                    AppSpacing.lg,
                    AppSpacing.xl,
                    AppSpacing.md,
                  ),
                  child: PageHeading('Settings'),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  compact ? AppSpacing.xs : 0,
                  AppSpacing.lg,
                  compact ? AppSpacing.xs : AppSpacing.md,
                ),
                child: _AccountHeader(
                  signedIn: signedInUser != null,
                  name: name,
                  email: email,
                  compact: compact,
                ),
              ),
              Expanded(
                child: settings.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, stackTrace) => RetryView(
                    onRetry: () => ref.invalidate(settingsViewModelProvider),
                  ),
                  data: (settings) => ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.xxl,
                    ),
                    children: [
                      const SectionHeading('Diary preferences'),
                      _SettingsNavRow(
                        title: 'Personalization',
                        detail: settings.isDarkMode
                            ? 'Dark theme'
                            : 'Light theme',
                        icon: Icons.tune_rounded,
                        page: const PersonalizationSettings(),
                      ),
                      _SettingsNavRow(
                        title: 'Automatic diary',
                        detail: settings.automaticTrackingEnabled
                            ? 'Tracking enabled'
                            : 'Tracking paused',
                        icon: Icons.auto_awesome_outlined,
                        page: const AutomaticDiarySettings(),
                      ),
                      const _SettingsNavRow(
                        title: 'Saved places',
                        detail: 'Home, work, school and your own places',
                        icon: Icons.bookmark_border_rounded,
                        page: SavedPlacesSettings(),
                      ),
                      _SettingsNavRow(
                        title: 'Notifications',
                        detail: settings.notificationsEnabled
                            ? 'Enabled'
                            : 'Off',
                        icon: Icons.notifications_outlined,
                        page: const NotificationSettings(),
                      ),
                      _SettingsNavRow(
                        title: 'Integrations',
                        detail: settings.healthIntegrationEnabled
                            ? 'Health enabled'
                            : 'Health',
                        icon: Icons.extension_outlined,
                        page: const _HealthSettings(),
                      ),
                      const SectionHeading('Privacy & data'),
                      const _SettingsNavRow(
                        title: 'Privacy & security',
                        detail: 'PIN and biometrics',
                        icon: Icons.security_rounded,
                        page: _SecuritySettings(),
                      ),
                      _SettingsNavRow(
                        title: 'Storage',
                        detail: settings.backupsEnabled
                            ? 'Cloud backups on · Trash · Diagnostics'
                            : 'Cloud backups off · Trash · Diagnostics',
                        icon: Icons.storage_outlined,
                        page: const StorageSettings(),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Opens the account page, where the name, email and password are changed.
class _AccountHeader extends StatelessWidget {
  const _AccountHeader({
    required this.signedIn,
    required this.name,
    required this.email,
    required this.compact,
  });

  final bool signedIn;
  final String name;
  final String email;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final identity = name.isNotEmpty ? name : email;
    final label = signedIn
        ? (identity.isEmpty ? 'Your account' : identity)
        : 'Sign in';
    final initials = identity
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part.characters.first.toUpperCase())
        .join();
    return Material(
      color: colors.primaryContainer,
      borderRadius: BorderRadius.circular(compact ? 16 : 24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const AuthenticationPage()),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: compact ? AppSpacing.sm : AppSpacing.lg,
          ),
          child: Row(
            children: [
              ExcludeSemantics(
                child: CircleAvatar(
                  radius: compact ? 17 : 23,
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                  child: initials.isEmpty
                      ? const Icon(Icons.person_outline_rounded)
                      : Text(
                          initials,
                          style: TextStyle(fontSize: compact ? 17 : 22),
                        ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (signedIn && name.isNotEmpty && email.isNotEmpty)
                      Text(
                        email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colors.onPrimaryContainer,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One row on the main Settings list; tapping it opens [page] full screen.
class _SettingsNavRow extends StatelessWidget {
  const _SettingsNavRow({
    required this.title,
    required this.detail,
    required this.icon,
    required this.page,
  });

  final String title;
  final String detail;
  final IconData icon;
  final Widget page;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          horizontalTitleGap: AppSpacing.md,
          leading: Container(
            width: AppSizes.iconBadge,
            height: AppSizes.iconBadge,
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Icon(icon, size: 19, color: colors.onSecondaryContainer),
          ),
          title: Text(title, style: theme.textTheme.titleMedium),
          subtitle: Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          // Each section watches the settings itself, so its page stays
          // current while it is open.
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AppPage(title: title, children: [page]),
            ),
          ),
        ),
      ),
    );
  }
}

class _HealthSettings extends ConsumerWidget {
  const _HealthSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled =
        ref.watch(settingsViewModelProvider).value?.healthIntegrationEnabled ??
        false;
    final health = ref.watch(healthIntegrationViewModelProvider);
    final status = health.value;

    return Card(
      child: SwitchListTile.adaptive(
        secondary: const Icon(Icons.favorite_outline_rounded),
        title: const Text('Health'),
        subtitle: Text(status?.message ?? 'Checking health connection...'),
        value: enabled,
        onChanged: health.isLoading || (status?.isBusy ?? false)
            ? null
            : ref.read(healthIntegrationViewModelProvider.notifier).setEnabled,
      ),
    );
  }
}

class _SecuritySettings extends ConsumerWidget {
  const _SecuritySettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authenticatedUserProvider).value;
    if (user == null) {
      return const Card(
        child: ListTile(title: Text('Sign in to manage the app lock')),
      );
    }
    return AppLockSettingsCard(userId: user.uid);
  }
}
