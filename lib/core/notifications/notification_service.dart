import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

/// Handles local notifications for both Android and iOS.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  static const _dailyReminderId = 100;
  static const _newPlaceIdStart = 100000;
  static const _reminderChannel = AndroidNotificationChannel(
    'chronologe_reminders',
    'Diary reminders',
    description: 'Reminders to review and finish diary entries.',
    importance: Importance.defaultImportance,
  );
  static const _memoryChannel = AndroidNotificationChannel(
    'chronologe_memories',
    'Memory prompts',
    description: 'Prompts to capture memories at newly visited places.',
    importance: Importance.defaultImportance,
  );

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final StreamController<String> _payloadController =
      StreamController<String>.broadcast();
  Future<void>? _initialization;
  String? _pendingPayload;

  Stream<String> get payloads => _payloadController.stream;

  bool get _isSupported => Platform.isAndroid || Platform.isIOS;

  // Initializes the plugin without asking the user for permission.
  Future<void> initialize() {
    if (!_isSupported) return Future.value();
    return _initialization ??= _initializePlugin();
  }

  // Requests permission only after the user enables notifications.
  Future<bool> requestPermission() async {
    if (!_isSupported) return false;
    await initialize();
    if (Platform.isAndroid) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission() ??
          true;
    }
    return await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: true, sound: true) ??
        false;
  }

  // Schedules one repeating reminder at the user's chosen local time.
  Future<void> scheduleDailyReminder({
    required int hour,
    required int minute,
  }) async {
    if (!_isSupported) return;
    await initialize();
    await cancelDailyReminder();

    final now = tz.TZDateTime.now(tz.local);
    var firstReminder = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (!firstReminder.isAfter(now)) {
      firstReminder = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day + 1,
        hour,
        minute,
      );
    }

    await _plugin.zonedSchedule(
      _dailyReminderId,
      'Review your diary',
      'Want to add the finishing touches to today\'s entry?',
      firstReminder,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'chronologe_reminders',
          'Diary reminders',
          channelDescription: 'Reminders to review and finish diary entries.',
        ),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: 'today',
    );
  }

  // Tells the user when the completed day's draft has been saved.
  Future<void> showDiarySummaryReady(String userId, String dateKey) async {
    if (!_isSupported) return;
    await initialize();
    await _plugin.show(
      int.parse(dateKey.replaceAll('-', '')),
      'Your diary is ready',
      'Open your draft for $dateKey.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'chronologe_reminders',
          'Diary reminders',
          channelDescription: 'Reminders to review and finish diary entries.',
        ),
        iOS: DarwinNotificationDetails(),
      ),
      payload: 'summary/${Uri.encodeComponent(userId)}/$dateKey',
    );
  }

  static String? summaryDate(String payload, String userId) {
    final prefix = 'summary/${Uri.encodeComponent(userId)}/';
    if (!payload.startsWith(prefix)) return null;
    final date = payload.substring(prefix.length);
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ? date : null;
  }

  // Cancels the repeating diary reminder without touching other prompts.
  Future<void> cancelDailyReminder() async {
    if (!_isSupported) return;
    await initialize();
    await _plugin.cancel(_dailyReminderId);
  }

  // Asks for a photo of a stop; tapping it opens the stop's card.
  Future<void> showPhotoPrompt({
    required int visitId,
    required String? placeName,
    required String userId,
    required String dateKey,
    required int timelineItemId,
  }) async {
    if (!_isSupported) return;
    await initialize();
    final notificationId = _newPlaceIdStart + (visitId % 1000000);
    await _plugin.show(
      notificationId,
      'Capture this moment',
      'Add a photo from ${placeName ?? 'your visit'}?',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'chronologe_memories',
          'Memory prompts',
          channelDescription:
              'Prompts to capture memories at newly visited places.',
        ),
        iOS: DarwinNotificationDetails(),
      ),
      payload: timelinePayload(userId, dateKey, timelineItemId),
    );
  }

  static String timelinePayload(String userId, String dateKey, int itemId) =>
      'timeline/${Uri.encodeComponent(userId)}/$dateKey/$itemId';

  // Only the signed-in account that received the prompt can open its entry.
  static ({String dateKey, int itemId})? timelineTarget(
    String payload,
    String userId,
  ) {
    final parts = payload.split('/');
    if (parts.length != 4 ||
        parts[0] != 'timeline' ||
        parts[1] != Uri.encodeComponent(userId)) {
      return null;
    }
    final itemId = int.tryParse(parts[3]);
    if (itemId == null || itemId <= 0) return null;
    return (dateKey: parts[2], itemId: itemId);
  }

  // Returns a tap payload that arrived before the signed-in app was ready.
  String? takePendingPayload() {
    final payload = _pendingPayload;
    _pendingPayload = null;
    return payload;
  }

  Future<void> _initializePlugin() async {
    tz.initializeTimeZones();
    try {
      final timezone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(timezone.identifier));
    } catch (_) {
      // UTC is a safe fallback if a device reports an unknown time-zone name.
      tz.setLocalLocation(tz.UTC);
    }

    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: (response) {
        _receivePayload(response.payload);
      },
    );

    if (Platform.isAndroid) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.createNotificationChannel(_reminderChannel);
      await android?.createNotificationChannel(_memoryChannel);
    }

    await readLaunchNotification();
  }

  /// Reads the notification that opened the app, if one did.
  Future<void> readLaunchNotification() async {
    if (!_isSupported) return;
    final launchDetails = await _plugin.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp ?? false) {
      _receivePayload(launchDetails?.notificationResponse?.payload);
    }
  }

  void _receivePayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    _pendingPayload = payload;
    _payloadController.add(payload);
  }
}
