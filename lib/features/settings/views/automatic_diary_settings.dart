import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/android_background_health_service.dart';
import '../../../core/services/background_location_service.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/messages.dart';
import '../../authentication/viewmodels/authentication_view_model.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';
import '../viewmodels/settings_view_model.dart';

/// Settings > Automatic diary: what is tracked and what is done with it.
class AutomaticDiarySettings extends ConsumerWidget {
  const AutomaticDiarySettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsViewModelProvider).value;
    final signedIn = ref.watch(authenticatedUserProvider).value != null;
    if (settings == null) return const SizedBox.shrink();
    final model = ref.read(settingsViewModelProvider.notifier);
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
            onChanged: (enabled) => tryOrShow(context, () async {
              final hasMotion = await model.setCyclingDetectionEnabled(enabled);
              if (!hasMotion && context.mounted) {
                showMessage(
                  context,
                  'Motion access is unavailable. Bike rides will be spotted '
                  'from GPS speed only.',
                );
              }
            }, 'Could not save the cycling setting.'),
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
            onChanged: model.setLandmarkRecognitionEnabled,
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
                : (enabled) => tryOrShow(
                    context,
                    () => model.setAutomaticSummariesEnabled(enabled),
                    'Could not save the summary setting.',
                  ),
          ),
        ),
        // Topics for the news snippet in AI summaries, automatic or manual.
        const _NewsInterestsCard(),
      ],
    );
  }
}

/// Topics for the short news snippet in AI summaries.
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
              'Gemini searches the web for these and ends AI summaries with a '
              'short news snippet. Broad topics work too.',
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _controller,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _add(),
              decoration: InputDecoration(
                hintText: 'e.g. cricket, good news, AI',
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

/// Location status, then Android's battery restriction state in its own card.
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
    final trackingEnabled =
        ref.watch(settingsViewModelProvider).value?.automaticTrackingEnabled ??
        true;
    final trackingStatus =
        ref.watch(backgroundTrackingControllerProvider).value ??
        BackgroundTrackingStatus.starting;
    final tracking = ref.read(backgroundTrackingControllerProvider.notifier);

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
                        onPressed: tracking.openSettings,
                        child: const Text('Open settings'),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      FilledButton.tonal(
                        onPressed: tracking.retry,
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
            const title = Text('Background battery access');
            return Card(
              child: health.needsAttention
                  ? ListTile(
                      leading: const Icon(Icons.battery_alert_outlined),
                      title: title,
                      subtitle: Text(
                        '${health.label}. Open app settings, choose Battery, '
                        'then select Unrestricted.',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap:
                          AndroidBackgroundHealthService.openAppBatterySettings,
                    )
                  : ListTile(
                      leading: const Icon(Icons.battery_saver_outlined),
                      title: title,
                      subtitle: Text(health.label),
                      trailing: const Icon(Icons.check_circle_outline_rounded),
                    ),
            );
          },
        ),
      ],
    );
  }
}
