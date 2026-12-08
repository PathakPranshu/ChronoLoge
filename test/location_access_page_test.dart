import 'package:chronologe/features/authentication/views/location_access_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

void main() {
  const channel = MethodChannel('flutter.baseflow.com/geolocator');

  testWidgets('enables tracking after the user grants background access', (
    tester,
  ) async {
    final calls = <String>[];
    final choices = <bool>[];
    var permission = LocationPermission.denied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return switch (call.method) {
        'checkPermission' => permission.index,
        'requestPermission' => LocationPermission.whileInUse.index,
        'openAppSettings' => true,
        _ => throw UnsupportedError(call.method),
      };
    });

    await tester.pumpWidget(_testApp(choices));
    expect(calls, isEmpty);
    await tester.tap(find.text('Enable location'));
    await tester.pumpAndSettle();
    expect(calls, ['checkPermission', 'requestPermission', 'openAppSettings']);
    expect(choices, isEmpty);

    permission = LocationPermission.always;
    await _returnFromSettings(tester);
    expect(choices, [true]);
  });

  testWidgets('foreground-only access keeps setup open and allows manual use', (
    tester,
  ) async {
    final choices = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      return switch (call.method) {
        'checkPermission' => LocationPermission.whileInUse.index,
        'openAppSettings' => true,
        _ => throw UnsupportedError(call.method),
      };
    });

    await tester.pumpWidget(_testApp(choices));
    await tester.tap(find.text('Enable location'));
    await tester.pumpAndSettle();
    await _returnFromSettings(tester);
    expect(choices, isEmpty);
    expect(find.textContaining('Background location is off.'), findsOneWidget);

    await tester.ensureVisible(find.text('Use manual diary'));
    await tester.tap(find.text('Use manual diary'));
    await tester.pumpAndSettle();
    expect(choices, [false]);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('choosing manual immediately never asks for permission', (
    tester,
  ) async {
    final calls = <String>[];
    final choices = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });

    await tester.pumpWidget(_testApp(choices));
    await tester.ensureVisible(find.text('Use manual diary'));
    await tester.tap(find.text('Use manual diary'));
    await tester.pumpAndSettle();
    expect(choices, [false]);
    expect(calls, isEmpty);
  });
}

Widget _testApp(List<bool> choices) {
  return MaterialApp(
    home: LocationAccessPage(
      onComplete: (enabled) async => choices.add(enabled),
    ),
  );
}

Future<void> _returnFromSettings(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
}
