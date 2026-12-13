import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/services/background_location_service.dart';
import '../../../core/services/android_background_health_service.dart';
import '../../../core/services/diagnostic_log_service.dart';
import '../../../core/services/sample_week_seeder.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../authentication/viewmodels/authentication_view_model.dart';
import '../../authentication/views/authentication_page.dart';
import '../../entries/viewmodels/entries_view_model.dart';
import '../../entries/viewmodels/trash_view_model.dart';
import '../../entries/views/trash_page.dart';
import '../../integrations/health/viewmodels/health_integration_view_model.dart';
import '../../notifications/viewmodels/notification_view_model.dart';
import '../../places/views/saved_places_settings.dart';
import '../../security/views/app_lock_settings_card.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';
import '../models/app_settings.dart';
import 'app_font_setting.dart';
import '../viewmodels/cloud_backup_view_model.dart';
import '../viewmodels/settings_view_model.dart';

/// Displays account, personalization, diary, and storage controls.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

const _accentColors = [
  0xffa2391a,
  0xffe05d38,
  0xffef8f00,
  0xffd2a900,
  0xff557a36,
  0xff008c72,
  0xff008a9a,
  0xff3567b7,
  0xff6558c5,
  0xff76548f,
  0xffb23a73,
  0xffbf4055,
];

class _SettingsPageState extends ConsumerState<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsViewModelProvider);
    final signedInUser = ref.watch(authenticatedUserProvider).value;
    final name = signedInUser?.displayName?.trim() ?? '';
    final email = signedInUser?.email?.trim() ?? '';
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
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
                  onOpen: _openAuthentication,
                ),
              ),
              Expanded(
                child: settings.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, stackTrace) => Center(
                    child: FilledButton.icon(
                      onPressed: () =>
                          ref.invalidate(settingsViewModelProvider),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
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
                        page: const _PersonalizationSettings(),
                      ),
                      _SettingsNavRow(
                        title: 'Automatic diary',
                        detail: settings.automaticTrackingEnabled
                            ? 'Tracking enabled'
                            : 'Tracking paused',
                        icon: Icons.auto_awesome_outlined,
                        page: const _AutomaticDiarySettings(),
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
                        page: const _NotificationsCard(),
                      ),
                      _SettingsNavRow(
                        title: 'Integrations',
                        detail: settings.healthIntegrationEnabled
                            ? 'Health enabled'
                            : 'Health',
                        icon: Icons.extension_outlined,
                        page: const _HealthIntegrationCard(),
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
                        page: const _StorageSettings(),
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

  void _openAuthentication() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => const AuthenticationPage()),
    );
  }
}

// Opens the account page, where the name, email and password are changed.
class _AccountHeader extends StatelessWidget {
  const _AccountHeader({
    required this.signedIn,
    required this.name,
    required this.email,
    required this.compact,
    required this.onOpen,
  });
  final bool signedIn, compact;
  final String name, email;
  final VoidCallback onOpen;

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
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpen,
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
          ),
        ],
      ),
    );
  }
}

class _PersonalizationCard extends ConsumerWidget {
  const _PersonalizationCard({
    required this.settings,
    required this.accentColors,
  });

