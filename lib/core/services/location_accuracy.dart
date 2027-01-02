import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:geolocator/geolocator.dart';

const _forceEmulatorGps = bool.fromEnvironment(
  'CHRONOLOGE_EMULATOR_HIGH_ACCURACY',
);
final _isAndroidEmulator = _detectAndroidEmulator();

/// Emulator pins are delivered through Android's GPS provider. Real phones
/// never use this, so a release build can be demoed on an emulator too.
Future<bool> get useEmulatorGps async =>
    Platform.isAndroid &&
    (_forceEmulatorGps || await _isAndroidEmulator);

Future<bool> _detectAndroidEmulator() async {
  try {
    final device = await DeviceInfoPlugin().androidInfo;
    return !device.isPhysicalDevice;
  } catch (_) {
    return false;
  }
}

Future<LocationSettings> locationFixSettings(
  LocationAccuracy accuracy,
  Duration timeLimit,
) async {
  if (await useEmulatorGps) {
    return AndroidSettings(
      accuracy: LocationAccuracy.high,
      forceLocationManager: true,
      timeLimit: timeLimit,
    );
  }
  return LocationSettings(accuracy: accuracy, timeLimit: timeLimit);
}
