import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chronologe/core/database/account_storage.dart';
import 'package:chronologe/core/database/database_providers.dart';
import 'package:chronologe/core/database/diary_database.dart';
import 'package:chronologe/core/notifications/notification_service.dart';
import 'package:chronologe/core/services/background_location_service.dart';
import 'package:chronologe/features/authentication/viewmodels/authentication_view_model.dart';
import 'package:chronologe/features/navigation/views/app_shell.dart';
import 'package:chronologe/features/notifications/viewmodels/notification_view_model.dart';
import 'package:chronologe/features/settings/models/app_settings.dart';
import 'package:chronologe/features/settings/viewmodels/settings_view_model.dart';
import 'package:chronologe/features/today/viewmodels/today_view_model.dart';
import 'package:chronologe/features/tracking/viewmodels/background_tracking_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

const _userId = 'diary-owner';
const _visitDate = '2026-10-17';
const _itemId = 42;

void main() {
  testWidgets(
    'a pending tap saves a photo to the original visit on an earlier date',
    (tester) async {
      final notifications = _TestNotifications()
        ..tap(
          NotificationService.timelinePayload(_userId, _visitDate, _itemId),
        );
      addTearDown(notifications.close);
      final database = _TestDiaryDatabase();
      final folder = Directory.systemTemp.createTempSync(
        'chronologe-notification-',
      );
      addTearDown(() => folder.deleteSync(recursive: true));
      final sourceImage = File(path.join(folder.path, 'photo.png'))
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==',
          ),
        );
      FlutterSecureStorage.setMockInitialValues({});
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/image_picker'),
        (call) async => [sourceImage.path],
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => folder.path,
      );
      await tester.pumpWidget(_app(notifications, database));
      await tester.pumpAndSettle();

      expect(database.lookups, [(dateKey: _visitDate, itemId: _itemId)]);
      expect(find.text('13:00'), findsOneWidget);
      expect(find.text('17th October 2026'), findsOneWidget);
      expect(find.text('Visited the museum'), findsOneWidget);
      expect(find.byTooltip('Add images'), findsOneWidget);

      await tester.tap(find.byTooltip('Add images'));
      await tester.pump();
      await tester.enterText(
        find.byType(TextField).first,
        'Visited the museum with friends',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      // Let file I/O finish while pumping the widget's pending callbacks.
      for (var attempt = 0; database.saved == null && attempt < 50; attempt++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pumpAndSettle();

      expect(database.saved, (dateKey: _visitDate, itemId: _itemId));
      expect(database.savedText, 'Visited the museum with friends');
      final savedPhoto = File(database.savedMedia.single.location);
      expect(
        savedPhoto.parent.path,
        path.join(
          folder.path,
          'accounts',
          _userId,
          'diary_images',
          _visitDate,
          'snippets',
        ),
      );
      expect(
        ascii.decode(savedPhoto.readAsBytesSync().take(4).toList()),
        'CLM1',
      );
      expect(find.byTooltip('Close snippet'), findsNothing);
    },
  );

  testWidgets('a note that could not be saved stays open to try again', (
    tester,
  ) async {
    final notifications = _TestNotifications()
      ..tap(NotificationService.timelinePayload(_userId, _visitDate, _itemId));
    addTearDown(notifications.close);
    final database = _TestDiaryDatabase()..failSaving = true;
    await tester.pumpWidget(_app(notifications, database));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'A long story');
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save this note. Please try again.'),
      findsOneWidget,
    );
    expect(find.text('A long story'), findsOneWidget);

    database.failSaving = false;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(database.savedText, 'A long story');
    expect(find.byTooltip('Close snippet'), findsNothing);
  });

  testWidgets('Today says when the phone’s location is off', (tester) async {
    final notifications = _TestNotifications();
    addTearDown(notifications.close);
    await tester.pumpWidget(
      _app(
        notifications,
        _TestDiaryDatabase(),
        tracking: BackgroundTrackingStatus.locationServicesDisabled,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('location is off'), findsOneWidget);
    expect(find.textContaining('Allow all the time'), findsNothing);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.textContaining('location is off'), findsNothing);
  });

  testWidgets('closing a note asks first only when something would be lost', (
    tester,
  ) async {
    final notifications = _TestNotifications();
    addTearDown(notifications.close);
    await tester.pumpWidget(_app(notifications, _TestDiaryDatabase()));
    await tester.pumpAndSettle();
    final close = find.byTooltip('Close snippet');
    Future<void> openNote() async {
      notifications.tap(
        NotificationService.timelinePayload(_userId, _visitDate, _itemId),
      );
      await tester.pumpAndSettle();
    }

    await openNote();
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(close, findsNothing);

    await openNote();
    await tester.enterText(find.byType(TextField).first, 'A long story');
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.text('Discard this note?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('A long story'), findsOneWidget);

    await tester.binding.handlePopRoute(); // Android's Back button.
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(close, findsNothing);
  });

  testWidgets(
    'handles taps while open and skips unavailable or other-account entries',
    (tester) async {
      final notifications = _TestNotifications();
      addTearDown(notifications.close);
      final database = _TestDiaryDatabase();
      await tester.pumpWidget(_app(notifications, database));
      await tester.pumpAndSettle();

      notifications.tap(
        NotificationService.timelinePayload('other-user', _visitDate, _itemId),
      );
      await tester.pumpAndSettle();
      expect(database.lookups, isEmpty);

      notifications.tap(
        NotificationService.timelinePayload(_userId, _visitDate, 99),
      );
      await tester.pumpAndSettle();
      expect(find.text('This timeline entry is unavailable.'), findsOneWidget);
      expect(find.byTooltip('Close snippet'), findsNothing);

      notifications.tap(
        NotificationService.timelinePayload(_userId, _visitDate, _itemId),
      );
      await tester.pumpAndSettle();
      expect(find.text('13:00'), findsOneWidget);
      expect(find.byTooltip('Close snippet'), findsOneWidget);
    },
  );
}