  final AppSettings settings;
  final List<int> accentColors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settingsController = ref.read(settingsViewModelProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('Appearance', icon: Icons.palette_outlined),
        Card(
          child: SwitchListTile.adaptive(
            title: const Text('Dark theme'),
            subtitle: const Text('Switch between light and dark mode'),
            value: settings.isDarkMode,
            onChanged: settingsController.setDarkMode,
          ),
        ),
        Card(child: AppFontSetting(selected: settings.fontFamily)),
        Card(
          child: _TextSizeSetting(
            scale: settings.textScale,
            onChanged: settingsController.setTextScale,
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Accent color', style: theme.textTheme.bodyLarge),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (var index = 0; index < accentColors.length; index++)
                      _AccentColorBlock(
                        colorValue: accentColors[index],
                        colorNumber: index + 1,
                        isSelected:
                            settings.accentColorValue == accentColors[index],
                        onTap: () => settingsController.setAccentColor(
                          accentColors[index],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SectionHeading('Units & time', icon: Icons.straighten_outlined),
        Card(
          child: _UnitSettingRow<TemperatureUnit>(
            title: 'Temperature',
            segments: const [
              ButtonSegment(value: TemperatureUnit.celsius, label: Text('°C')),
              ButtonSegment(
                value: TemperatureUnit.fahrenheit,
                label: Text('°F'),
              ),
            ],
            selected: settings.temperatureUnit,
            onChanged: settingsController.setTemperatureUnit,
          ),
        ),
        Card(
          child: _UnitSettingRow<DistanceUnit>(
            title: 'Distance',
            segments: const [
              ButtonSegment(value: DistanceUnit.kilometers, label: Text('km')),
              ButtonSegment(value: DistanceUnit.miles, label: Text('mi')),
            ],
            selected: settings.distanceUnit,
            onChanged: settingsController.setDistanceUnit,
          ),
        ),
        Card(
          child: _UnitSettingRow<TimeFormat>(
            title: 'Time',
            segments: const [
              ButtonSegment(value: TimeFormat.hour24, label: Text('24hr')),
              ButtonSegment(value: TimeFormat.hour12, label: Text('12hr')),
            ],
            selected: settings.timeFormat,
            onChanged: settingsController.setTimeFormat,
          ),
        ),
      ],
    );
  }
}

/// A slider for the size of all text in the app, from 90% to 150%.
class _TextSizeSetting extends StatelessWidget {
  const _TextSizeSetting({required this.scale, required this.onChanged});

  final double scale;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = (scale * 100).round();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Text size', style: theme.textTheme.bodyLarge),
              ),
              Text('$percent%', style: theme.textTheme.bodyMedium),
            ],
          ),
          Row(
            children: [
              const Text('A', style: TextStyle(fontSize: 13)),
              Expanded(
                child: Slider(
                  value: scale.clamp(0.9, 1.5),
                  min: 0.9,
                  max: 1.5,
                  divisions: 6,
                  label: '$percent%',
                  semanticFormatterCallback: (value) =>
                      'Text size ${(value * 100).round()} percent',
                  onChanged: onChanged,
                ),
              ),
              const Text('A', style: TextStyle(fontSize: 22)),
            ],
          ),
          if (scale != 1.0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => onChanged(1.0),
                child: const Text('Reset to default'),
              ),
            ),
        ],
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
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: Semantics(
          button: true,
          child: InkWell(
            // Each section opens as a standard page; the section widgets
            // watch their own providers, so the page stays current.
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => AppPage(title: title, children: [page]),
              ),
            ),
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.md,
              ),
              child: Row(
                children: [
                  Container(
                    width: AppSizes.iconBadge,
                    height: AppSizes.iconBadge,
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Icon(
                      icon,
                      size: 19,
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium),
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonalizationSettings extends ConsumerWidget {
  const _PersonalizationSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsViewModelProvider).value;
    if (settings == null) return const SizedBox.shrink();
    return _PersonalizationCard(
      settings: settings,
      accentColors: _accentColors,
    );
  }
}

class _AutomaticDiarySettings extends ConsumerWidget {
  const _AutomaticDiarySettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsViewModelProvider).value;
    final signedIn = ref.watch(authenticatedUserProvider).value != null;
    if (settings == null) return const SizedBox.shrink();
    return Column(
      children: [
        const _BackgroundLocationCard(),
        Card(
          child: SwitchListTile.adaptive(
            secondary: const Icon(Icons.directions_bike_outlined),
            title: const Text('Detect cycling'),
            subtitle: const Text(
              'Label bike rides as Cycling, using your phone’s motion sensor '
              'to tell a bike from slow traffic. Walking, driving and flights '
              'are detected either way.',
            ),
            value: settings.cyclingDetectionEnabled,
            onChanged: (enabled) async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                if (!await ref
                        .read(settingsViewModelProvider.notifier)
                        .setCyclingDetectionEnabled(enabled) &&
                    messenger.mounted) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Motion access is unavailable. Bike rides will be '
                        'spotted from GPS speed only.',
                      ),
                    ),
                  );
                }
              } catch (_) {
                if (messenger.mounted) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Could not save the cycling setting.'),
                    ),
                  );
                }
              }
            },
          ),
        ),
        Card(
          child: SwitchListTile.adaptive(
            secondary: const Icon(Icons.place_outlined),
            title: const Text('Place names & photos'),
            subtitle: const Text(
              'Name the places you stop at, like shops, cafés, schools and '
              'landmarks, and spot flights and train journeys. Stop '
              'coordinates are shared with Google Maps to find them.',
            ),
            value: settings.landmarkRecognitionEnabled,
            onChanged: (enabled) => ref
                .read(settingsViewModelProvider.notifier)
                .setLandmarkRecognitionEnabled(enabled),
          ),
        ),
        Card(
          child: SwitchListTile.adaptive(
            secondary: const Icon(Icons.auto_awesome_outlined),
            title: const Text('Automatic AI summaries'),
            subtitle: const Text(
              'After midnight, send the completed day’s timeline to Gemini for a draft. '
              'News interests can add a short snippet with sources.',
            ),
            value: settings.automaticSummariesEnabled,
            onChanged: !signedIn
                ? null
                : (enabled) async {
                    try {
                      await ref
                          .read(settingsViewModelProvider.notifier)
                          .setAutomaticSummariesEnabled(enabled);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Could not save the summary setting.',
                            ),
                          ),
                        );
                      }
                    }
                  },
          ),
        ),
        // Topics for the news snippet in AI summaries, automatic or manual.
        const _NewsInterestsCard(),
      ],
    );
  }
}

