import 'package:chronologe/core/notifications/notification_service.dart';
import 'package:chronologe/core/security/app_lock_service.dart';
import 'package:chronologe/features/notifications/viewmodels/notification_view_model.dart';
import 'package:chronologe/features/security/app_lock_providers.dart';
import 'package:chronologe/features/security/views/app_security_gate.dart';
import 'package:chronologe/features/security/views/unlock_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _LockService extends Fake implements AppLockService {
  @override
  Future<bool> hasPin(String userId) async => true;
  @override
  Future<bool> canUseBiometrics() async => false;
  @override
  Future<bool> isBiometricEnabled(String userId) async => false;
}

class _Notifications extends Fake implements NotificationService {
  int launchChecks = 0;
  @override
  Future<void> readLaunchNotification() async => launchChecks++;
}

void main() {
  testWidgets('closing the screen locks the app but leaving it does not', (
    tester,
  ) async {
    final notifications = _Notifications();
    final container = ProviderContainer(
      overrides: [
        appLockServiceProvider.overrideWithValue(_LockService()),
        notificationServiceProvider.overrideWithValue(notifications),
      ],
    );
    addTearDown(container.dispose);
    container.read(appLockSessionProvider.notifier).unlock();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: AppSecurityGate(
            userId: 'user-1',
            onSignOut: () {},
            child: const Text('Diary'),
          ),
        ),
      ),
    );
    Future<void> go(List<AppLifecycleState> states) async {
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    final back = [...away.reversed.skip(1), AppLifecycleState.resumed];

    await go([...away, ...back]); // Home button, then back to the app.
    expect(find.text('Diary'), findsOneWidget);
    expect(notifications.launchChecks, 0);

    await go([...away, AppLifecycleState.detached]); // Swiped away.
    await go([AppLifecycleState.resumed]);
    expect(find.text('Diary'), findsNothing);
    expect(notifications.launchChecks, 1);
  });

  group('locking', () {
    late ProviderContainer container;

    // A diary with a page open over it, where a note is being written.
    Future<NavigatorState> writeNote(WidgetTester tester) async {
      container = ProviderContainer(
        overrides: [appLockServiceProvider.overrideWithValue(_LockService())],
      );
      addTearDown(container.dispose);
      container.read(appLockSessionProvider.notifier).unlock();
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorKey: navigator,
            home: AppSecurityGate(
              userId: 'user-1',
              onSignOut: () {},
              child: const Text('Diary'),
            ),
          ),
        ),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: TextField()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Half a note');
      return navigator.currentState!;
    }

    // What Android and iOS send when the screen goes off.
    Future<void> turnScreenOff(WidgetTester tester) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'chronologe/screen_lock',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('locked'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    Future<void> unlock(WidgetTester tester) async {
      container.read(appLockSessionProvider.notifier).unlock();
      await tester.pumpAndSettle();
    }

    testWidgets('with the screen keeps a note that is being written', (
      tester,
    ) async {
      await writeNote(tester);
      await turnScreenOff(tester);
      expect(find.byType(UnlockPage), findsOneWidget);
      expect(find.text('Half a note'), findsNothing);

      await unlock(tester);
      expect(find.byType(UnlockPage), findsNothing);
      expect(find.text('Half a note'), findsOneWidget);

      // And again, now that the gate has been through it once.
      await turnScreenOff(tester);
      await unlock(tester);
      expect(find.text('Half a note'), findsOneWidget);
    });

    testWidgets('stays on top when pages open or close behind it', (
      tester,
    ) async {
      final navigator = await writeNote(tester);
      await turnScreenOff(tester);
      navigator.pop(); // E.g. an entry that finished saving.
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Opened later')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(UnlockPage), findsOneWidget);
      expect(find.text('Opened later'), findsNothing);

      await unlock(tester);
      expect(find.text('Opened later'), findsOneWidget);
    });

    testWidgets('Back leaves the app and nothing behind it closes', (
      tester,
    ) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          calls.add(call.method);
          return null;
        },
      );
      await writeNote(tester);
      await turnScreenOff(tester);
      calls.clear();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(calls, contains('SystemNavigator.pop'));

      await unlock(tester);
      expect(find.text('Half a note'), findsOneWidget);
    });
  });
}
