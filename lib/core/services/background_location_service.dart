import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cloud_functions/cloud_functions.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

import '../database/database_constants.dart';
import '../database/diary_database.dart';
import '../database/settings_database.dart';
import '../database/tracking_database.dart';
import '../utils/display_helpers.dart';
import '../notifications/notification_service.dart';
import 'android_background_health_service.dart';
import 'diagnostic_log_service.dart';
import 'landmark_recognition_service.dart';
import 'location_accuracy.dart';
import 'open_meteo_weather_service.dart';
import 'reviewed_venue_service.dart';
import 'trip_motion_service.dart';
import 'trip_transport.dart';

enum BackgroundTrackingStatus {
  disabled,
  starting,
  active,
  // Recording, but Android can't restart tracking in the background because
  // location is allowed only while the app is in use.
  activeWhileInUse,
  // Recording only while the app is open: the background service failed.
  activeInAppOnly,
  unsupported,
  locationServicesDisabled,
  permissionDenied,
  backgroundPermissionNeeded,
  permissionDeniedForever,
  error,
}

extension BackgroundTrackingStatusLabel on BackgroundTrackingStatus {
  bool get isRecording => const {
    BackgroundTrackingStatus.active,
    BackgroundTrackingStatus.activeWhileInUse,
    BackgroundTrackingStatus.activeInAppOnly,
  }.contains(this);

  /// Tracking is missing or limited until the user picks Allow all the time.
  bool get wantsAlwaysPermission => const {
    BackgroundTrackingStatus.activeWhileInUse,
    BackgroundTrackingStatus.activeInAppOnly,
    BackgroundTrackingStatus.backgroundPermissionNeeded,
  }.contains(this);

  String get label => switch (this) {
    BackgroundTrackingStatus.disabled => 'Automatic tracking is off',
    BackgroundTrackingStatus.starting => 'Starting location tracking…',
    BackgroundTrackingStatus.active => 'Tracking location in the background',
    BackgroundTrackingStatus.activeWhileInUse =>
      'Recording. Choose Allow all the time so it can recover after restarts',
    BackgroundTrackingStatus.activeInAppOnly =>
      'Recording only while ChronoLoge is open',
    BackgroundTrackingStatus.unsupported =>
      'Background tracking is unavailable on this device',
    BackgroundTrackingStatus.locationServicesDisabled =>
      'Turn on device location services',
    BackgroundTrackingStatus.permissionDenied =>
      'Location permission is required',
    BackgroundTrackingStatus.backgroundPermissionNeeded =>
      'Choose Allow all the time for background tracking',
    BackgroundTrackingStatus.permissionDeniedForever =>
      'Allow location access in system settings',
    BackgroundTrackingStatus.error => 'Location tracking needs attention',
  };
}

// How the live tracker is receiving locations.
enum _TrackerMode {
  // Foreground service with "Allow all the time".
  background,
  // Foreground service with "while using": runs on after the user leaves the
  // app, but nothing can restart it from the background.
  whileInUse,
  // Plain stream, only while the app is open: the service could not start.
  inAppOnly,
}

/// Turns a stream of raw phone locations into useful diary events.
///
/// The main steps are: save a point, detect a stay, create a visit or trip,
/// check weather, and finally add an automatic timeline item.
class BackgroundLocationService {
  BackgroundLocationService(
    this._trackingDatabase,
    this._diaryDatabase,
    this._settingsDatabase, [
    this._weatherService = const OpenMeteoWeatherService(),
    NotificationService? notificationService,
  ]) : _notificationService =
           notificationService ?? NotificationService.instance;

  static const _stayRadiusMetres = 120.0;
  static const _departureRadiusMetres = 220.0;
  static const _maximumUsefulAccuracyMetres = 180.0;
  static const _minimumStayDuration = Duration(minutes: 5);
  static const _defaultWeatherRefresh = Duration(hours: 1);
  static const _weatherRetryDelay = Duration(minutes: 10);
  static const _weatherLocationChangeMetres = 1000.0;
  static const _weatherFallbackMaximumAge = Duration(hours: 24);
  static const _weatherFallbackMaximumAccuracyMetres = 2000.0;
  static const _locationHeartbeatInterval = Duration(minutes: 30);
  static const _defaultRetentionDays = 14;
  static const _dailyBaselineEvent = 'day_baseline';

  final TrackingDatabase _trackingDatabase;
  final DiaryDatabase _diaryDatabase;
  final SettingsDatabase _settingsDatabase;
  final OpenMeteoWeatherService _weatherService;
  final NotificationService _notificationService;
  final _reviewedVenueService = const ReviewedVenueService();
  final _tripMotion = const TripMotionService();

  StreamSubscription<Position>? _positionSubscription;
  _TrackerMode _mode = _TrackerMode.background;
  StreamSubscription<ServiceStatus>? _serviceStatusSubscription;
  Timer? _candidateTimer;
  Timer? _weatherTimer;
  Future<void> _processing = Future.value();
  Future<BackgroundTrackingStatus>? _starting;
  TrackingRow? _activeVisit;
  TrackingRow? _activeTrip;
  TrackingRow? _lastWeather;
  _LocationPoint? _lastPoint;
  _StayCandidate? _candidate;
  int? _lastNeighbourhoodRefinement;
  int? _nearbySnapshotId;
  DateTime? _retryNearbyAt;
  int _outsideVisitSamples = 0;
  // The first reading outside the active visit, and the weather at that
  // moment. A departure is confirmed one reading later but happened here.
  ({_LocationPoint point, int? weatherId})? _departureStart;
  DateTime? _lastCleanupAt;
  DateTime? _lastWeatherFailureAt;
  DateTime? _lastLocationHeartbeatAt;
  String? _lastActivity;
  Duration _weatherRefresh = _defaultWeatherRefresh;
  int _retentionDays = _defaultRetentionDays;

  BackgroundTrackingStatus currentStatus = BackgroundTrackingStatus.disabled;
  void Function(BackgroundTrackingStatus status)? onStatusChanged;
  void Function()? onTimelineChanged;

  // Starts continuous location updates after checking services and permission.
  //
  // Only user actions pass [requestPermission]. A permission prompt pauses and
  // resumes the app, and the resume handler calls start() again, so prompting
  // from automatic starts loops forever when the user hasn't chosen "Allow all
  // the time" (Android 11+ closes that prompt instantly).
  //
  // Callers that arrive while a start is in progress share its result, because
  // Android cancels a second concurrent permission request and reports it as
  // denied.
  Future<BackgroundTrackingStatus> start({
    bool requestPermission = false,
  }) async {
    final pending = _starting;
    if (pending != null) {
      final status = await pending;
      if (!requestPermission || !_isPermissionProblem(status)) return status;
    }
    return _starting ??= _start(requestPermission: requestPermission)
        .whenComplete(() => _starting = null);
  }

  static bool _isPermissionProblem(BackgroundTrackingStatus status) =>
      status == BackgroundTrackingStatus.permissionDenied ||
      status == BackgroundTrackingStatus.backgroundPermissionNeeded;

  Future<BackgroundTrackingStatus> _start({
    required bool requestPermission,
  }) async {
    await DiagnosticLogService.record(
      'tracking',
      'Foreground tracker start requested',
    );
    if (_positionSubscription != null) {
      // Picks up a permission change made in system settings since the start.
      if (_mode != _TrackerMode.inAppOnly) {
        final permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.always) {
          _mode = _TrackerMode.background;
        } else if (permission == LocationPermission.whileInUse) {
          _mode = _TrackerMode.whileInUse;
        }
      }
      await syncTripMotion();
      await DiagnosticLogService.record(
        'tracking',
        'Tracker was already active; mode=${_mode.name}',
      );
      return _emit(_activeStatus);
    }
    if (!Platform.isAndroid && !Platform.isIOS) {
      await DiagnosticLogService.record('tracking', 'Unsupported platform');
      return _emit(BackgroundTrackingStatus.unsupported);
    }