Widget _app(
  NotificationService notifications,
  DiaryDatabase database, {
  BackgroundTrackingStatus tracking = BackgroundTrackingStatus.active,
}) {
  return ProviderScope(
    overrides: [
      notificationServiceProvider.overrideWithValue(notifications),
      diaryDatabaseProvider.overrideWithValue(database),
      // The app shell only appears for a signed-in account.
      accountProvider.overrideWithValue(const AccountStorage(_userId)),
      authenticatedUserProvider.overrideWith((ref) => Stream.value(null)),
      settingsViewModelProvider.overrideWith(_TestSettings.new),
      todayViewModelProvider.overrideWith(_TestToday.new),
      backgroundTrackingControllerProvider.overrideWith(
        () => _TestTracking(tracking),
      ),
    ],
    child: const MaterialApp(home: AppShell(userId: _userId)),
  );
}

class _TestNotifications extends Fake implements NotificationService {
  final _taps = StreamController<String>.broadcast();
  String? _pending;

  @override
  Stream<String> get payloads => _taps.stream;

  @override
  String? takePendingPayload() {
    final payload = _pending;
    _pending = null;
    return payload;
  }

  void tap(String payload) {
    _pending = payload;
    _taps.add(payload);
  }

  Future<void> close() => _taps.close();
}

class _TestDiaryDatabase extends Fake implements DiaryDatabase {
  final lookups = <({String dateKey, int? itemId})>[];
  ({String dateKey, int itemId})? saved;
  String? savedText;
  List<DiaryMediaInput> savedMedia = [];
  bool failSaving = false;

  @override
  Future<List<DiaryEntryMap>> getAllEntriesNewestFirst() async => [];

  @override
  Future<List<DiaryEntryMap>> getMonthData(int year, int month) async =>
      List.filled(DateTime(year, month + 1, 0).day, const {'entry': null});

  @override
  Future<List<String>> deleteExpiredTrash() async => [];

  @override
  Future<List<DiaryEntryMap>> getTimelineItems(
    String date, {
    int? itemId,
  }) async {
    lookups.add((dateKey: date, itemId: itemId));
    if (date != _visitDate || itemId != _itemId) return [];
    return [
      {
        'id': _itemId,
        'occurred_at': DateTime(2026, 10, 17, 13).toUtc().toIso8601String(),
        'text_data': 'Visited the museum',
        'location_label': 'The museum',
      },
    ];
  }

  @override
  Future<void> updateTimelineItem(
    int id, {
    required String date,
    required String text,
    required bool isAutomatic,
    required String mood,
    required List<DiaryMediaInput> media,
    DateTime? movedTo,
    int? locationSnapshotId,
  }) async {
    if (failSaving) throw StateError('The database is busy.');
    saved = (dateKey: date, itemId: id);
    savedText = text;
    savedMedia = media;
  }
}

class _TestTracking extends BackgroundTrackingController {
  _TestTracking([this.status = BackgroundTrackingStatus.active]);

  final BackgroundTrackingStatus status;

  @override
  Future<BackgroundTrackingStatus> build() async => status;

  @override
  Future<void> checkWeatherNow() async {}
}

class _TestSettings extends SettingsViewModel {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

class _TestToday extends TodayViewModel {
  @override
  Future<TodayState> build() async => const TodayState(
    dateKey: '2026-10-18',
    dateLabel: '18th October 2026',
    title: '',
    text: '',
    mood: '',
    imageLocations: [],
    voiceMemoLocations: [],
    timelineItems: [],
  );
}
