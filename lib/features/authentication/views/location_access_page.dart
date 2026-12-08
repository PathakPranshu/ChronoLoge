import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/themes/app_tokens.dart';

/// Explains background location before the user opens their diary.
class LocationAccessPage extends StatefulWidget {
  const LocationAccessPage({required this.onComplete, super.key});

  final Future<void> Function(bool enableTracking) onComplete;

  @override
  State<LocationAccessPage> createState() => _LocationAccessPageState();
}

class _LocationAccessPageState extends State<LocationAccessPage> {
  late final AppLifecycleListener _lifecycle;
  bool _busy = false;
  bool _waitingForSettings = false;
  bool _openedSettings = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    // Register before opening any system permission screen.
    _lifecycle = AppLifecycleListener(onResume: _checkAfterSettings);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _enableLocation() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      var permission = await Geolocator.checkPermission();
      if (!mounted) return;
      if (permission == LocationPermission.denied && !_openedSettings) {
        permission = await Geolocator.requestPermission();
      }
      if (!mounted) return;
      if (permission == LocationPermission.always) {
        await _saveChoice(true);
        return;
      }

      _waitingForSettings = true;
      if (!await Geolocator.openAppSettings()) {
        _waitingForSettings = false;
        _message = 'Could not open Settings. Use the steps above to open it.';
        return;
      }
      _openedSettings = true;
    } catch (_) {
      _waitingForSettings = false;
      _message = 'Could not request location access. Please try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkAfterSettings() async {
    if (!_waitingForSettings || !mounted) return;
    _waitingForSettings = false;
    setState(() => _busy = true);
    try {
      final permission = await Geolocator.checkPermission();
      if (!mounted) return;
      if (permission == LocationPermission.always) {
        await _saveChoice(true);
      } else {
        _message = 'Background location is off. You can try again or continue manually.';
      }
    } catch (_) {
      _message = 'Could not check location access. Please try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _continueManually() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    await _saveChoice(false);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _saveChoice(bool enableTracking) async {
    try {
      await widget.onComplete(enableTracking);
    } catch (_) {
      _message = 'Could not save your choice. Please try again.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final supportsLocation =
        !kIsWeb && (isAndroid || defaultTargetPlatform == TargetPlatform.iOS);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xxxl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.location_on_outlined,
                    color: theme.colorScheme.primary,
                    size: 54,
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'Enable automatic diary?',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  const Text(
                    'ChronoLoge uses background location to record places you visit and add local weather to your timeline, even when you’re not using the app.',
                    textAlign: TextAlign.center,
                  ),
                  if (supportsLocation) ...[
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      isAndroid
                          ? 'If prompted, allow location while using the app. Then in App info, choose Permissions → Location → Allow all the time.'
                          : 'If prompted, choose Allow While Using App. Then in ChronoLoge’s system settings, choose Location → Always.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  const Text(
                    'You can change this later under Settings → Automatic diary.',
                    textAlign: TextAlign.center,
                  ),
                  if (_message case final message?) ...[
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xxxl),
                  if (_busy) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: AppSpacing.lg),
                  ],
                  if (supportsLocation) ...[
                    FilledButton.icon(
                      onPressed: _busy ? null : _enableLocation,
                      icon: const Icon(Icons.settings_outlined),
                      label: Text(
                        _openedSettings
                            ? 'Open app settings'
                            : 'Enable location',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  OutlinedButton(
                    onPressed: _busy ? null : _continueManually,
                    child: const Text('Use manual diary'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