    _emit(BackgroundTrackingStatus.starting);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        await DiagnosticLogService.record(
          'tracking',
          'Start blocked because device location services are off',
        );
        return _emit(BackgroundTrackingStatus.locationServicesDisabled);
      }

      var permission = await Geolocator.checkPermission();
      await DiagnosticLogService.record(
        'tracking',
        'Initial location permission=$permission',
      );
      if (requestPermission && permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        await DiagnosticLogService.record(
          'tracking',
          'Permission after request=$permission',
        );
      }
      if (permission == LocationPermission.denied) {
        return _emit(BackgroundTrackingStatus.permissionDenied);
      }
      if (permission == LocationPermission.deniedForever) {
        return _emit(BackgroundTrackingStatus.permissionDeniedForever);
      }
      if (requestPermission && permission == LocationPermission.whileInUse) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.unableToDetermine) {
        return _emit(BackgroundTrackingStatus.permissionDenied);
      }
      // "While using" still records: the foreground service started now, while
      // the app is open, keeps receiving locations after the user leaves it.
      _mode = permission == LocationPermission.always
          ? _TrackerMode.background
          : _TrackerMode.whileInUse;

      await _loadConfiguration();
      await _restoreState();
      await _cleanOldSamples(DateTime.now().toUtc());

      if (Platform.isAndroid) {
        await AndroidBackgroundHealthService.check(writeLog: true);
      }

      final emulatorGps = await useEmulatorGps;
      try {
        _openPositionStream(emulatorGps);
      } catch (error) {
        // Android can refuse to start a location foreground service; a plain
        // stream still records while the app is open.
        await DiagnosticLogService.record(
          'tracking',
          'Foreground service could not start; using in-app stream',
          error: error,
        );
        _mode = _TrackerMode.inAppOnly;
        _openPositionStream(emulatorGps);
      }
      _serviceStatusSubscription = Geolocator.getServiceStatusStream().listen(
        (status) => _emit(
          status == ServiceStatus.enabled
              ? _activeStatus
              : BackgroundTrackingStatus.locationServicesDisabled,
        ),
      );
      await syncTripMotion();
      unawaited(checkWeatherNow());
      final locationSettings = _locationSettings(emulatorGps);
      await DiagnosticLogService.record(
        'tracking',
        Platform.isAndroid
            ? 'Movement-driven location stream started; mode=${_mode.name}, '
                  'accuracy=${locationSettings.accuracy.name}, '
                  'provider=${emulatorGps ? 'emulator GPS' : 'fused'}, '
                  'distanceFilter=${locationSettings.distanceFilter}m'
            : 'Adaptive iOS location stream started; mode=${_mode.name}, '
                  'distanceFilter=75m, automaticPause=true',
      );
      return _emit(_activeStatus);
    } catch (error) {
      await DiagnosticLogService.record(
        'tracking',
        'Foreground tracker failed to start',
        error: error,
      );
      await stop();
      return _emit(BackgroundTrackingStatus.error);
    }
  }

  // Stops location collection while leaving persisted visit state recoverable.
  Future<void> stop() async {
    await DiagnosticLogService.record(
      'tracking',
      'Stopping foreground tracker',
    );
    _candidateTimer?.cancel();
    _candidateTimer = null;
    _weatherTimer?.cancel();
    _weatherTimer = null;
    _candidate = null;
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    await _serviceStatusSubscription?.cancel();
    _serviceStatusSubscription = null;
    await _tripMotion.setCollecting(false);
    _emit(BackgroundTrackingStatus.disabled);
  }

  BackgroundTrackingStatus get _activeStatus => switch (_mode) {
    _TrackerMode.background => BackgroundTrackingStatus.active,
    _TrackerMode.whileInUse => BackgroundTrackingStatus.activeWhileInUse,
    _TrackerMode.inAppOnly => BackgroundTrackingStatus.activeInAppOnly,
  };

  // Listens for movement using the settings that fit the current mode.
  void _openPositionStream(bool emulatorGps) {
    _positionSubscription =
        Geolocator.getPositionStream(
          locationSettings: _locationSettings(emulatorGps),
        ).listen(
          _queuePosition,
          onError: (Object error) =>
              unawaited(_handleStreamError(error, emulatorGps)),
          cancelOnError: false,
        );
  }

  // If the foreground-service stream fails, even with "Allow all the time",
  // falls back to a plain stream that records while the app is open.
  Future<void> _handleStreamError(Object error, bool emulatorGps) async {
    await DiagnosticLogService.record(
      'tracking',
      'Location stream reported an error; mode=${_mode.name}',
      error: error,
    );
    if (error is LocationServiceDisabledException) {
      _emit(BackgroundTrackingStatus.locationServicesDisabled);
      return;
    }
    if (_mode == _TrackerMode.inAppOnly || _positionSubscription == null) {
      _emit(BackgroundTrackingStatus.error);
      return;
    }
    await _positionSubscription?.cancel();
    _mode = _TrackerMode.inAppOnly;
    try {
      _openPositionStream(emulatorGps);
      await DiagnosticLogService.record(
        'tracking',
        'Switched to the in-app location stream',
      );
      _emit(_activeStatus);
    } catch (fallbackError) {
      _positionSubscription = null;
      await DiagnosticLogService.record(
        'tracking',
        'In-app location stream could not start either',
        error: fallbackError,
      );
      _emit(BackgroundTrackingStatus.error);
    }
  }

  Future<DateTime?> _tripMotionEnabledAt() async => DateTime.tryParse(
    await _settingsDatabase.getSetting(DiarySettingsKeys.tripMotionStart) ?? '',
  );

  // Applies the motion setting without restarting the location stream.
  Future<void> syncTripMotion() async {
    if (!Platform.isAndroid) return;
    final enabledAt = await _tripMotionEnabledAt();
    await _tripMotion.setCollecting(
      _positionSubscription != null && enabledAt != null,
    );
  }

  // Checks weather now and keeps it serialized with incoming location work.
  Future<void> checkWeatherNow() {
    if (_positionSubscription == null) {
      return DiagnosticLogService.record(
        'weather',
        'Foreground weather check skipped because tracker is not active',
      );
    }
    unawaited(
      DiagnosticLogService.record('weather', 'Foreground weather check queued'),
    );
    _processing = _processing
        .then((_) async {
          await _refreshWeatherAtCurrentLocation();
        })
        .catchError((Object error, StackTrace _) {
          _lastWeatherFailureAt = DateTime.now().toUtc();
          unawaited(
            DiagnosticLogService.record(
              'weather',
              'Foreground weather check failed',
              error: error,
            ),
          );
        });
    return _processing.whenComplete(_scheduleNextWeatherCheck);
  }

  // Performs one self-contained check from an OS background worker.
  Future<bool> runScheduledCheck({bool ignoreHourlyLimit = false}) async {
    await DiagnosticLogService.record(
      'weather',
      'Scheduled check started; manualTest=$ignoreHourlyLimit',
    );
    if (!Platform.isAndroid && !Platform.isIOS) {
      await DiagnosticLogService.record(
        'weather',
        'Skipped on unsupported platform',
      );
      return true;
    }
    final trackingSetting = await _settingsDatabase.getSetting(
      DiarySettingsKeys.automaticTracking,
    );
    if (trackingSetting == 'false') {
      await DiagnosticLogService.record(
        'weather',
        'Skipped because automatic tracking setting is off',
      );
      return true;
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      await DiagnosticLogService.record(
        'weather',
        'Failed because device location services are off',
      );
      return false;
    }
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      await DiagnosticLogService.record(
        'weather',
        'Skipped because location permission=$permission',
      );
      return true;
    }
    if (permission == LocationPermission.whileInUse) {
      // A fresh fix works while the tracker's service runs; otherwise the
      // check falls back to the newest cached location.
      await DiagnosticLogService.record(
        'weather',
        'Running with while-in-use permission; may use a cached location',
      );
    }

    try {
      await _loadConfiguration();
      await _restoreState();
      final dateKey = formatDateKey(DateTime.now());
      final hasBaseline = await _diaryDatabase.hasTimelineEvent(
        dateKey,
        _dailyBaselineEvent,
      );
      final lastReadingAt = DateTime.tryParse(
        _lastWeather?[WeatherSnapshotsTable.retrievedAt] as String? ?? '',
      );
      if (!ignoreHourlyLimit &&
          hasBaseline &&
          lastReadingAt != null &&
          DateTime.now().toUtc().difference(lastReadingAt).abs() <
              _weatherRefresh) {
        final ageMinutes = DateTime.now()
            .toUtc()
            .difference(lastReadingAt)
            .abs()
            .inMinutes;
        await DiagnosticLogService.record(
          'weather',
          'Skipped because last reading is only ${ageMinutes}m old',
        );
        return true;
      }
      return await _refreshWeatherAtCurrentLocation(force: ignoreHourlyLimit);
    } catch (error) {
      await DiagnosticLogService.record(
        'weather',
        'Scheduled check failed',
        error: error,
      );
      return false;
    }
  }

  // Opens the operating-system page where location access can be corrected.
  Future<void> openRelevantSettings() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      await Geolocator.openLocationSettings();
      return;
    }
    await Geolocator.openAppSettings();
  }

  LocationSettings _locationSettings(bool emulatorGps) {
    final inAppOnly = _mode == _TrackerMode.inAppOnly;
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: emulatorGps ? LocationAccuracy.high : LocationAccuracy.medium,
        forceLocationManager: emulatorGps,
        distanceFilter: emulatorGps ? 0 : 75,
        intervalDuration: emulatorGps
            ? const Duration(seconds: 5)
            : const Duration(minutes: 2),
        foregroundNotificationConfig: inAppOnly
            ? null
            : const ForegroundNotificationConfig(
                notificationTitle: 'ChronoLoge is remembering your day',
                notificationText:
                    'Location is used privately to build your automatic diary.',
                notificationChannelName: 'Automatic diary location',
                setOngoing: true,
                enableWakeLock: true,
              ),
      );
    }
    return AppleSettings(
      accuracy: LocationAccuracy.medium,
      distanceFilter: 75,
      activityType: ActivityType.other,
      pauseLocationUpdatesAutomatically: true,
      showBackgroundLocationIndicator: !inAppOnly,
      allowBackgroundLocationUpdates: !inAppOnly,
    );
  }

  Future<void> _loadConfiguration() async {
    final values = await Future.wait([
      _settingsDatabase.getSetting('location_retention_days'),
      _settingsDatabase.getSetting('weather_refresh_minutes'),
    ]);
    _retentionDays = int.tryParse(values[0] ?? '') ?? _defaultRetentionDays;
    final weatherMinutes = int.tryParse(values[1] ?? '') ?? 60;
    // Never let an old setting make automatic collection less than hourly.
    _weatherRefresh = Duration(minutes: weatherMinutes.clamp(15, 60));
    await DiagnosticLogService.record(
      'tracking',
      'Configuration loaded; weather interval=${_weatherRefresh.inMinutes}m',
    );
  }

  Future<void> _restoreState() async {
    _activeVisit = await _trackingDatabase.getActiveVisit();
    final savedTrip = await _trackingDatabase.getActiveTrip();
    _activeTrip = savedTrip == null ? null : Map.of(savedTrip);
    _lastWeather = await _trackingDatabase.getLatestWeatherSnapshot();

    final recentSamples = await _trackingDatabase.getLocationSamples(
      from: DateTime.now().toUtc().subtract(const Duration(hours: 6)),
      to: DateTime.now().toUtc(),
    );
    if (recentSamples.isNotEmpty) {
      final sample = recentSamples.last;
      _lastPoint = _LocationPoint(
        latitude: (sample[LocationSamplesTable.latitude]! as num).toDouble(),
        longitude: (sample[LocationSamplesTable.longitude]! as num).toDouble(),
        recordedAt: DateTime.parse(
          sample[LocationSamplesTable.recordedAt]! as String,
        ),
      );
    }
  }

  void _queuePosition(Position position) {
    _processing = _processing
        .then((_) => _processPosition(position))
        .catchError((Object error, StackTrace _) {
          unawaited(
            DiagnosticLogService.record(
              'tracking',
              'Processing a streamed location failed',
              error: error,
            ),
          );
          _emit(BackgroundTrackingStatus.error);
        });
  }

  Future<void> _processPosition(Position position) async {
    final recordedAt = position.timestamp.toUtc();
    final point = _LocationPoint(
      latitude: position.latitude,
      longitude: position.longitude,
      recordedAt: recordedAt,
    );
    final activity = _activityForSpeed(position.speed);
    final previousPoint = _lastPoint;
    final distanceFromPrevious = previousPoint == null
        ? 0.0
        : Geolocator.distanceBetween(
            previousPoint.latitude,
            previousPoint.longitude,
            point.latitude,
            point.longitude,
          );
    final gapMinutes = previousPoint == null
        ? null
        : recordedAt.difference(previousPoint.recordedAt).abs().inMinutes;
    final activityChanged = _lastActivity != activity;
    final heartbeatIsDue =
        _lastLocationHeartbeatAt == null ||
        recordedAt.difference(_lastLocationHeartbeatAt!).abs() >=
            _locationHeartbeatInterval;
    if (activityChanged ||
        heartbeatIsDue ||
        distanceFromPrevious >= _departureRadiusMetres) {
      final accuracy = position.accuracy.isFinite
          ? '${position.accuracy.round()}m'
          : 'unknown';
      await DiagnosticLogService.record(
        'tracking',
        'Location stream fix; activity=$activity, accuracy=$accuracy, '
            'distanceFromPrevious=${distanceFromPrevious.round()}m, '
            'previousGap=${gapMinutes ?? 0}m',
      );
      _lastActivity = activity;
      _lastLocationHeartbeatAt = recordedAt;
    }
    await _trackingDatabase.addLocationSample(
      recordedAt: recordedAt,
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMetres: position.accuracy,
      speedMetresSecond:
          position.speed.isFinite &&
              position.speed >= 0 &&
              (!position.hasSpeedAccuracy || position.speedAccuracy <= 2)
          ? position.speed
          : 0,
      activity: activity,
      activityConfidence: _activityConfidence(position.accuracy),
    );
    await _cleanOldSamples(recordedAt);

    if (position.accuracy > _maximumUsefulAccuracyMetres) {
      _lastPoint = point;
      return;
    }

    await _recordTimelineLocation(point, position.accuracy, position.speed);
    await _recordTripSegment(point);
    if (_activeVisit != null) {
      await _processActiveVisit(point, position.accuracy, position.speed);
    } else {
      await _processPossibleArrival(point, position.speed, position.accuracy);
    }
    _lastPoint = point;
    _emit(_activeStatus);
    await _recordWeatherIfDue(point);
  }

  // Saves a movement as soon as a reliable fix differs from the last diary location.
  Future<void> _recordTimelineLocation(
    _LocationPoint point,
    double accuracy,
    double speed,
  ) async {
    final age = DateTime.now().toUtc().difference(point.recordedAt).abs();
    if (!accuracy.isFinite ||
        accuracy <= 0 ||
        accuracy > _maximumUsefulAccuracyMetres ||
        age > const Duration(minutes: 5)) {
      return;
    }

    final date = formatDateKey(point.recordedAt.toLocal());
    final minimumMetres = math.max(_departureRadiusMetres, accuracy * 2);
    final stationary = speed.isFinite && speed >= 0 && speed < 0.5;
    final unlabelled = TimelineLocation(
      recordedAt: point.recordedAt,
      latitude: point.latitude,
      longitude: point.longitude,
    );
    try {
      final previous = await _diaryDatabase.getLatestTimelineLocation(date);
      if (previous != null &&
          !unlabelled.isNewerMoveFrom(previous, minimumMetres)) {
        final pending = previous.pendingNeighbourhoodSnapshotId;
        if (stationary &&
            pending != null &&
            Geolocator.distanceBetween(
                  previous.latitude,
                  previous.longitude,
                  point.latitude,
                  point.longitude,
                ) <=
                40) {
          _lookUpNearbyContext(
            pending,
            previous.latitude,
            previous.longitude,
            accuracy,
          );
        }
        return;
      }
      final label = await _locationName(point.latitude, point.longitude);
      final snapshotId = await _diaryDatabase.saveAutomaticLocation(
        date,
        TimelineLocation(
          recordedAt: point.recordedAt,
          latitude: point.latitude,
          longitude: point.longitude,
          label: label,
        ),
        minimumMetres: minimumMetres,
        accuracyMetres: stationary ? accuracy : null,
      );
      if (snapshotId != null) {
        await DiagnosticLogService.record(
          'database',
          'Timeline location saved from a fresh fix',
        );
        await _departIfLeftVisit(point);
        onTimelineChanged?.call();
        if (stationary) {
          _lookUpNearbyContext(
            snapshotId,
            point.latitude,
            point.longitude,
            accuracy,
          );
        }
      }
    } catch (error) {
      await DiagnosticLogService.record(
        'tracking',
        'Could not record timeline location (${error.runtimeType})',
      );
    }
  }

  // A location change away from the open visit means the user has left it.
  // Records "Left {place}" now, at the change's own time, instead of waiting
  // for a second reading; departures sort before other items at equal times,
  // so the diary reads "Departed", then the new location.
  Future<void> _departIfLeftVisit(_LocationPoint point) async {
    final visit = _activeVisit;
    if (visit == null) return;
    final distance = Geolocator.distanceBetween(
      (visit[VisitsTable.latitude]! as num).toDouble(),
      (visit[VisitsTable.longitude]! as num).toDouble(),
      point.latitude,
      point.longitude,
    );
    if (distance <= _departureRadiusMetres) return;
    // Weather for the new place hasn't been fetched yet, so this is the
    // weather where the user was.
    final weatherId =
        _departureStart?.weatherId ??
        _lastWeather?[WeatherSnapshotsTable.id] as int?;
    _outsideVisitSamples = 0;
    _departureStart = null;
    await _finishVisit(point, weatherId: weatherId);
    await DiagnosticLogService.record(
      'tracking',
      'Departure recorded with the location change; '
          'distance=${distance.round()}m',
    );
  }

  // Retries context for the same stopped location without holding up tracking.
  void _lookUpNearbyContext(
    int snapshotId,
    double latitude,
    double longitude,
    double accuracy,
  ) {
    if (_positionSubscription == null) return;
    final now = DateTime.now();
    final retryAt = _retryNearbyAt;
    if (_nearbySnapshotId == snapshotId &&
        retryAt != null &&
        now.isBefore(retryAt)) {
      return;
    }
    _nearbySnapshotId = snapshotId;
    _retryNearbyAt = now.add(const Duration(minutes: 2));
    final places = LandmarkRecognitionService(
      _trackingDatabase,
      _settingsDatabase,
    );
    unawaited(
      places
          .nameStoppedLocation(
            snapshotId,
            latitude: latitude,
            longitude: longitude,
            accuracyMetres: accuracy,
          )
          .then((saved) {
            if (saved) onTimelineChanged?.call();
          }),
    );
  }

  Future<void> _recordTripSegment(_LocationPoint point) async {
    final trip = _activeTrip;
    final previous = _lastPoint;
    if (trip == null || previous == null) return;

    final distance = Geolocator.distanceBetween(
      previous.latitude,
      previous.longitude,
      point.latitude,
      point.longitude,
    );
    final elapsedSeconds = point.recordedAt
        .difference(previous.recordedAt)
        .inSeconds
        .abs();
    final maximumReasonableDistance = (elapsedSeconds * 70).clamp(500, 10000);
    if (distance >= 10 && distance <= maximumReasonableDistance) {
      await _trackingDatabase.addTripDistance(
        trip[TripsTable.id]! as int,
        distance,
      );
      trip[TripsTable.distanceMetres] =
          (trip[TripsTable.distanceMetres]! as num).toDouble() + distance;
    }
  }

  Future<void> _processActiveVisit(
    _LocationPoint point,
    double accuracy,
    double speed,
  ) async {
    final visit = _activeVisit!;
    final centre = (
      latitude: (visit[VisitsTable.latitude]! as num).toDouble(),
      longitude: (visit[VisitsTable.longitude]! as num).toDouble(),
    );
    final distance = Geolocator.distanceBetween(
      centre.latitude,
      centre.longitude,
      point.latitude,
      point.longitude,
    );
    if (distance <= _departureRadiusMetres) {
      _outsideVisitSamples = 0;
      _departureStart = null;
      final visitId = visit[VisitsTable.id]! as int;
      final arrivedAt = DateTime.parse(visit[VisitsTable.arrivedAt]! as String);
      if (_lastNeighbourhoodRefinement != visitId &&
          visit[VisitsTable.landmarkName] == null &&
          distance <= 80 &&
          accuracy > 0 &&
          accuracy <= 35 &&
          speed <= 2.5 &&
          point.recordedAt.difference(arrivedAt) >=
              const Duration(minutes: 8)) {
        _lastNeighbourhoodRefinement = visitId;
        unawaited(
          _addNeighbourhoodContext(
            visitId,
            centre,
            point,
            accuracy,
            refining: true,
          ),
        );
      }
      return;
    }

    _outsideVisitSamples += 1;
    _departureStart ??= (
      point: point,
      weatherId: _lastWeather?[WeatherSnapshotsTable.id] as int?,
    );
    if (_outsideVisitSamples < 2) return;
    _outsideVisitSamples = 0;
    final departure = _departureStart!;
    _departureStart = null;
    await _finishVisit(departure.point, weatherId: departure.weatherId);
    _startCandidate(point);
  }

  // Ends the visit at [point], the first reading outside it, so the
  // departure sorts before whatever was recorded at the new place.
  Future<void> _finishVisit(_LocationPoint point, {int? weatherId}) async {
    final visit = _activeVisit!;
    final visitId = visit[VisitsTable.id]! as int;
    final placeId = visit[VisitsTable.placeId] as int?;
    await _trackingDatabase.endVisit(visitId, point.recordedAt);
    final tripId = await _trackingDatabase.addTrip(
      startedAt: point.recordedAt,
      startVisitId: visitId,
      transportMode: TripTransport.moved.name,
    );
    _activeTrip = {
      TripsTable.id: tripId,
      TripsTable.startedAt: point.recordedAt.toIso8601String(),
      TripsTable.distanceMetres: 0.0,
    };

    final place = placeId == null
        ? null
        : await _trackingDatabase.getPlace(placeId);
    final locationSnapshotId = await _trackingDatabase.addLocationSnapshot(
      recordedAt: point.recordedAt,
      latitude: point.latitude,
      longitude: point.longitude,
      locationLabel: _placeLabel(place),
    );
    await _diaryDatabase.addTimelineItem(
      formatDateKey(point.recordedAt.toLocal()),
      occurredAt: point.recordedAt,
      textData: 'Left ${_placeLabel(place)}',
      mood: '',
      source: 'automatic',
      eventType: 'departure',
      locationSnapshotId: locationSnapshotId,
      placeId: placeId,
      visitId: visitId,
      tripId: tripId,
      weatherSnapshotId: weatherId,
      confidence: (visit[VisitsTable.confidence]! as num).toDouble(),
    );
    _activeVisit = null;
    onTimelineChanged?.call();
  }

  Future<void> _processPossibleArrival(
    _LocationPoint point,
    double speedMetresSecond,
    double accuracyMetres,
  ) async {
    if (speedMetresSecond > 2.5) {
      _clearCandidate();
      return;
    }

    final candidate = _candidate;
    if (candidate == null) {
      _startCandidate(point);
      return;
    }
    final distance = Geolocator.distanceBetween(
      candidate.latitude,
      candidate.longitude,
      point.latitude,
      point.longitude,
    );
    if (distance > _stayRadiusMetres) {
      _startCandidate(point);
      return;
    }

    candidate.include(point);
    if (point.recordedAt.difference(candidate.startedAt) >=
        _minimumStayDuration) {
      await _confirmArrival(candidate, point, accuracyMetres);
    }
  }

  void _startCandidate(_LocationPoint point) {
    _candidateTimer?.cancel();
    _candidate = _StayCandidate.fromPoint(point);
    _candidateTimer = Timer(_minimumStayDuration, () async {
      try {
        final position = await Geolocator.getCurrentPosition(
          locationSettings: await locationFixSettings(
            LocationAccuracy.medium,
            const Duration(seconds: 20),
          ),
        );
        _queuePosition(position);
      } catch (_) {
        // The regular position stream will retry dwell confirmation later.
      }
    });
  }

  void _clearCandidate() {
    _candidateTimer?.cancel();
    _candidateTimer = null;
    _candidate = null;
  }

  Future<void> _confirmArrival(
    _StayCandidate candidate,
    _LocationPoint confirmingPoint,
    double accuracyMetres,
  ) async {
    final confirmedAt = confirmingPoint.recordedAt;
    _clearCandidate();
    final matchedPlace = await _findNearbyPlace(
      candidate.latitude,
      candidate.longitude,
    );
    final isFirstVisit = matchedPlace == null;
    final placeId = matchedPlace == null
        ? await _trackingDatabase.addPlace(
            latitude: candidate.latitude,
            longitude: candidate.longitude,
            firstVisitedAt: candidate.startedAt,
            name: await _locationName(candidate.latitude, candidate.longitude),
          )
        : matchedPlace[PlacesTable.id]! as int;

    final visitId = await _trackingDatabase.addVisit(
      arrivedAt: candidate.startedAt,
      latitude: candidate.latitude,
      longitude: candidate.longitude,
      confidence: candidate.confidence,
      placeId: placeId,
      isFirstVisit: isFirstVisit,
    );

    int? completedTripId;
    final activeTrip = _activeTrip;
    if (activeTrip != null) {
      completedTripId = activeTrip[TripsTable.id]! as int;
      final from = DateTime.parse(activeTrip[TripsTable.startedAt]! as String);
      final to = candidate.startedAt;
      final enabledAt = await _tripMotionEnabledAt();
      final motion = enabledAt == null
          ? null
          : await _tripMotion.transportForTrip(
              from: from,
              to: to,
              enabledAt: enabledAt,
            );
      final transport =
          motion ??
          classifyTripTransport(
            await _trackingDatabase.getLocationSamples(from: from, to: to),
          );
      await _trackingDatabase.endTrip(
        completedTripId,
        endedAt: candidate.startedAt,
        endVisitId: visitId,
        transportMode: transport.name,
        distanceMetres: (activeTrip[TripsTable.distanceMetres]! as num)
            .toDouble(),
      );
      await DiagnosticLogService.record(
        'tracking',
        'Trip completed; transport=${transport.name}; evidence=${motion == null ? 'GPS' : 'motion'}',
      );
      _activeTrip = null;
    }

    final place = matchedPlace ?? await _trackingDatabase.getPlace(placeId);
    final locationSnapshotId = await _trackingDatabase.addLocationSnapshot(
      recordedAt: candidate.startedAt,
      latitude: candidate.latitude,
      longitude: candidate.longitude,
      locationLabel: _placeLabel(place),
      accuracyMetres:
          accuracyMetres +
          Geolocator.distanceBetween(
            candidate.latitude,
            candidate.longitude,
            confirmingPoint.latitude,
            confirmingPoint.longitude,
          ),
    );
    final dateKey = formatDateKey(candidate.startedAt.toLocal());
    final timelineId = await _diaryDatabase.addTimelineItem(
      dateKey,
      occurredAt: candidate.startedAt,
      textData: isFirstVisit
          ? 'Visited a new place near ${_placeLabel(place)}'
          : 'Arrived at ${_placeLabel(place)}',
      mood: '',
      source: 'automatic',
      eventType: isFirstVisit ? 'new_place' : 'arrival',
      locationSnapshotId: locationSnapshotId,
      placeId: placeId,
      visitId: visitId,
      tripId: completedTripId,
      confidence: candidate.confidence,
    );
    _activeVisit = {
      VisitsTable.id: visitId,
      VisitsTable.placeId: placeId,
      VisitsTable.arrivedAt: candidate.startedAt.toIso8601String(),
      VisitsTable.latitude: candidate.latitude,
      VisitsTable.longitude: candidate.longitude,
      VisitsTable.confidence: candidate.confidence,
      VisitsTable.isFirstVisit: isFirstVisit ? 1 : 0,
    };

    if (place?[PlacesTable.isUserNamed] != 1) {
      unawaited(
        _addNeighbourhoodContext(
          visitId,
          (latitude: candidate.latitude, longitude: candidate.longitude),
          confirmingPoint,
          accuracyMetres,
        ),
      );
    }
    if (isFirstVisit) {
      unawaited(
        _showNewPlacePrompt(
          visitId: visitId,
          timelineId: timelineId,
          dateKey: dateKey,
          confirmingPoint: confirmingPoint,
          accuracyMetres: accuracyMetres,
        ),
      );
    }
    onTimelineChanged?.call();
    await _recordWeatherIfDue(
      _LocationPoint(
        latitude: candidate.latitude,
        longitude: candidate.longitude,
        recordedAt: confirmedAt,
      ),
      force: true,
    );
  }

  // Uses the confirmed stay and a precise fix when the device can get one.
  Future<void> _addNeighbourhoodContext(
    int visitId,
    ({double latitude, double longitude}) stayCentre,
    _LocationPoint point,
    double accuracyMetres, {
    bool refining = false,
  }) async {
    final landmarks = LandmarkRecognitionService(
      _trackingDatabase,
      _settingsDatabase,
    );
    try {
      if (!await landmarks.isEnabled()) return;
      if (refining) {
        final active = await _trackingDatabase.getActiveVisit();
        if (active == null ||
            active[VisitsTable.id] != visitId ||
            active[VisitsTable.landmarkName] != null) {
          return;
        }
        final placeId = active[VisitsTable.placeId] as int?;
        if (placeId != null &&
            (await _trackingDatabase.getPlace(
                  placeId,
                ))?[PlacesTable.isUserNamed] ==
                1) {
          return;
        }
      }
      var latitude = point.latitude;
      var longitude = point.longitude;
      if (accuracyMetres > 35 ||
          accuracyMetres <= 0 ||
          !accuracyMetres.isFinite) {
        try {
          final fix = await Geolocator.getCurrentPosition(
            locationSettings: await locationFixSettings(
              LocationAccuracy.high,
              const Duration(seconds: 10),
            ),
          );
          if (_activeVisit?[VisitsTable.id] == visitId &&
              fix.speed <= 2.5 &&
              fix.accuracy > 0 &&
              (!accuracyMetres.isFinite ||
                  accuracyMetres <= 0 ||
                  fix.accuracy < accuracyMetres) &&
              Geolocator.distanceBetween(
                    latitude,
                    longitude,
                    fix.latitude,
                    fix.longitude,
                  ) <=
                  _stayRadiusMetres) {
            latitude = fix.latitude;
            longitude = fix.longitude;
            accuracyMetres = fix.accuracy;
          }
        } catch (_) {
          // The confirmed stop can still use broader geographic context.
        }
      }
      final saved = await landmarks.nameVisit(
        visitId,
        latitude: latitude,
        longitude: longitude,
        accuracyMetres: accuracyMetres,
        stayCentre: stayCentre,
        onlyLandmark: refining,
      );
      if (saved) onTimelineChanged?.call();
    } catch (error) {
      await DiagnosticLogService.record(
        'neighbourhoods',
        'Could not add visit context (${error.runtimeType})',
      );
    }
  }

  // Shows a first-visit prompt once when the user has allowed it.
  Future<void> _showNewPlacePrompt({
    required int visitId,
    required int timelineId,
    required String dateKey,
    required _LocationPoint confirmingPoint,
    required double accuracyMetres,
  }) async {
    try {
      if (!await _canPromptForVisit(visitId)) {
        await DiagnosticLogService.record(
          'notifications',
          'Skipped photo prompt because notifications are off or the visit ended',
        );
        return;
      }

      final venue = await _reviewedVenueService.lookup(
        latitude: confirmingPoint.latitude,
        longitude: confirmingPoint.longitude,
        accuracyMetres: accuracyMetres,
      );
      if (venue == null) return;
      if (!await _canPromptForVisit(visitId)) {
        await DiagnosticLogService.record(
          'notifications',
          'Discarded venue match because notifications are off or the visit ended',
        );
        return;
      }

      final claimed = await _settingsDatabase.addSettingIfAbsent(
        'reviewed_venue_prompt_${venue.userId}_${venue.placeId}',
        'true',
      );
      if (!claimed) {
        await DiagnosticLogService.record(
          'notifications',
          'Skipped photo prompt because the venue already had a prompt',
        );
        return;
      }

      final promptId = await _trackingDatabase.addMemoryPrompt(
        visitId: visitId,
        timelineItemId: timelineId,
        createdAt: confirmingPoint.recordedAt,
      );
      if (promptId == 0) {
        await DiagnosticLogService.record(
          'notifications',
          'Skipped photo prompt because the visit already had a prompt',
        );
        return;
      }
      await _notificationService.showNewPlacePrompt(
        visitId: visitId,
        userId: venue.userId,
        dateKey: dateKey,
        timelineItemId: timelineId,
      );
      await DiagnosticLogService.record(
        'notifications',
        'Submitted photo prompt to the system notification service',
      );
      await _trackingDatabase.updateMemoryPromptStatus(
        promptId,
        status: 'shown',
        shownAt: DateTime.now(),
      );
    } catch (error) {
      final reason = error is FirebaseFunctionsException
          ? error.code
          : error.runtimeType.toString();
      await DiagnosticLogService.record(
        'notifications',
        'Could not check or show a reviewed venue prompt ($reason)',
      );
    }
  }

  Future<bool> _canPromptForVisit(int visitId) async {
    final preferences = await Future.wait([
      _settingsDatabase.getSetting('notifications_enabled'),
      _settingsDatabase.getSetting(DiarySettingsKeys.reviewedVenuePrompts),
    ]);
    return _positionSubscription != null &&
        _activeVisit?[VisitsTable.id] == visitId &&
        preferences[0] == 'true' &&
        preferences[1] == 'true';
  }

  Future<TrackingRow?> _findNearbyPlace(
    double latitude,
    double longitude,
  ) async {
    TrackingRow? nearest;
    var nearestDistance = double.infinity;
    for (final place in await _trackingDatabase.getPlaces()) {
      if (place[PlacesTable.isIgnored] == 1) continue;
      final distance = Geolocator.distanceBetween(
        latitude,
        longitude,
        (place[PlacesTable.latitude]! as num).toDouble(),
        (place[PlacesTable.longitude]! as num).toDouble(),
      );
      final radius = (place[PlacesTable.radiusMetres]! as num).toDouble();
      if (distance <= radius && distance < nearestDistance) {
        nearest = place;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  // Schedules the next hourly check, midnight baseline, or network retry.
  void _scheduleNextWeatherCheck() {
    _weatherTimer?.cancel();
    if (_positionSubscription == null) return;

    final now = DateTime.now();
    Duration delay;
    final failedAt = _lastWeatherFailureAt;
    if (failedAt != null) {
      final elapsed = now.toUtc().difference(failedAt).abs();
      final remaining = _weatherRetryDelay - elapsed;
      delay = remaining > Duration.zero
          ? remaining
          : const Duration(seconds: 1);
    } else {
      final retrievedAtText =
          _lastWeather?[WeatherSnapshotsTable.retrievedAt] as String?;
      final retrievedAt = DateTime.tryParse(retrievedAtText ?? '');
      if (retrievedAt == null) {
        delay = _weatherRetryDelay;
      } else {
        final elapsed = now.toUtc().difference(retrievedAt).abs();
        final remaining = _weatherRefresh - elapsed;
        delay = remaining > Duration.zero
            ? remaining
            : const Duration(seconds: 1);
      }
    }

    final nextMidnight = DateTime(
      now.year,
      now.month,
      now.day + 1,
    ).add(const Duration(seconds: 2));
    final untilMidnight = nextMidnight.difference(now);
    if (untilMidnight < delay) delay = untilMidnight;

    unawaited(
      DiagnosticLogService.record(
        'scheduler',
        'Foreground weather timer scheduled in ${delay.inMinutes}m',
      ),
    );

    _weatherTimer = Timer(delay, () {
      unawaited(checkWeatherNow());
    });
  }

  // Uses a fresh fix when possible, then falls back to a recent cached point.
  Future<bool> _refreshWeatherAtCurrentLocation({bool force = false}) async {
    await DiagnosticLogService.record(
      'weather',
      'Requesting a current location fix',
    );
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: await locationFixSettings(
          LocationAccuracy.medium,
          const Duration(seconds: 20),
        ),
      );
      await DiagnosticLogService.record(
        'weather',
        'Fresh location fix received; accuracy=${position.accuracy.round()}m',
      );
      if (position.accuracy <= _weatherFallbackMaximumAccuracyMetres) {
        final point = _LocationPoint(
          latitude: position.latitude,
          longitude: position.longitude,
          recordedAt: position.timestamp.toUtc(),
        );
        await _recordTimelineLocation(point, position.accuracy, position.speed);
        return await _recordWeatherIfDue(point, force: force);
      }
      await DiagnosticLogService.record(
        'weather',
        'Fresh fix was too inaccurate for weather; trying cached location',
      );
    } catch (error) {
      await DiagnosticLogService.record(
        'weather',
        'Fresh location fix unavailable; trying cached location',
        error: error,
      );
    }

    final cachedPoint = await _cachedWeatherPoint();
    if (cachedPoint == null) {
      _lastWeatherFailureAt = DateTime.now().toUtc();
      await DiagnosticLogService.record(
        'weather',
        'Weather check failed because no recent cached location was available',
      );
      return false;
    }
    return _recordWeatherIfDue(cachedPoint, force: force);
  }

  Future<_LocationPoint?> _cachedWeatherPoint() async {
    try {
      final systemPosition = await Geolocator.getLastKnownPosition(
        forceAndroidLocationManager: await useEmulatorGps,
      );
      if (systemPosition != null &&
          _isUsableWeatherFallback(
            recordedAt: systemPosition.timestamp,
            accuracyMetres: systemPosition.accuracy,
          )) {
        final ageMinutes = DateTime.now()
            .toUtc()
            .difference(systemPosition.timestamp.toUtc())
            .abs()
            .inMinutes;
        await DiagnosticLogService.record(
          'weather',
          'Using system cached location; age=${ageMinutes}m, '
              'accuracy=${systemPosition.accuracy.round()}m',
        );
        return _LocationPoint(
          latitude: systemPosition.latitude,
          longitude: systemPosition.longitude,
          recordedAt: systemPosition.timestamp.toUtc(),
        );
      }
    } catch (error) {
      await DiagnosticLogService.record(
        'weather',
        'System cached location could not be read',
        error: error,
      );
    }

    final sample = await _trackingDatabase.getLatestLocationSample();
    if (sample == null) return null;
    final recordedAt = DateTime.tryParse(
      sample[LocationSamplesTable.recordedAt] as String? ?? '',
    );
    final accuracy = (sample[LocationSamplesTable.accuracyMetres] as num?)
        ?.toDouble();
    if (recordedAt == null ||
        accuracy == null ||
        !_isUsableWeatherFallback(
          recordedAt: recordedAt,
          accuracyMetres: accuracy,
        )) {
      await DiagnosticLogService.record(
        'weather',
        'Newest database location was too old or inaccurate for fallback',
      );
      return null;
    }

    final ageMinutes = DateTime.now()
        .toUtc()
        .difference(recordedAt.toUtc())
        .abs()
        .inMinutes;
    await DiagnosticLogService.record(
      'weather',
      'Using encrypted database location; age=${ageMinutes}m, '
          'accuracy=${accuracy.round()}m',
    );
    return _LocationPoint(
      latitude: (sample[LocationSamplesTable.latitude]! as num).toDouble(),
      longitude: (sample[LocationSamplesTable.longitude]! as num).toDouble(),
      recordedAt: recordedAt.toUtc(),
    );
  }

  bool _isUsableWeatherFallback({
    required DateTime recordedAt,
    required double accuracyMetres,
  }) {
    final age = DateTime.now().toUtc().difference(recordedAt.toUtc()).abs();
    return age <= _weatherFallbackMaximumAge &&
        accuracyMetres <= _weatherFallbackMaximumAccuracyMetres;
  }

  Future<bool> _recordWeatherIfDue(
    _LocationPoint point, {
    bool force = false,
  }) async {
    final dateKey = formatDateKey(DateTime.now());
    final needsDailyBaseline = !await _diaryDatabase.hasTimelineEvent(
      dateKey,
      _dailyBaselineEvent,
    );
    final failedAt = _lastWeatherFailureAt;
    if (!force &&
        failedAt != null &&
        DateTime.now().toUtc().difference(failedAt).abs() <
            _weatherRetryDelay) {
      final retryIn =
          _weatherRetryDelay -
          DateTime.now().toUtc().difference(failedAt).abs();
      await DiagnosticLogService.record(
        'weather',
        'Skipped during retry cooldown; retry in ${retryIn.inMinutes}m',
      );
      return true;
    }
    final previous = _lastWeather;
    if (!force &&
        !needsDailyBaseline &&
        _lastWeatherFailureAt == null &&
        previous != null) {
      final retrievedAt = DateTime.tryParse(
        previous[WeatherSnapshotsTable.retrievedAt]! as String,
      );
      final refreshIsDue =
          retrievedAt == null ||
          DateTime.now().toUtc().difference(retrievedAt).abs() >=
              _weatherRefresh;
      final previousLatitude = previous[WeatherSnapshotsTable.latitude] as num?;
      final previousLongitude =
          previous[WeatherSnapshotsTable.longitude] as num?;
      final locationChanged =
          previousLatitude != null &&
          previousLongitude != null &&
          Geolocator.distanceBetween(
                previousLatitude.toDouble(),
                previousLongitude.toDouble(),
                point.latitude,
                point.longitude,
              ) >=
              _weatherLocationChangeMetres;
      if (!refreshIsDue && !locationChanged) {
        await DiagnosticLogService.record(
          'weather',
          'No reading needed yet; no large location change detected',
        );
        return true;
      }
    }

    try {
      await DiagnosticLogService.record(
        'weather',
        'Calling Open-Meteo; dailyBaseline=$needsDailyBaseline, forced=$force',
      );
      final weather = await _weatherService.loadCurrent(
        latitude: point.latitude,
        longitude: point.longitude,
      );
      final retrievedAt = DateTime.now().toUtc();
      _lastWeatherFailureAt = null;
      await DiagnosticLogService.record(
        'weather',
        'Open-Meteo returned ${weather.condition}, '
            '${weather.temperature.round()}C, code=${weather.weatherCode}',
      );
      final weatherId = await _trackingDatabase.addWeatherSnapshot(
        observedAt: retrievedAt,
        retrievedAt: retrievedAt,
        latitude: point.latitude,
        longitude: point.longitude,
        temperatureCelsius: weather.temperature,
        apparentTemperatureCelsius: weather.apparentTemperature,
        precipitationMm: weather.precipitation,
        cloudCoverPercent: weather.cloudCover,
        windSpeedKph: weather.windSpeed,
        weatherCode: weather.weatherCode,
        weatherLabel: '${weather.condition}, ${weather.temperature.round()}°C',
      );
      final oldTemperature =
          (previous?[WeatherSnapshotsTable.temperatureCelsius] as num?)
              ?.toDouble();
      final oldWeatherCode =
          (previous?[WeatherSnapshotsTable.weatherCode] as num?)?.round();
      final temperatureChanged =
          oldTemperature != null &&
          oldTemperature.round() != weather.temperature.round();
      final conditionChanged =
          oldWeatherCode != null &&
          OpenMeteoWeatherService.weatherLabel(oldWeatherCode) !=
              weather.condition;
      _lastWeather = {
        WeatherSnapshotsTable.id: weatherId,
        WeatherSnapshotsTable.retrievedAt: retrievedAt.toIso8601String(),
        WeatherSnapshotsTable.latitude: point.latitude,
        WeatherSnapshotsTable.longitude: point.longitude,
        WeatherSnapshotsTable.temperatureCelsius: weather.temperature,
        WeatherSnapshotsTable.weatherCode: weather.weatherCode,
      };

      final activeVisit = _activeVisit;
      final visit =
          activeVisit != null &&
              Geolocator.distanceBetween(
                    point.latitude,
                    point.longitude,
                    (activeVisit[VisitsTable.latitude]! as num).toDouble(),
                    (activeVisit[VisitsTable.longitude]! as num).toDouble(),
                  ) <=
                  _departureRadiusMetres
          ? activeVisit
          : null;
      final weatherChanged =
          (temperatureChanged || conditionChanged) &&
          oldTemperature != null &&
          oldWeatherCode != null;
      if (!needsDailyBaseline &&
          weatherChanged &&
          await _repeatsLatestWeather(
            dateKey,
            point,
            visitId: visit?[VisitsTable.id] as int?,
            temperatureCelsius: weather.temperature,
            weatherCode: weather.weatherCode,
          )) {
        return true;
      }

      final placeId = visit?[VisitsTable.placeId] as int?;
      final place = placeId == null
          ? null
          : await _trackingDatabase.getPlace(placeId);
      var locationLabel = _placeLabel(place);
      if (place == null || locationLabel == 'this place') {
        locationLabel = await _locationName(point.latitude, point.longitude);
      }
      final locationSnapshotId = await _trackingDatabase.addLocationSnapshot(
        recordedAt: retrievedAt,
        latitude: point.latitude,
        longitude: point.longitude,
        locationLabel: locationLabel,
      );
      final eventType = needsDailyBaseline
          ? _dailyBaselineEvent
          : weatherChanged
          ? 'weather'
          : 'hourly_checkin';
      final textData = needsDailyBaseline
          ? 'Recording your diary for today'
          : weatherChanged
          ? _weatherChangeText(
              oldTemperature: oldTemperature,
              oldWeatherCode: oldWeatherCode,
              newTemperature: weather.temperature,
              newWeatherCode: weather.weatherCode,
            )
          : 'Hourly check-in';
      await _diaryDatabase.addTimelineItem(
        dateKey,
        occurredAt: retrievedAt,
        textData: textData,
        mood: '',
        source: 'automatic',
        eventType: eventType,
        locationSnapshotId: locationSnapshotId,
        placeId: placeId,
        visitId: visit?[VisitsTable.id] as int?,
        weatherSnapshotId: weatherId,
      );
      await DiagnosticLogService.record(
        'database',
        'Timeline item saved; date=$dateKey, eventType=$eventType',
      );
      onTimelineChanged?.call();
      return true;
    } catch (error) {
      _lastWeatherFailureAt = DateTime.now().toUtc();
      await DiagnosticLogService.record(
        'weather',
        'Weather fetch or timeline save failed',
        error: error,
      );
      _scheduleNextWeatherCheck();
      return false;
    }
  }

  // True when the day's newest item is a weather update at this same place
  // with this same weather, i.e. a duplicate saved by another tracker run.
  Future<bool> _repeatsLatestWeather(
    String dateKey,
    _LocationPoint point, {
    required int? visitId,
    required double temperatureCelsius,
    required int weatherCode,
  }) async {
    final bubble = await _diaryDatabase.latestWeatherBubble(dateKey);
    if (bubble == null) return false;
    final bubbleLatitude = bubble.latitude;
    final bubbleLongitude = bubble.longitude;
    final samePlace = visitId != null && bubble.visitId != null
        ? visitId == bubble.visitId
        : bubbleLatitude != null &&
              bubbleLongitude != null &&
              Geolocator.distanceBetween(
                    bubbleLatitude,
                    bubbleLongitude,
                    point.latitude,
                    point.longitude,
                  ) <=
                  _departureRadiusMetres;
    if (!samePlace) return false;

    final newTemperature = temperatureCelsius.round();
    final newCondition = OpenMeteoWeatherService.weatherLabel(weatherCode);
    final oldTemperature = bubble.temperatureCelsius?.round();
    final oldCode = bubble.weatherCode;
    final oldCondition = oldCode == null
        ? null
        : OpenMeteoWeatherService.weatherLabel(oldCode);
    if (oldTemperature != newTemperature || oldCondition != newCondition) {
      return false;
    }
    await DiagnosticLogService.record(
      'weather',
      'Reading repeats the latest weather update; nothing added',
    );
    return true;
  }

  // Builds a short sentence from the previous and current weather readings.
  String _weatherChangeText({
    required double oldTemperature,
    required int oldWeatherCode,
    required double newTemperature,
    required int newWeatherCode,
  }) {
    final oldRounded = oldTemperature.round();
    final newRounded = newTemperature.round();
    if (oldRounded != newRounded) {
      return 'Weather changed from $oldRounded°C to $newRounded°C';
    }

    final oldCondition = OpenMeteoWeatherService.weatherLabel(oldWeatherCode);
    final newCondition = OpenMeteoWeatherService.weatherLabel(newWeatherCode);
    return 'Weather changed from $oldCondition to $newCondition';
  }

  Future<void> _cleanOldSamples(DateTime now) async {
    final lastCleanupAt = _lastCleanupAt;
    if (lastCleanupAt != null &&
        now.difference(lastCleanupAt) < const Duration(hours: 12)) {
      return;
    }
    await _trackingDatabase.deleteLocationSamplesBefore(
      now.subtract(Duration(days: _retentionDays.clamp(1, 90))),
    );
    _lastCleanupAt = now;
  }

  Future<String> _locationName(double latitude, double longitude) async {
    try {
      final placemarks = await Geocoding()
          .placemarkFromCoordinates(latitude, longitude)
          .timeout(const Duration(seconds: 4));
      if (placemarks.isNotEmpty) {
        final place = placemarks.first;
        final areaParts = <String>{
          if (place.subLocality?.trim().isNotEmpty == true)
            place.subLocality!.trim(),
          if (place.locality?.trim().isNotEmpty == true) place.locality!.trim(),
        };
        if (areaParts.isNotEmpty) return areaParts.join(', ');

        for (final value in [place.street, place.name]) {
          final label = value?.trim() ?? '';
          if (label.isNotEmpty && !_looksLikeHouseNumber(label)) return label;
        }
      }
    } catch (_) {
      // A coordinate label below keeps place recognition functional offline.
    }
    return '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';
  }

  String _placeLabel(TrackingRow? place) {
    final name = place?[PlacesTable.nameColumn] as String?;
    if (name != null &&
        name.trim().isNotEmpty &&
        !_looksLikeHouseNumber(name.trim())) {
      return name.trim();
    }
    return 'this place';
  }

  bool _looksLikeHouseNumber(String label) {
    return RegExp(r'^\d+[A-Za-z]?$').hasMatch(label);
  }

  String _activityForSpeed(double speedMetresSecond) {
    if (speedMetresSecond < 0.5) return 'stationary';
    if (speedMetresSecond < 2.2) return 'walking';
    if (speedMetresSecond < 6.5) return 'cycling';
    return 'moving';
  }

  int _activityConfidence(double accuracyMetres) {
    if (accuracyMetres <= 20) return 90;
    if (accuracyMetres <= 60) return 70;
    if (accuracyMetres <= 120) return 50;
    return 25;
  }

  BackgroundTrackingStatus _emit(BackgroundTrackingStatus status) {
    if (currentStatus == status) return status;
    currentStatus = status;
    unawaited(
      DiagnosticLogService.record('tracking', 'Status changed to $status'),
    );
    onStatusChanged?.call(status);
    return status;
  }
}

class _LocationPoint {
  const _LocationPoint({
    required this.latitude,
    required this.longitude,
    required this.recordedAt,
  });

  final double latitude;
  final double longitude;
  final DateTime recordedAt;
}

class _StayCandidate {
  _StayCandidate({
    required this.startedAt,
    required this.latitude,
    required this.longitude,
  });

  factory _StayCandidate.fromPoint(_LocationPoint point) {
    return _StayCandidate(
      startedAt: point.recordedAt,
      latitude: point.latitude,
      longitude: point.longitude,
    );
  }

  final DateTime startedAt;
  double latitude;
  double longitude;
  int sampleCount = 1;

  double get confidence => (0.55 + sampleCount * 0.08).clamp(0.55, 0.95);

  void include(_LocationPoint point) {
    latitude = (latitude * sampleCount + point.latitude) / (sampleCount + 1);
    longitude = (longitude * sampleCount + point.longitude) / (sampleCount + 1);
    sampleCount += 1;
  }
}
