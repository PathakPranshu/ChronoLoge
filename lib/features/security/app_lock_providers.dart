import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/app_lock_service.dart';

final appLockServiceProvider = Provider<AppLockService>((ref) {
  return AppLockService();
});

/// Tracks whether the current app session has passed the lock screen.
class AppLockSession extends Notifier<bool> {
  static const _phone = MethodChannel('chronologe/screen_lock');

  @override
  bool build() {
    // The phone says when its screen goes off or locks.
    _phone.setMethodCallHandler((_) async => lock());
    return false;
  }

  void unlock() => state = true;

  void lock() => state = false;
}

final appLockSessionProvider = NotifierProvider<AppLockSession, bool>(
  AppLockSession.new,
);
