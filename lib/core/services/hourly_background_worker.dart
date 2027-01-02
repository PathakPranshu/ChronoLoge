import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../database/account_storage.dart';
import '../database/app_database.dart';
import '../database/database_owner.dart';
import '../database/diary_database.dart';
import '../database/settings_database.dart';
import '../database/tracking_database.dart';
import 'automatic_diary_summary_service.dart';
import 'background_location_service.dart';
import 'diagnostic_log_service.dart';
import 'place_namer.dart';

const hourlyTimelineTask = 'com.example.chronologe.hourlyTimeline';

// Handles an hourly checkpoint when the normal app process is not available.
@pragma('vm:entry-point')
void backgroundTaskDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    await DiagnosticLogService.record(
      'worker',
      'OS woke background callback for task=$task',
    );
    if (task != hourlyTimelineTask && task != Workmanager.iOSBackgroundTask) {
      await DiagnosticLogService.record(
        'worker',
        'Ignored an unrelated background task',
      );
      return true;
    }

    // Only the diary of the account that last used the app; none when signed
    // out. The worker owns this connection and can close it without stopping
    // the UI.
    final userId = await AccountStorage.activeUserId();
    if (userId == null) {
      await DiagnosticLogService.record('worker', 'Skipped: nobody signed in');
      return true;
    }
    // The open app tracks, names stops and catches up summaries itself, and
    // both having the diary open at once can hang them (see database_owner).
    claimDatabase(DatabaseOwner.worker);
    if (await isRunning(DatabaseOwner.app)) {
      releaseDatabase(DatabaseOwner.worker);
      await DiagnosticLogService.record('worker', 'Skipped: the app is open');
      await reportWorkerSkipped();
      return true;
    }
    final appDatabase = AppDatabase(
      AccountStorage(userId),
      singleInstance: false,
    );
    try {
      final diary = DiaryDatabase(appDatabase);
      final settings = SettingsDatabase(appDatabase);
      final tracking = TrackingDatabase(appDatabase);
      final service = BackgroundLocationService(tracking, diary, settings);
      final (succeeded, _) = await (
        service.runScheduledCheck(),
        AutomaticDiarySummaryService(
          diary,
          settings,
          PlaceNamer(tracking, settings),
        ).generatePendingDay(),
      ).wait;
      await DiagnosticLogService.record(
        'worker',
        'Background check finished; succeeded=$succeeded',
      );
      return succeeded;
    } catch (error) {
      await DiagnosticLogService.record(
        'worker',
        'Background check crashed before completion',
        error: error,
      );
      return false;
    } finally {
      await appDatabase.close();
      releaseDatabase(DatabaseOwner.worker);
      await DiagnosticLogService.record('worker', 'Background database closed');
    }
  });
}

// Connects the Dart callback to Android WorkManager and Apple BGTaskScheduler.
Future<void> initializeHourlyBackgroundWorker() async {
  await DiagnosticLogService.record('scheduler', 'Initializing Workmanager');
  try {
    await Workmanager().initialize(backgroundTaskDispatcher);
    await DiagnosticLogService.record(
      'scheduler',
      'Workmanager initialized successfully',
    );
  } catch (error) {
    await DiagnosticLogService.record(
      'scheduler',
      'Workmanager initialization failed',
      error: error,
    );
    rethrow;
  }
}

// Wakes regularly, but only collects when the last reading is an hour old.
Future<void> scheduleHourlyBackgroundWorker() async {
  await DiagnosticLogService.record(
    'scheduler',
    'Requesting hourly backup worker; primary collection=location stream',
  );
  try {
    await Workmanager().registerPeriodicTask(
      hourlyTimelineTask,
      hourlyTimelineTask,
      frequency: const Duration(hours: 1),
      initialDelay: const Duration(hours: 1),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      backoffPolicy: BackoffPolicy.linear,
      backoffPolicyDelay: const Duration(minutes: 10),
    );
    await DiagnosticLogService.record(
      'scheduler',
      'OS accepted periodic worker registration',
    );
  } catch (error) {
    await DiagnosticLogService.record(
      'scheduler',
      'Periodic worker registration failed',
      error: error,
    );
    rethrow;
  }
}

// Stops future hourly jobs when automatic tracking is disabled or signed out.
Future<void> cancelHourlyBackgroundWorker() async {
  await Workmanager().cancelByUniqueName(hourlyTimelineTask);
  await DiagnosticLogService.record('scheduler', 'Periodic worker cancelled');
}