class _NewsInterestsCard extends ConsumerStatefulWidget {
  const _NewsInterestsCard();

  @override
  ConsumerState<_NewsInterestsCard> createState() => _NewsInterestsCardState();
}

class _NewsInterestsCardState extends ConsumerState<_NewsInterestsCard> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final interest = _controller.text;
    if (interest.trim().isEmpty) return;
    await ref
        .read(settingsViewModelProvider.notifier)
        .addNewsInterest(interest);
    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final interests =
        ref.watch(settingsViewModelProvider).value?.newsInterests ?? const [];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'News interests',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'Topics for a short news snippet at the end of AI summaries.',
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _controller,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _add(),
              decoration: InputDecoration(
                hintText: 'e.g. technology, local sports',
                prefixIcon: const Icon(Icons.newspaper_outlined),
                suffixIcon: IconButton(
                  tooltip: 'Add interest',
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                ),
              ),
            ),
            if (interests.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final interest in interests)
                    InputChip(
                      label: Text(interest),
                      onDeleted: () => ref
                          .read(settingsViewModelProvider.notifier)
                          .removeNewsInterest(interest),
                    ),
                ],
              ),
            ],
          ],
        ),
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

/// Cloud backups, the trash and the diagnostic log together.
class _StorageSettings extends ConsumerWidget {
  const _StorageSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        const _CloudBackupCard(),
        Card(
          child: ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: const Text('Trash'),
            subtitle: const Text('Deleted entries are kept for 30 days'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              ref.invalidate(trashViewModelProvider);
              Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (context) => const TrashPage()),
              );
            },
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Diagnostics'),
            subtitle: const Text('Tracking logs and device checks'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => const AppPage(
                  title: 'Diagnostics',
                  children: [
                    _DemoModeCard(),
                    if (kDebugMode) _SampleWeekCard(),
                    _DiagnosticsCard(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// Location status, then Android's battery restriction state in its own card.
class _BackgroundLocationCard extends ConsumerStatefulWidget {
  const _BackgroundLocationCard();

  @override
  ConsumerState<_BackgroundLocationCard> createState() =>
      _BackgroundLocationCardState();
}

class _BackgroundLocationCardState
    extends ConsumerState<_BackgroundLocationCard>
    with WidgetsBindingObserver {
  late Future<AndroidBackgroundHealth> _backgroundHealth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _backgroundHealth = AndroidBackgroundHealthService.check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() {
        _backgroundHealth = AndroidBackgroundHealthService.check(
          writeLog: true,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final trackingEnabled = ref.watch(
      settingsViewModelProvider.select(
        (settings) => settings.value?.automaticTrackingEnabled ?? true,
      ),
    );
    final trackingStatus = ref.watch(
      backgroundTrackingControllerProvider.select(
        (status) => status.value ?? BackgroundTrackingStatus.starting,
      ),
    );

    return Column(
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                secondary: const Icon(Icons.my_location_outlined),
                title: const Text('Background location'),
                subtitle: Text(trackingStatus.label),
                value: trackingEnabled,
                onChanged: (value) => ref
                    .read(settingsViewModelProvider.notifier)
                    .setAutomaticTrackingEnabled(value),
              ),
              if (trackingEnabled &&
                  trackingStatus != BackgroundTrackingStatus.starting &&
                  (!trackingStatus.isRecording ||
                      trackingStatus.wantsAlwaysPermission))
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => ref
                            .read(backgroundTrackingControllerProvider.notifier)
                            .openSettings(),
                        child: const Text('Open settings'),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      FilledButton.tonal(
                        onPressed: () => ref
                            .read(backgroundTrackingControllerProvider.notifier)
                            .retry(),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        FutureBuilder<AndroidBackgroundHealth>(
          future: _backgroundHealth,
          builder: (context, snapshot) {
            final health = snapshot.data;
            if (health == null || !health.isSupported) {
              return const SizedBox.shrink();
            }
            return Card(
              child: ListTile(
                leading: Icon(
                  health.needsAttention
                      ? Icons.battery_alert_outlined
                      : Icons.battery_saver_outlined,
                ),
                title: const Text('Background battery access'),
                subtitle: Text(
                  health.needsAttention
                      ? '${health.label}. Open app settings, choose '
                            'Battery, then select Unrestricted.'
                      : health.label,
                ),
                trailing: health.needsAttention
                    ? const Icon(Icons.chevron_right_rounded)
                    : const Icon(Icons.check_circle_outline_rounded),
                onTap: health.needsAttention
                    ? AndroidBackgroundHealthService.openAppBatterySettings
                    : null,
              ),
            );
          },
        ),
      ],
    );
  }
}

// Keeps health-sync messages from rebuilding the whole Settings page.
class _HealthIntegrationCard extends ConsumerWidget {
  const _HealthIntegrationCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final healthEnabled = ref.watch(
      settingsViewModelProvider.select(
        (settings) => settings.value?.healthIntegrationEnabled ?? false,
      ),
    );
    final healthIntegration = ref.watch(healthIntegrationViewModelProvider);
    final healthStatus = healthIntegration.value;

    return Card(
      child: SwitchListTile.adaptive(
        secondary: const Icon(Icons.favorite_outline_rounded),
        title: const Text('Health'),
        subtitle: Text(
          healthStatus?.message ?? 'Checking health connection...',
        ),
        value: healthEnabled,
        onChanged:
            healthIntegration.isLoading || (healthStatus?.isBusy ?? false)
            ? null
            : (value) => ref
                  .read(healthIntegrationViewModelProvider.notifier)
                  .setEnabled(value),
      ),
    );
  }
}

// Displays notification controls without rebuilding the whole Settings page.
class _NotificationsCard extends ConsumerWidget {
  const _NotificationsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(
      settingsViewModelProvider.select((settings) {
        final value = settings.value ?? const AppSettings();
        return (
          enabled: value.notificationsEnabled,
          dailyEnabled: value.dailyReminderEnabled,
          hour: value.dailyReminderHour,
          minute: value.dailyReminderMinute,
          newPlacesEnabled: value.newPlacePromptsEnabled,
          timeFormat: value.timeFormat,
        );
      }),
    );
    final notificationState = ref.watch(notificationViewModelProvider);
    final status = notificationState.value;
    final reminderTime = TimeOfDay(
      hour: preferences.hour,
      minute: preferences.minute,
    );
    final timeLabel = MaterialLocalizations.of(context).formatTimeOfDay(
      reminderTime,
      alwaysUse24HourFormat: preferences.timeFormat == TimeFormat.hour24,
    );

    return Column(
      children: [
        Card(
          child: SwitchListTile.adaptive(
            secondary: const Icon(Icons.notifications_outlined),
            title: const Text('Allow notifications'),
            subtitle: Text(
              status?.message ?? 'Checking notification status...',
            ),
            value: preferences.enabled,
            onChanged: notificationState.isLoading || (status?.isBusy ?? false)
                ? null
                : (value) => ref
                      .read(notificationViewModelProvider.notifier)
                      .setNotificationsEnabled(value),
          ),
        ),
        if (preferences.enabled) ...[
          // One row: the switch turns the reminder on, the row sets its time.
          Card(
            child: ListTile(
              leading: const Icon(Icons.edit_calendar_outlined),
              title: const Text('Daily diary reminder'),
              subtitle: Text(
                preferences.dailyEnabled
                    ? 'Every day at $timeLabel · tap to change'
                    : 'Remind me to finish today\'s entry',
              ),
              trailing: Switch.adaptive(
                value: preferences.dailyEnabled,
                onChanged: (value) => ref
                    .read(notificationViewModelProvider.notifier)
                    .setDailyReminderEnabled(value),
              ),
              onTap: preferences.dailyEnabled
                  ? () => _pickReminderTime(context, ref, reminderTime)
                  : null,
            ),
          ),
          Card(
            child: SwitchListTile.adaptive(
              secondary: const Icon(Icons.add_a_photo_outlined),
              title: const Text('New place prompts'),
              subtitle: const Text(
                'Share new stop coordinates with Google Places to suggest photos at reviewed venues',
              ),
              value: preferences.newPlacesEnabled,
              onChanged: (value) => ref
                  .read(notificationViewModelProvider.notifier)
                  .setNewPlacePromptsEnabled(value),
            ),
          ),
        ],
      ],
    );
  }

  // Opens the platform time picker and reschedules the daily reminder.
  Future<void> _pickReminderTime(
    BuildContext context,
    WidgetRef ref,
    TimeOfDay currentTime,
  ) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: currentTime,
    );
    if (selected == null) return;
    await ref
        .read(notificationViewModelProvider.notifier)
        .setDailyReminderTime(selected.hour, selected.minute);
  }
}

