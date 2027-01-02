import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../notifications/viewmodels/notification_view_model.dart';
import '../app_lock_providers.dart';
import 'pin_setup_page.dart';
import 'unlock_page.dart';
import '../../../core/themes/app_tokens.dart';

/// Places PIN and biometric security between Firebase login and the diary UI.
///
/// Once the diary is open, locking covers it instead of closing it, so a note
/// being written is still there after unlocking. Each account gets its own
/// gate (see AuthenticationGate).
class AppSecurityGate extends ConsumerStatefulWidget {
  const AppSecurityGate({
    required this.userId,
    required this.child,
    required this.onSignOut,
    this.displayName,
    super.key,
  });

  final String userId;
  final String? displayName;
  final Widget child;
  final VoidCallback onSignOut;

  @override
  ConsumerState<AppSecurityGate> createState() => _AppSecurityGateState();
}

class _AppSecurityGateState extends ConsumerState<AppSecurityGate> {
  late Future<bool> _hasPin = _loadPin();
  late final AppLifecycleListener _lifecycle;
  bool _screenWasClosed = false;
  bool _opened = false;

  // The lock screen, and an empty page under it that catches Back.
  OverlayEntry? _lockScreen;
  Route<void>? _backStop;

  // On Android the app goes on tracking after its screen is closed (Back, or
  // swiped away), so opening it again is not a fresh start: lock it here, and
  // look up which notification opened it.
  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onDetach: () {
        _screenWasClosed = true;
        ref.read(appLockSessionProvider.notifier).lock();
      },
      onResume: () {
        if (!_screenWasClosed) return;
        _screenWasClosed = false;
        ref.read(notificationServiceProvider).readLaunchNotification();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _hideLockScreen();
    super.dispose();
  }

  Future<bool> _loadPin() {
    return ref.read(appLockServiceProvider).hasPin(widget.userId);
  }

  void _finishPinSetup() {
    // Unlocking rebuilds this gate, so setState is unnecessary here.
    _hasPin = Future<bool>.value(true);
    ref.read(appLockSessionProvider.notifier).unlock();
  }

  // An overlay entry stays above every page and dialog, also ones that open
  // or close while the app is locked.
  void _showLockScreen() {
    if (!_opened || _lockScreen != null) return;
    FocusManager.instance.primaryFocus?.unfocus(); // Hides the keyboard.
    final navigator = Navigator.of(context);
    navigator.push(
      _backStop = PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) SystemNavigator.pop(); // Leaves the app.
          },
          child: const SizedBox.shrink(),
        ),
      ),
    );
    navigator.overlay!.insert(
      _lockScreen = OverlayEntry(opaque: true, builder: (_) => _unlockPage()),
    );
  }

  void _hideLockScreen() {
    _lockScreen?.remove();
    _lockScreen = null;
    final backStop = _backStop;
    _backStop = null;
    if (backStop?.isActive ?? false) backStop!.navigator!.removeRoute(backStop);
  }

  Widget _unlockPage() => UnlockPage(
    userId: widget.userId,
    displayName: widget.displayName,
    onSignOut: widget.onSignOut,
    onUnlocked: ref.read(appLockSessionProvider.notifier).unlock,
  );

  @override
  Widget build(BuildContext context) {
    ref.listen(
      appLockSessionProvider,
      (_, unlocked) => unlocked ? _hideLockScreen() : _showLockScreen(),
    );
    if (ref.watch(appLockSessionProvider)) _opened = true;
    if (_opened) return widget.child;

    return FutureBuilder<bool>(
      future: _hasPin,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xxl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_reset_rounded, size: 48),
                      const SizedBox(height: AppSpacing.lg),
                      const Text(
                        'The app lock could not be opened on this device.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      FilledButton.icon(
                        onPressed: () => setState(() => _hasPin = _loadPin()),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Try again'),
                      ),
                      TextButton(
                        onPressed: widget.onSignOut,
                        child: const Text('Sign out'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Scaffold(
            body: SafeArea(child: Center(child: CircularProgressIndicator())),
          );
        }

        if (!snapshot.requireData) {
          return PinSetupPage(
            userId: widget.userId,
            onSignOut: widget.onSignOut,
            onComplete: _finishPinSetup,
          );
        }

        return _unlockPage();
      },
    );
  }
}
