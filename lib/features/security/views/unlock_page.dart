import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_lock_providers.dart';
import 'pin_widgets.dart';
import '../../../core/themes/app_tokens.dart';

/// Unlocks the signed-in user's diary with their PIN or device biometrics.
class UnlockPage extends ConsumerStatefulWidget {
  const UnlockPage({
    required this.userId,
    required this.onUnlocked,
    required this.onSignOut,
    this.displayName,
    super.key,
  });

  final String userId;
  final String? displayName;
  final VoidCallback onUnlocked;
  final VoidCallback onSignOut;

  @override
  ConsumerState<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends ConsumerState<UnlockPage> {
  String _input = '';
  bool _checking = false;
  bool _biometricsEnabled = false;
  bool _biometricPromptOpen = false;
  bool _prompted = false;
  late final AppLifecycleListener _lifecycle;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _promptBiometricsOnce);
    _loadBiometrics();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _loadBiometrics() async {
    final service = ref.read(appLockServiceProvider);
    final enabled =
        await service.isBiometricEnabled(widget.userId) &&
        await service.canUseBiometrics();
    if (!mounted) return;
    setState(() => _biometricsEnabled = enabled);
    _promptBiometricsOnce();
  }

  // Asks by itself once. The app often locks with the screen off, so this can
  // be when the user comes back.
  void _promptBiometricsOnce() {
    final state = WidgetsBinding.instance.lifecycleState;
    final visible = state == null || state == AppLifecycleState.resumed;
    if (!_biometricsEnabled || _prompted || !visible) return;
    _prompted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _useBiometrics());
  }

  Future<void> _useBiometrics() async {
    if (!_biometricsEnabled || _biometricPromptOpen) return;
    setState(() => _biometricPromptOpen = true);
    final unlocked = await ref
        .read(appLockServiceProvider)
        .authenticate('Unlock ChronoLoge to view your private diary.');
    if (!mounted) return;
    setState(() => _biometricPromptOpen = false);
    if (unlocked) widget.onUnlocked();
  }

  void _addDigit(int digit) {
    if (_checking || _input.length == 4) return;
    setState(() {
      _input += digit.toString();
      _error = null;
    });
    if (_input.length == 4) _verifyPin();
  }

  void _removeDigit() {
    if (_checking || _input.isEmpty) return;
    setState(() {
      _input = _input.substring(0, _input.length - 1);
      _error = null;
    });
  }

  Future<void> _verifyPin() async {
    setState(() => _checking = true);
    final matches = await ref
        .read(appLockServiceProvider)
        .verifyPin(widget.userId, _input);
    if (!mounted) return;
    if (matches) {
      widget.onUnlocked();
      return;
    }

    // Keep the wrong digits on screen for a moment, then start over.
    HapticFeedback.heavyImpact();
    setState(() {
      _checking = false;
      _error = 'Incorrect PIN';
    });
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (!mounted) return;
    setState(() => _input = '');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final firstName = widget.displayName?.trim().split(' ').first;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xxl,
              36,
              AppSpacing.xxl,
              AppSpacing.xxl,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                children: [
                  Icon(
                    Icons.lock_rounded,
                    size: 58,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    firstName == null || firstName.isEmpty
                        ? 'Unlock ChronoLoge'
                        : 'Welcome back, $firstName',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Enter your four-digit PIN',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxxl),
                  PinDots(filled: _input.length, hasError: _error != null),
                  SizedBox(
                    height: 48,
                    child: Center(
                      child: _checking
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _error ?? '',
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                    ),
                  ),
                  PinPad(
                    onDigit: _addDigit,
                    onBackspace: _removeDigit,
                    onBiometric: _biometricsEnabled ? _useBiometrics : null,
                  ),
                  const SizedBox(height: AppSpacing.xxl),
                  TextButton(
                    onPressed: widget.onSignOut,
                    child: const Text('Sign out and reset app lock'),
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