// Shows the manual Firebase backup and restore controls.
class _CloudBackupCard extends ConsumerWidget {
  const _CloudBackupCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsViewModelProvider.select(
        (settings) => settings.value?.backupsEnabled ?? false,
      ),
    );
    final backupState = ref.watch(cloudBackupViewModelProvider);
    final backup = backupState.value;
    final isBusy = backupState.isLoading || (backup?.isBusy ?? false);
    // Turning backups on or off is a local setting: it only waits for an
    // upload or restore to finish, never for the cloud status to load.
    final isTransferring = backup?.isBusy ?? false;
    final lastBackup = backup?.lastBackup;

    return Card(
      child: Column(
        children: [
          SwitchListTile.adaptive(
            secondary: const Icon(Icons.cloud_outlined),
            title: const Text('Cloud backups'),
            subtitle: Text(
              backupState.isLoading
                  ? 'Checking cloud backup…'
                  : lastBackup == null
                  ? 'No cloud backup yet'
                  : 'Last backup: ${_formatBackupTime(context, lastBackup)}',
            ),
            value: enabled,
            onChanged: isTransferring
                ? null
                : (value) async {
                    try {
                      await ref
                          .read(settingsViewModelProvider.notifier)
                          .setBackupsEnabled(value);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Could not save the backup setting.'),
                          ),
                        );
                      }
                    }
                  },
          ),
          if (enabled) ...[
            if (isBusy)
              LinearProgressIndicator(
                value: backup?.progress == 0 ? null : backup?.progress,
              ),
            if (backup?.message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  0,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    backup!.message!,
                    style: TextStyle(
                      color: backup.status == CloudBackupStatus.error
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                0,
              ),
              child: Text(
                'Backups are private and linked to your signed-in account.',
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              // Both buttons take the height of the taller one.
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: isBusy ? null : () => _backUp(context, ref),
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: const Text('Backup now'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: isBusy || lastBackup == null
                            ? null
                            : () => _restore(context, ref),
                        icon: const Icon(Icons.cloud_download_outlined),
                        label: const Text('Restore'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatBackupTime(BuildContext context, DateTime dateTime) {
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatMediumDate(dateTime);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(dateTime),
    );
    return '$date, $time';
  }

  Future<void> _backUp(BuildContext context, WidgetRef ref) async {
    final success = await ref
        .read(cloudBackupViewModelProvider.notifier)
        .backUp();
    if (!context.mounted) return;
    final message = ref.read(cloudBackupViewModelProvider).value?.message;
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } else if (!success) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Cloud backup failed.')));
    }
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace local diary?'),
        content: const Text(
          'Restoring replaces the current local database with the latest '
          'cloud backup. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    await ref.read(cloudBackupViewModelProvider.notifier).restore();
    if (!context.mounted) return;
    final message = ref.read(cloudBackupViewModelProvider).value?.message;
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

// For demos with simulated location jumps: stops show up after 1 minute.
class _DemoModeCard extends ConsumerWidget {
  const _DemoModeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled =
        ref.watch(settingsViewModelProvider).value?.demoModeEnabled ?? false;
    return Card(
      child: SwitchListTile.adaptive(
        secondary: const Icon(Icons.slideshow_outlined),
        title: const Text('Demo mode'),
        subtitle: const Text(
          'Count a stop after 1 minute standing still instead of 5 '
          'minutes, so location jumps show up quickly. Turn it off for real '
          'use, or traffic lights will show up as visits.',
        ),
        value: enabled,
        onChanged: ref
            .read(settingsViewModelProvider.notifier)
            .setDemoModeEnabled,
      ),
    );
  }
}

// Debug builds only: fills the last seven days with sample Bangalore days,
// for demos and screenshots.
class _SampleWeekCard extends ConsumerStatefulWidget {
  const _SampleWeekCard();

  @override
  ConsumerState<_SampleWeekCard> createState() => _SampleWeekCardState();
}

class _SampleWeekCardState extends ConsumerState<_SampleWeekCard> {
  bool _adding = false;

  Future<void> _addWeek() async {
    setState(() => _adding = true);
    try {
      final result = await SampleWeekSeeder(
        ref.read(diaryDatabaseProvider),
        ref.read(trackingDatabaseProvider),
      ).addLastWeek();
      ref.invalidate(entriesViewModelProvider);
      final skipped = result.skipped.isEmpty
          ? ''
          : ' Skipped ${result.skipped.join(', ')}: they already have entries.';
      _show('Added ${result.added.length} sample days.$skipped');
    } catch (_) {
      _show('Could not add the sample week.');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.date_range_outlined),
        title: const Text('Add a sample week'),
        subtitle: const Text(
          'Fills the last 7 days with made-up Bangalore days: stops, '
          'drives, walks, weather and notes. Days that already have '
          'entries are skipped.',
        ),
        trailing: _adding
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : null,
        onTap: _adding ? null : _addWeek,
      ),
    );
  }
}

// Runs and exports the temporary background-collection diagnostic log.
class _DiagnosticsCard extends ConsumerStatefulWidget {
  const _DiagnosticsCard();

  @override
  ConsumerState<_DiagnosticsCard> createState() => _DiagnosticsCardState();
}

class _DiagnosticsCardState extends ConsumerState<_DiagnosticsCard> {
  late Future<DiagnosticLogInfo> _info = DiagnosticLogService.getInfo();
  bool _isBusy = false;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Temporary log for the foreground location service, movement '
              'changes, hourly backup worker, cached-location fallback, '
              'weather, and Android battery restrictions. It does not include '
              'exact coordinates, diary text, media paths, passwords, or '
              'encryption keys.',
            ),
            const SizedBox(height: AppSpacing.md),
            FutureBuilder<DiagnosticLogInfo>(
              future: _info,
              builder: (context, snapshot) {
                final info = snapshot.data;
                if (info == null) {
                  return const Text('Reading log details...');
                }
                final size = info.bytes < 1024
                    ? '${info.bytes} bytes'
                    : '${(info.bytes / 1024).toStringAsFixed(1)} KB';
                final updated = info.lastUpdated;
                final updatedText = updated == null
                    ? 'No entries yet'
                    : 'Last updated ${_formatDiagnosticTime(context, updated)}';
                return Text('$size • $updatedText');
              },
            ),
            if (_isBusy) ...[
              const SizedBox(height: AppSpacing.md),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _isBusy ? null : _runCheck,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Run check now'),
                ),
                OutlinedButton.icon(
                  onPressed: _isBusy ? null : _shareLog,
                  icon: const Icon(Icons.ios_share_outlined),
                  label: const Text('Share log'),
                ),
                TextButton.icon(
                  onPressed: _isBusy ? null : _clearLog,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Clear'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatDiagnosticTime(BuildContext context, DateTime dateTime) {
    return MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(dateTime.toLocal()));
  }

  Future<void> _runCheck() async {
    setState(() => _isBusy = true);
    try {
      final succeeded = await ref
          .read(backgroundTrackingControllerProvider.notifier)
          .runDiagnosticCheck();
      if (!mounted) return;
      final message = succeeded
          ? 'Test completed. Check Today, then share the log if needed.'
          : 'Test failed. Share the log to see where it stopped.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      await DiagnosticLogService.record(
        'diagnostics',
        'Manual test UI failed',
        error: error,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Test failed. Please share the log.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _info = DiagnosticLogService.getInfo();
        });
      }
    }
  }

  Future<void> _shareLog() async {
    setState(() => _isBusy = true);
    try {
      final logFile = await DiagnosticLogService.createShareCopy();
      if (!mounted) return;
      final renderBox = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(
        ShareParams(
          subject: 'ChronoLoge diagnostic log',
          text: 'Temporary background tracking diagnostic log.',
          files: [XFile(logFile.path, mimeType: 'text/plain')],
          fileNameOverrides: const ['chronologe-diagnostics.log'],
          sharePositionOrigin: renderBox == null
              ? null
              : renderBox.localToGlobal(Offset.zero) & renderBox.size,
        ),
      );
    } catch (error) {
      await DiagnosticLogService.record(
        'diagnostics',
        'Could not open the share sheet',
        error: error,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not share the diagnostic log.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _info = DiagnosticLogService.getInfo();
        });
      }
    }
  }

  Future<void> _clearLog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear diagnostic log?'),
        content: const Text(
          'Clear it before a fresh background test so the next log is easier '
          'to read.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isBusy = true);
    await DiagnosticLogService.clear();
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _info = DiagnosticLogService.getInfo();
    });
  }
}

// Reusable two-choice control used for temperature, distance, and time.
class _UnitSettingRow<T> extends StatelessWidget {
  const _UnitSettingRow({
    required this.title,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final List<ButtonSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(child: Text(title)),
          SegmentedButton<T>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: segments,
            selected: {selected},
            onSelectionChanged: (selection) => onChanged(selection.first),
          ),
        ],
      ),
    );
  }
}

// One selectable color square in the accent-color grid.
class _AccentColorBlock extends StatelessWidget {
  const _AccentColorBlock({
    required this.colorValue,
    required this.colorNumber,
    required this.isSelected,
    required this.onTap,
  });

  final int colorValue;
  final int colorNumber;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color(colorValue);
    final checkColor = color.computeLuminance() > 0.45
        ? Colors.black
        : Colors.white;

    return Semantics(
      label: 'Accent color $colorNumber',
      selected: isSelected,
      button: true,
      child: InkWell(
        onTap: onTap,
        customBorder: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected
                  ? Theme.of(context).colorScheme.onSurface
                  : Colors.transparent,
              width: 3,
            ),
          ),
          child: isSelected
              ? Icon(Icons.check_rounded, color: checkColor, size: 24)
              : null,
        ),
      ),
    );
  }
}
