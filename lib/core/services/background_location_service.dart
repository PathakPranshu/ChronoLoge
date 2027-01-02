import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../database/database_constants.dart';
import '../database/diary_database.dart';
import '../database/settings_database.dart';
import '../database/tracking_database.dart';
import '../models/timeline_item.dart';
import '../models/trip_report.dart';
import '../notifications/notification_service.dart';
import '../utils/display_helpers.dart';
import 'android_background_health_service.dart';
import 'diagnostic_log_service.dart';
import 'location_accuracy.dart';
import 'neighbourhood.dart';
import 'open_meteo_weather_service.dart';
import 'photo_prompt.dart';
import 'place_namer.dart';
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

  /// The user has to change something in system settings first.
  bool get needsUser =>
      wantsAlwaysPermission ||
      const {
        BackgroundTrackingStatus.locationServicesDisabled,
        BackgroundTrackingStatus.permissionDenied,
        BackgroundTrackingStatus.permissionDeniedForever,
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

// How the tracker gets locations: a foreground service with "Allow all the
// time", the same service with "While using", or a plain in-app stream when
// the service could not start.
enum _Mode { background, whileInUse, inAppOnly }

/// Turns the phone's locations into diary events.
///
/// For every location: save it, leave the current visit when the user is
/// more than 220 m away, add a "location update" after a move of 220 m,
/// start a visit after 5 minutes within 120 m, and check the weather hourly.
class BackgroundLocationService {
  BackgroundLocationService(
    this._tracking,
    this._diary,
    this._settings, [
    this._weatherService = const OpenMeteoWeatherService(),
    NotificationService? notifications,
  ]) : _notifications = notifications ?? NotificationService.instance,
       _namer = PlaceNamer(_tracking, _settings);

  static const _stayRadius = 120.0;
  static const _moveDistance = 220.0;
  // How long the user must stay within 120 m for it to count as a stop.
  // Demo mode shortens the wait so location jumps show up quickly, and
  // tightens the circle to 30 m: walking covers 120 m in about 90 seconds,
  // so a short wait in a wide circle turned every walk into stops.
  static const _normalStayTime = Duration(minutes: 5);
  static const _demoStayTime = Duration(minutes: 1);
  static const _demoStayRadius = 30.0;
  static const _weatherInterval = Duration(hours: 1);
  static const _weatherRetry = Duration(minutes: 10);

  final TrackingDatabase _tracking;
  final DiaryDatabase _diary;
  final SettingsDatabase _settings;
  final OpenMeteoWeatherService _weatherService;
  final NotificationService _notifications;
  final PlaceNamer _namer;
  final _tripMotion = const TripMotionService();

  StreamSubscription<Position>? _positions;
  StreamSubscription<ServiceStatus>? _serviceStatus;
  _Mode _mode = _Mode.background;
  Future<void> _processing = Future.value();
  Future<BackgroundTrackingStatus>? _starting;
  Timer? _stayTimer;
  Duration _stayTime = _normalStayTime;
  double _stayCircle = _stayRadius;
  Timer? _weatherTimer;
  TrackingRow? _visit;
  TrackingRow? _trip;
  Position? _last;
  _Stay? _stay;
  int? _refinedVisitId;
  Timer? _promptTimer;
  DateTime? _weatherFailedAt;
  DateTime? _cleanedAt;

  BackgroundTrackingStatus currentStatus = BackgroundTrackingStatus.disabled;
  void Function(BackgroundTrackingStatus status)? onStatusChanged;
  void Function()? onTimelineChanged;

  // ---- Starting and stopping ----

  /// Only user actions pass [requestPermission]: a permission prompt resumes
  /// the app, which calls start() again, so automatic starts never prompt.
  /// Calls made while a start is running share its result.
  Future<BackgroundTrackingStatus> start({
    bool requestPermission = false,
  }) async {
    final pending = _starting;
    if (pending != null) {
      final status = await pending;
      final permissionProblem =
          status == BackgroundTrackingStatus.permissionDenied ||
          status == BackgroundTrackingStatus.backgroundPermissionNeeded;
      if (!requestPermission || !permissionProblem) return status;
    }
    return _starting ??= _start(requestPermission)
        .whenComplete(() => _starting = null);
  }

  Future<BackgroundTrackingStatus> _start(bool requestPermission) async {
    if (_positions != null) {
      // Switched off while running; _watchLocationSwitch resumes it.
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _emit(BackgroundTrackingStatus.locationServicesDisabled);
      }
      // Picks up a permission change made in system settings.
      final permission = await Geolocator.checkPermission();
      if (_mode != _Mode.inAppOnly) {
        if (permission == LocationPermission.always) _mode = _Mode.background;
        if (permission == LocationPermission.whileInUse) {
          _mode = _Mode.whileInUse;
        }
      }
      await syncTripMotion();
      return _emit(_activeStatus);
    }
    if (!Platform.isAndroid && !Platform.isIOS) {
      return _emit(BackgroundTrackingStatus.unsupported);
    }
    _emit(BackgroundTrackingStatus.starting);
    _watchLocationSwitch();
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _emit(BackgroundTrackingStatus.locationServicesDisabled);
      }
      var permission = await Geolocator.checkPermission();
      if (requestPermission && permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return _emit(BackgroundTrackingStatus.permissionDeniedForever);
      }
      if (requestPermission && permission == LocationPermission.whileInUse) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.unableToDetermine) {
        return _emit(BackgroundTrackingStatus.permissionDenied);
      }
      // "While using" still records: a service started while the app is open
      // keeps getting locations after the user leaves it.
      _mode = permission == LocationPermission.always
          ? _Mode.background
          : _Mode.whileInUse;

      await _restoreState();
      if (Platform.isAndroid) {
        await AndroidBackgroundHealthService.check(writeLog: true);
      }
      final emulatorGps = await useEmulatorGps;
      try {
        _listen(emulatorGps);
      } catch (error) {
        _log('Foreground service could not start; using in-app stream', error);
        _mode = _Mode.inAppOnly;
        _listen(emulatorGps);
      }
      await syncTripMotion();
      await syncDemoMode();
      unawaited(checkWeatherNow());
      // Still at a stop from before the restart: the first locations get a
      // minute to say if the user has left since.
      if (_visit != null) {
        _askForPhotoAt(DateTime.now().add(const Duration(minutes: 1)));
      }
      _log('Tracker started; mode=${_mode.name}');
      return _emit(_activeStatus);
    } catch (error) {
      _log('Tracker failed to start', error);
      await stop();
      return _emit(BackgroundTrackingStatus.error);
    }
  }

  // Follows the phone's location switch, also when tracking couldn't start
  // because it was off.
  void _watchLocationSwitch() {
    _serviceStatus ??= Geolocator.getServiceStatusStream().listen((
      status,
    ) async {
      if (status == ServiceStatus.disabled) {
        _emit(BackgroundTrackingStatus.locationServicesDisabled);
        return;
      }
      if (_positions == null) {
        unawaited(start());
        return;
      }
      // Android can drop the location stream while location is off, so start
      // it again.
      final emulatorGps = await useEmulatorGps;
      unawaited(_positions?.cancel());
      _listen(emulatorGps);
      _log('Location back on; stream restarted');
      _emit(_activeStatus);
    });
  }

  /// Stops listening. The open visit and trip stay saved for the next start.
  Future<void> stop() async {
    _stayTimer?.cancel();
    _weatherTimer?.cancel();
    _promptTimer?.cancel();
    _stay = null;
    await _positions?.cancel();
    _positions = null;
    await _serviceStatus?.cancel();
    _serviceStatus = null;
    await _tripMotion.setCollecting(false);
    _emit(BackgroundTrackingStatus.disabled);
  }

  BackgroundTrackingStatus get _activeStatus => switch (_mode) {
    _Mode.background => BackgroundTrackingStatus.active,
    _Mode.whileInUse => BackgroundTrackingStatus.activeWhileInUse,
    _Mode.inAppOnly => BackgroundTrackingStatus.activeInAppOnly,
  };

  void _listen(bool emulatorGps) {
    _positions =
        Geolocator.getPositionStream(
          locationSettings: _locationSettings(emulatorGps),
        ).listen(
          _queue,
          onError: (Object error) => _onStreamError(error, emulatorGps),
        );
  }

  // If the service stream fails, records with a plain stream while the app
  // is open.
  Future<void> _onStreamError(Object error, bool emulatorGps) async {
    _log('Location stream error; mode=${_mode.name}', error);
    if (error is LocationServiceDisabledException) {
      _emit(BackgroundTrackingStatus.locationServicesDisabled);
      return;
    }
    if (_mode == _Mode.inAppOnly || _positions == null) {
      _emit(BackgroundTrackingStatus.error);
      return;
    }
    await _positions?.cancel();
    _mode = _Mode.inAppOnly;
    try {
      _listen(emulatorGps);
      _emit(_activeStatus);
    } catch (error) {
      _positions = null;
      _emit(BackgroundTrackingStatus.error);
    }
  }

  LocationSettings _locationSettings(bool emulatorGps) {
    final inAppOnly = _mode == _Mode.inAppOnly;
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
      pauseLocationUpdatesAutomatically: true,
      showBackgroundLocationIndicator: !inAppOnly,
      allowBackgroundLocationUpdates: !inAppOnly,
    );
  }

  Future<void> _restoreState() async {
    _visit = await _tracking.getActiveVisit();
    _trip = await _tracking.getActiveTrip();
    _last ??= await _lastSavedPosition();
  }

  // The last reading before the app closed. Without it, a flight during
  // which the phone restarted the app looks like a jump between two cities.
  // An old one says nothing about when the user left, so it isn't used.
  Future<Position?> _lastSavedPosition() async {
    final sample = await _tracking.getLatestLocationSample();
    if (sample == null) return null;
    final at = DateTime.parse(
      sample[LocationSamplesTable.recordedAt]! as String,
    );
    if (DateTime.now().difference(at) > const Duration(hours: 12)) return null;
    double read(String column) => (sample[column]! as num).toDouble();
    return Position(
      timestamp: at,
      latitude: read(LocationSamplesTable.latitude),
      longitude: read(LocationSamplesTable.longitude),
      accuracy: read(LocationSamplesTable.accuracyMetres),
      speed: read(LocationSamplesTable.speedMetresSecond),
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speedAccuracy: 0,
    );
  }

  /// Reads the demo mode setting, which shortens the wait before a stop.
  Future<void> syncDemoMode() async {
    final demo =
        await _settings.getSetting(DiarySettingsKeys.demoMode) == 'true';
    _stayTime = demo ? _demoStayTime : _normalStayTime;
    _stayCircle = demo ? _demoStayRadius : _stayRadius;
  }

  bool get _isDemo => _stayTime == _demoStayTime;

  /// Turns the "travel mode" motion sensor on or off to match the setting.
  Future<void> syncTripMotion() async {
    if (!Platform.isAndroid) return;
    await _tripMotion.setCollecting(
      _positions != null && await _tripMotionStart() != null,
    );
  }

  // The motion sensor is only used to spot bike rides, so it is only on
  // with cycling detection; walking, driving and flights come from GPS.
  Future<DateTime?> _tripMotionStart() async {
    if (await _settings.getSetting(DiarySettingsKeys.cyclingDetection) !=
        'true') {
      return null;
    }
    return DateTime.tryParse(
      await _settings.getSetting(DiarySettingsKeys.tripMotionStart) ?? '',
    );
  }

  /// Opens the system page that can fix location access.
  Future<void> openRelevantSettings() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }

  // ---- Each location ----

  // Locations are handled one at a time, in order.
  void _queue(Position position) {
    _processing = _processing.then((_) => _handle(position)).catchError((
      Object error,
    ) {
      _log('Handling a location failed', error);
      _emit(BackgroundTrackingStatus.error);
    });
  }

  Future<void> _handle(Position p) async {
    final speed = p.speed.isFinite && p.speed >= 0 ? p.speed : 0.0;
    await _tracking.addLocationSample(
      recordedAt: p.timestamp,
      latitude: p.latitude,
      longitude: p.longitude,
      accuracyMetres: p.accuracy,
      speedMetresSecond: speed,
    );
    await _deleteOldSamples();
    if (p.accuracy > 180) return; // Too rough to tell where the user is.

    if (_visit != null) {
      await _checkVisit(p);
    } else {
      await _checkStay(p);
    }
    await _recordLocationUpdate(p);
    _last = p;
    _emit(_activeStatus);
    await _recordWeatherIfDue(p);
  }

  Future<void> _deleteOldSamples() async {
    final now = DateTime.now();
    if (_cleanedAt != null && now.difference(_cleanedAt!).inHours < 12) return;
    _cleanedAt = now;
    await _tracking.deleteLocationSamplesBefore(
      now.subtract(const Duration(days: 14)),
    );
  }

  // A "location update" after the user has moved 220 m (more for a rough
  // fix) since the day's last one. Trip cards list only some of them.
  Future<void> _recordLocationUpdate(Position p) async {
    final age = DateTime.now().difference(p.timestamp).abs();
    if (p.accuracy <= 0 || age > const Duration(minutes: 5)) return;
    // At a visit, its arrival card already says where the user is.
    if (_visit != null && _metresFrom(_visit!, p) <= _moveDistance) return;
    final at = p.timestamp.toUtc();
    final date = formatDateKey(at.toLocal());
    final minimum = math.max(_moveDistance, p.accuracy * 2);
    final previous = await _diary.getLatestTimelineLocation(date);
    final here = TimelineLocation(
      recordedAt: at,
      latitude: p.latitude,
      longitude: p.longitude,
    );
    if (previous != null && !here.isNewerMoveFrom(previous, minimum)) return;

    final saved = await _placeAt(p.latitude, p.longitude, savedOnly: true);
    final standingStill = p.speed >= 0 && p.speed < 0.5;
    final snapshotId = await _diary.saveAutomaticLocation(
      date,
      TimelineLocation(
        recordedAt: at,
        latitude: p.latitude,
        longitude: p.longitude,
        label:
            saved?[PlacesTable.nameColumn] as String? ??
            await _areaLabel(p.latitude, p.longitude),
      ),
      minimumMetres: minimum,
      accuracyMetres: standingStill ? p.accuracy : null,
      savedPlaceId: saved?[PlacesTable.id] as int?,
    );
    if (snapshotId == null) return;
    onTimelineChanged?.call();
    if (standingStill && saved == null) {
      _nameLater(
        _namer.nameSnapshot(snapshotId, p.latitude, p.longitude, p.accuracy),
      );
    }
  }

  // ---- Visits and trips ----

  // The single departure rule: one reading clearly outside the visit.
  Future<void> _checkVisit(Position p) async {
    final visit = _visit!;
    final distance = _metresFrom(visit, p);
    if (distance > math.max(_moveDistance, p.accuracy * 2)) {
      // After a long gap with no readings (a flight, or the phone was off)
      // the user left after the last reading here, not where they are now.
      final last = _last;
      final gap = last == null
          ? Duration.zero
          : p.timestamp.difference(last.timestamp);
      final leftFromLast =
          gap > const Duration(minutes: 10) &&
          _metresFrom(visit, last!) <= _moveDistance;
      await _leaveVisit(leftFromLast ? last : p);
      _startStay(p);
      return;
    }
    // Once per visit, a precise fix after a while there can find a better
    // name than the one from arriving.
    final visitId = visit[VisitsTable.id]! as int;
    final arrivedAt = DateTime.parse(visit[VisitsTable.arrivedAt]! as String);
    if (_refinedVisitId != visitId &&
        distance <= 80 &&
        p.accuracy > 0 &&
        p.accuracy <= 35 &&
        p.speed <= 2.5 &&
        p.timestamp.difference(arrivedAt) >= const Duration(minutes: 8)) {
      _refinedVisitId = visitId;
      _nameLater(_namePlace(visit[VisitsTable.placeId]! as int, p));
    }
  }

  Future<void> _leaveVisit(Position p) async {
    _promptTimer?.cancel();
    final visitId = _visit![VisitsTable.id]! as int;
    // Another tracker (the hourly worker) may have ended it already.
    _visit = await _tracking.getActiveVisit();
    if (_visit?[VisitsTable.id] != visitId) return;
    final placeId = _visit![VisitsTable.placeId]! as int;
    final place = await _tracking.getPlace(placeId);
    final label = _placeLabel(place);
    // The trip starts at the place itself, when the user set off: on foot
    // that's minutes before they got 220 m away.
    final leftAt = await _lastTimeNear(_visit!, p.timestamp) ?? p.timestamp;
    await _tracking.endVisit(visitId, leftAt);
    final tripId = await _tracking.addTrip(
      startedAt: leftAt,
      startVisitId: visitId,
    );
    _trip = await _tracking.getActiveTrip();
    await _diary.addTimelineItem(
      formatDateKey(leftAt.toLocal()),
      occurredAt: leftAt,
      textData: 'Left $label',
      mood: '',
      source: 'automatic',
      eventType: 'departure',
      locationSnapshotId: await _tracking.addLocationSnapshot(
        recordedAt: leftAt,
        latitude: (_visit![VisitsTable.latitude]! as num).toDouble(),
        longitude: (_visit![VisitsTable.longitude]! as num).toDouble(),
        locationLabel: label,
      ),
      placeId: placeId,
      visitId: visitId,
      tripId: tripId,
      weatherSnapshotId: await _recentWeatherId(p),
      confidence: (_visit![VisitsTable.confidence]! as num).toDouble(),
    );
    _visit = null;
    onTimelineChanged?.call();
  }

  // When the user set off from [visit]: the last reading near it where the
  // phone was still, up to 3 minutes before the last reading near it at all
  // (a walk across a big place shouldn't start the trip early).
  Future<DateTime?> _lastTimeNear(TrackingRow visit, DateTime until) async {
    final arrivedAt = DateTime.parse(visit[VisitsTable.arrivedAt]! as String);
    final hourBefore = until.subtract(const Duration(hours: 1));
    final samples = await _tracking.getLocationSamples(
      from: arrivedAt.isAfter(hourBefore) ? arrivedAt : hourBefore,
      to: until,
    );
    DateTime? lastNear;
    for (final sample in samples.reversed) {
      final near =
          (sample[LocationSamplesTable.accuracyMetres]! as num) <= 100 &&
          Geolocator.distanceBetween(
                (visit[VisitsTable.latitude]! as num).toDouble(),
                (visit[VisitsTable.longitude]! as num).toDouble(),
                (sample[LocationSamplesTable.latitude]! as num).toDouble(),
                (sample[LocationSamplesTable.longitude]! as num).toDouble(),
              ) <=
              _stayRadius;
      if (!near) continue;
      final at = DateTime.parse(
        sample[LocationSamplesTable.recordedAt]! as String,
      );
      lastNear ??= at;
      if (lastNear.difference(at) > const Duration(minutes: 3)) break;
      if ((sample[LocationSamplesTable.speedMetresSecond]! as num) < 0.5) {
        return at;
      }
    }
    return lastNear;
  }

  // A stay starts after 5 minutes within 120 m (1 minute within 30 m in
  // demo mode).
  Future<void> _checkStay(Position p) async {
    final stay = _stay;
    if (p.speed > 2.5) {
      _stayTimer?.cancel();
      _stay = null;
    } else if (stay == null ||
        _metres(stay.latitude, stay.longitude, p) > _stayCircle) {
      _startStay(p);
    } else {
      stay.add(p);
      if (p.timestamp.difference(stay.startedAt) >= _stayTime) {
        await _arrive(stay, p);
      }
    }
  }

  // The stream may go quiet while the phone is still, so a timer asks for one
  // more fix when the 5 minutes are up.
  void _startStay(Position p) {
    _stay = _Stay(p);
    _stayTimer?.cancel();
    _stayTimer = Timer(_stayTime, () async {
      try {
        _queue(
          await Geolocator.getCurrentPosition(
            locationSettings: await locationFixSettings(
              LocationAccuracy.medium,
              const Duration(seconds: 20),
            ),
          ),
        );
      } catch (_) {
        // The next streamed location tries again.
      }
    });
  }

  Future<void> _arrive(_Stay stay, Position p) async {
    _stayTimer?.cancel();
    _stay = null;
    final at = stay.arrivedAt;
    final known = await _placeAt(stay.latitude, stay.longitude);
    final isFirstVisit = known == null;
    final placeId =
        known?[PlacesTable.id] as int? ??
        await _tracking.addPlace(
          latitude: stay.latitude,
          longitude: stay.longitude,
          firstVisitedAt: at,
          name: await _areaLabel(stay.latitude, stay.longitude),
        );
    final place = known ?? await _tracking.getPlace(placeId);
    final label = _placeLabel(place);
    final visitId = await _tracking.addVisit(
      arrivedAt: at,
      latitude: stay.latitude,
      longitude: stay.longitude,
      confidence: stay.confidence,
      placeId: placeId,
      isFirstVisit: isFirstVisit,
    );
    _visit = await _tracking.getActiveVisit();
    final tripId = await _endTrip(stay, visitId);
    final date = formatDateKey(at.toLocal());
    // The arrival is dated back to when the user stopped, so an update
    // saved since then would show up after it.
    await _diary.deleteAutomaticLocationsSince(date, at);
    await _diary.addTimelineItem(
      date,
      occurredAt: at,
      textData: isFirstVisit
          ? 'Visited a new place near $label'
          : 'Arrived at $label',
      mood: '',
      source: 'automatic',
      eventType: isFirstVisit ? 'new_place' : 'arrival',
      locationSnapshotId: await _tracking.addLocationSnapshot(
        recordedAt: at,
        latitude: stay.latitude,
        longitude: stay.longitude,
        locationLabel: label,
        accuracyMetres: p.accuracy + _metres(stay.latitude, stay.longitude, p),
      ),
      placeId: placeId,
      visitId: visitId,
      tripId: tripId,
      weatherSnapshotId: await _recentWeatherId(p),
      confidence: stay.confidence,
    );
    onTimelineChanged?.call();
    _nameLater(_namePlace(placeId, p));
    _askForPhotoAt(
      // In a demo, only long enough for the place's name to arrive.
      _isDemo
          ? DateTime.now().add(const Duration(seconds: 20))
          : at.add(photoPromptWait),
    );
  }

  // Ends the open trip and works out how the user travelled: a flight or
  // train first, then the phone's motion sensor, then GPS speed.
  Future<int?> _endTrip(_Stay stay, int visitId) async {
    final trip = _trip;
    if (trip == null) return null;
    _trip = null;
    final id = trip[TripsTable.id]! as int;
    final from = DateTime.parse(trip[TripsTable.startedAt]! as String);
    final arrivedAt = stay.arrivedAt;
    final samples = await _tracking.getLocationSamples(
      from: from,
      to: arrivedAt,
    );
    final motionStart = await _tripMotionStart();
    final byMotion = motionStart == null
        ? null
        : await _tripMotion.transportForTrip(
            from: from,
            to: arrivedAt,
            enabledAt: motionStart,
          );
    final cycling =
        await _settings.getSetting(DiarySettingsKeys.cyclingDetection) ==
        'true';
    final bySpeed = classifyTripTransport(samples, cycling: cycling);
    // The motion sensor sometimes takes a bumpy car ride for a bike, but a
    // bike doesn't keep up with traffic. Cycling is also an opt-in setting.
    final transport =
        await _longTripTransport(trip, stay, visitId, samples) ??
        (byMotion == TripTransport.cycling &&
                (!cycling || bySpeed == TripTransport.driving)
            ? bySpeed
            : byMotion) ??
        bySpeed;
    final left = await _tracking.getVisit(
      trip[TripsTable.startVisitId]! as int,
    );
    await _tracking.endTrip(
      id,
      endedAt: arrivedAt,
      endVisitId: visitId,
      transportMode: transport.name,
      // The same number the trip's report shows.
      distanceMetres: TripReport.fromSamples(
        samples,
        start: from,
        end: arrivedAt,
        from: TimelineItem.mapPoint(
          left?[VisitsTable.latitude],
          left?[VisitsTable.longitude],
        ),
        to: LatLng(stay.latitude, stay.longitude),
      ).metres,
    );
    return id;
  }

  // A trip of 20 km or more may be a flight or a train: Google checks its
  // start, end and the places it paused for airports and railway stations.
  Future<TripTransport?> _longTripTransport(
    TrackingRow trip,
    _Stay stay,
    int endVisitId,
    List<TrackingRow> samples,
  ) async {
    final visit = await _tracking.getVisit(
      trip[TripsTable.startVisitId]! as int,
    );
    if (visit == null) return null;
    final TripPoint start = (
      latitude: (visit[VisitsTable.latitude]! as num).toDouble(),
      longitude: (visit[VisitsTable.longitude]! as num).toDouble(),
    );
    final TripPoint end = (latitude: stay.latitude, longitude: stay.longitude);
    final metres = Geolocator.distanceBetween(
      start.latitude,
      start.longitude,
      end.latitude,
      end.longitude,
    );
    if (metres < 20000) return null;
    final time = stay.arrivedAt.difference(
      DateTime.parse(trip[TripsTable.startedAt]! as String),
    );
    // A jump no plane could make: no flight, and no airports to look up.
    if (isLocationJump(metres: metres, time: time)) {
      _log('Long trip: ${(metres / 1000).round()} km, location jump');
      return null;
    }
    final points = [
      start,
      ...tripPauses(samples, [start, end]),
      end,
    ];
    final (:stops, :airports) = await _namer.transitStops(points);
    final transport = classifyLongTrip(
      metres: metres,
      time: time,
      stops: stops,
    );
    // A flight leaves from and lands at airports, whatever small business
    // near the terminal Google named the stops after.
    if (transport == TripTransport.flight && airports.isNotEmpty) {
      final end = await _tracking.getVisit(endVisitId);
      await _nameAirport(visit[VisitsTable.placeId], airports.first);
      await _nameAirport(end?[VisitsTable.placeId], airports.last);
    }
    _log(
      'Long trip: ${(metres / 1000).round()} km, stops=$stops, '
      '${transport?.name}',
    );
    return transport;
  }

  Future<void> _nameAirport(Object? placeId, String? name) async {
    if (placeId is! int || name == null) return;
    final airport = Neighbourhood(
      name: name,
      level: NeighbourhoodLevel.landmark,
      description: 'Airport',
    );
    if (await _tracking.savePlaceName(placeId, airport)) {
      onTimelineChanged?.call();
    }
  }

  // Names a stay with Google (or the area), unless the user saved the place
  // or it already has a landmark name. Uses a precise fix when it can.
  Future<bool> _namePlace(int placeId, Position p) async {
    final place = await _tracking.getPlace(placeId);
    final current = Neighbourhood.decode(place?[PlacesTable.neighbourhood]);
    if (place == null ||
        place[PlacesTable.isUserNamed] == 1 ||
        current?.isLandmark == true) {
      return false;
    }
    var fix = p;
    if (p.accuracy > 35) {
      try {
        final precise = await Geolocator.getCurrentPosition(
          locationSettings: await locationFixSettings(
            LocationAccuracy.high,
            const Duration(seconds: 10),
          ),
        );
        if (precise.accuracy < p.accuracy &&
            _metresFrom(place, precise) <= _stayRadius) {
          fix = precise;
        }
      } catch (_) {
        // The rough fix can still give the area.
      }
    }
    return _namer.namePlace(placeId, fix.latitude, fix.longitude, fix.accuracy);
  }

  void _nameLater(Future<bool> naming) => unawaited(
    naming.then((named) => named ? onTimelineChanged?.call() : null),
  );

  // The place at this spot. A place the user saved wins over one the app
  // recorded, even if that one is nearer.
  Future<TrackingRow?> _placeAt(
    double latitude,
    double longitude, {
    bool savedOnly = false,
  }) async {
    TrackingRow? best;
    var bestScore = double.infinity;
    for (final place in await _tracking.getPlacesNear(latitude, longitude)) {
      final saved = place[PlacesTable.isUserNamed] == 1;
      final distance = Geolocator.distanceBetween(
        latitude,
        longitude,
        (place[PlacesTable.latitude]! as num).toDouble(),
        (place[PlacesTable.longitude]! as num).toDouble(),
      );
      if (distance > (place[PlacesTable.radiusMetres]! as num)) continue;
      if (savedOnly && !saved) continue;
      final score = saved ? distance - 100000 : distance;
      if (score < bestScore) {
        best = place;
        bestScore = score;
      }
    }
    return best;
  }

  // ---- Weather ----

  /// Checks the weather now. Used when the app opens.
  Future<void> checkWeatherNow() {
    if (_positions == null) return Future.value();
    _processing = _processing.then((_) => _refreshWeather()).catchError((
      Object error,
    ) {
      _weatherFailedAt = DateTime.now();
      _log('Weather check failed', error);
      return false;
    });
    return _processing.whenComplete(_scheduleWeather);
  }

  /// One check from the hourly background worker. Returns false to retry.
  Future<bool> runScheduledCheck({bool ignoreHourlyLimit = false}) async {
    if (!Platform.isAndroid && !Platform.isIOS) return true;
    final setting = await _settings.getSetting(
      DiarySettingsKeys.automaticTracking,
    );
    if (setting == 'false') return true;
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      return true;
    }
    try {
      await _restoreState();
      return await _refreshWeather(force: ignoreHourlyLimit);
    } catch (error) {
      _log('Scheduled check failed', error);
      return false;
    }
  }

  // Next check: an hour after the last reading, 10 minutes after a failure,
  // or just after midnight for the new day's "Day started".
  void _scheduleWeather() {
    _weatherTimer?.cancel();
    if (_positions == null) return;
    final now = DateTime.now();
    final failedAt = _weatherFailedAt;
    _tracking.getLatestWeatherSnapshot().then((last) {
      final lastAt = DateTime.tryParse(
        last?[WeatherSnapshotsTable.retrievedAt] as String? ?? '',
      );
      var delay = failedAt != null
          ? _weatherRetry - now.difference(failedAt)
          : lastAt == null
          ? _weatherRetry
          : _weatherInterval - now.difference(lastAt);
      final midnight = DateTime(now.year, now.month, now.day + 1, 0, 0, 2);
      if (midnight.difference(now) < delay) delay = midnight.difference(now);
      if (delay.isNegative) delay = Duration.zero;
      _weatherTimer = Timer(delay, () => unawaited(checkWeatherNow()));
    });
  }

  // A fresh fix when possible, otherwise the phone's last known location.
  Future<bool> _refreshWeather({bool force = false}) async {
    Position? p;
    try {
      p = await Geolocator.getCurrentPosition(
        locationSettings: await locationFixSettings(
          LocationAccuracy.medium,
          const Duration(seconds: 20),
        ),
      );
      if (_visit != null) await _checkVisit(p);
      await _recordLocationUpdate(p);
    } catch (_) {
      p = await Geolocator.getLastKnownPosition(
        forceAndroidLocationManager: await useEmulatorGps,
      );
      final age = p == null ? null : DateTime.now().difference(p.timestamp);
      if (age == null || age > const Duration(hours: 24)) p = null;
    }
    if (p == null || p.accuracy > 2000) {
      _weatherFailedAt = DateTime.now();
      _log('No location for the weather');
      return false;
    }
    return _recordWeatherIfDue(p, force: force);
  }

  // Adds "Day started" once a day, then an hourly check-in (or "Weather
  // changed") when an hour has passed or the user is over 1 km away.
  Future<bool> _recordWeatherIfDue(Position p, {bool force = false}) async {
    final now = DateTime.now();
    final date = formatDateKey(now);
    final failedAt = _weatherFailedAt;
    if (!force &&
        failedAt != null &&
        now.difference(failedAt) < _weatherRetry) {
      return true;
    }
    final needsBaseline = !await _diary.hasTimelineEvent(date, 'day_baseline');
    final last = await _tracking.getLatestWeatherSnapshot();
    // On the move, weather is checked hourly; moving 1 km doesn't count.
    final near = _visit == null ? double.infinity : 1000.0;
    if (!force && !needsBaseline && _isRecentNear(last, p, near)) return true;

    try {
      final weather = await _weatherService.loadCurrent(
        latitude: p.latitude,
        longitude: p.longitude,
      );
      _weatherFailedAt = null;
      final weatherId = await _tracking.addWeatherSnapshot(
        weather,
        latitude: p.latitude,
        longitude: p.longitude,
        label: '${weather.condition}, ${weather.temperature.round()}°C',
      );
      final change = _weatherChange(last, weather);

      // Reuses the visit, or the day's last location when it's close by,
      // instead of saving the same spot again.
      final visit = _visit != null && _metresFrom(_visit!, p) <= _moveDistance
          ? _visit
          : null;
      int? snapshotId;
      if (visit == null) {
        final latest = await _diary.getLatestTimelineLocation(date);
        if (latest != null &&
            _metres(latest.latitude, latest.longitude, p) <= _moveDistance) {
          snapshotId = latest.snapshotId;
        } else {
          // "Day started" before any visit: a precise fix gets named by
          // Google like an arrival, so the card has the place's photo.
          final nameIt = needsBaseline && p.accuracy > 0 && p.accuracy <= 35;
          snapshotId = await _tracking.addLocationSnapshot(
            recordedAt: now,
            latitude: p.latitude,
            longitude: p.longitude,
            locationLabel: await _areaLabel(p.latitude, p.longitude),
            accuracyMetres: nameIt ? p.accuracy : null,
          );
          if (nameIt) {
            _nameLater(
              _namer.nameSnapshot(
                snapshotId,
                p.latitude,
                p.longitude,
                p.accuracy,
              ),
            );
          }
        }
      }
      // "Day started" takes the location's own time so it comes first.
      final fixAt = p.timestamp.toLocal();
      final useFixTime =
          needsBaseline &&
          formatDateKey(fixAt) == date &&
          now.difference(fixAt) < const Duration(minutes: 5);
      await _diary.addTimelineItem(
        date,
        occurredAt: useFixTime ? fixAt : now,
        textData: needsBaseline
            ? 'Recording your diary for today'
            : change ?? 'Hourly check-in',
        mood: '',
        source: 'automatic',
        eventType: needsBaseline
            ? 'day_baseline'
            : change != null
            ? 'weather'
            : 'hourly_checkin',
        locationSnapshotId: snapshotId,
        placeId: visit?[VisitsTable.placeId] as int?,
        visitId: visit?[VisitsTable.id] as int?,
        weatherSnapshotId: weatherId,
      );
      onTimelineChanged?.call();
      return true;
    } catch (error) {
      _weatherFailedAt = now;
      _log('Weather fetch failed', error);
      _scheduleWeather();
      return false;
    }
  }

  // "Weather changed from 24°C to 27°C", or null when nothing changed.
  String? _weatherChange(TrackingRow? last, OpenMeteoWeather weather) {
    final oldTemperature =
        (last?[WeatherSnapshotsTable.temperatureCelsius] as num?)?.round();
    final oldCode = (last?[WeatherSnapshotsTable.weatherCode] as num?)?.round();
    if (oldTemperature == null || oldCode == null) return null;
    final newTemperature = weather.temperature.round();
    if (oldTemperature != newTemperature) {
      return 'Weather changed from $oldTemperature°C to $newTemperature°C';
    }
    final oldCondition = OpenMeteoWeatherService.weatherLabel(oldCode);
    if (oldCondition == weather.condition) return null;
    return 'Weather changed from $oldCondition to ${weather.condition}';
  }

  // The last reading, when it's under an hour old and close to [p].
  Future<int?> _recentWeatherId(Position p) async {
    final last = await _tracking.getLatestWeatherSnapshot();
    return _isRecentNear(last, p, 1000)
        ? last![WeatherSnapshotsTable.id] as int
        : null;
  }

  bool _isRecentNear(TrackingRow? weather, Position p, double metres) {
    final at = DateTime.tryParse(
      weather?[WeatherSnapshotsTable.retrievedAt] as String? ?? '',
    );
    return at != null &&
        DateTime.now().difference(at) < _weatherInterval &&
        weather![WeatherSnapshotsTable.latitude] != null &&
        _metresFrom(weather, p) < metres;
  }

  // ---- Small helpers ----

  // "Indiranagar, Bengaluru" from the phone's address lookup.
  Future<String> _areaLabel(double latitude, double longitude) async {
    try {
      final place =
          (await Geocoding()
                  .placemarkFromCoordinates(latitude, longitude)
                  .timeout(const Duration(seconds: 4)))
              .firstOrNull;
      final parts = {
        for (final part in [place?.subLocality, place?.locality])
          if (part != null && part.trim().isNotEmpty) part.trim(),
      };
      if (parts.isNotEmpty) return parts.join(', ');
      final street = place?.street?.trim() ?? '';
      if (street.isNotEmpty && !_isHouseNumber(street)) return street;
    } catch (_) {
      // Offline: use the coordinates.
    }
    return '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';
  }

  String _placeLabel(TrackingRow? place) {
    final name = (place?[PlacesTable.nameColumn] as String? ?? '').trim();
    return name.isEmpty || _isHouseNumber(name) ? 'this place' : name;
  }

  bool _isHouseNumber(String text) => RegExp(r'^\d+[A-Za-z]?$').hasMatch(text);

  double _metres(double latitude, double longitude, Position p) =>
      Geolocator.distanceBetween(latitude, longitude, p.latitude, p.longitude);

  double _metresFrom(TrackingRow row, Position p) => _metres(
    (row['latitude']! as num).toDouble(),
    (row['longitude']! as num).toDouble(),
    p,
  );

  // ---- Photo prompts ----

  // A timer, because the location stream goes quiet while the phone is still.
  void _askForPhotoAt(DateTime time) {
    _promptTimer?.cancel();
    _promptTimer = Timer(time.difference(DateTime.now()), () {
      _processing = _processing.then((_) => _askForPhoto());
    });
  }

  // Suggests adding a photo once the stop has lasted long enough.
  Future<void> _askForPhoto() async {
    final visitId = _visit?[VisitsTable.id] as int?;
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (visitId == null || userId == null) return;
    try {
      if (!await _photoPromptsOn()) return;
      final now = DateTime.now();
      final stop = await _tracking.getPhotoPromptInfo(visitId, now);
      if (stop == null) return;
      DateTime? read(String column) =>
          DateTime.tryParse(stop[column] as String? ?? '');
      final name = Neighbourhood.decode(stop['neighbourhood']);
      final time = photoPromptTime(
        arrivedAt: read('arrived_at')!,
        lastVisit: read('last_visit'),
        name: name,
        isSavedPlace: stop['is_user_named'] == 1,
        askedToday: stop['asked_today']! as int,
        lastAsked: read('last_asked'),
        demo: _isDemo,
      );
      if (time == null) return _log('No photo prompt for this stop');
      if (time.isAfter(now)) return _askForPhotoAt(time);
      final cardId = stop['card_id']! as int;
      await _notifications.showPhotoPrompt(
        visitId: visitId,
        placeName: name?.name,
        userId: userId,
        dateKey: stop['entry_date']! as String,
        timelineItemId: cardId,
      );
      await _tracking.addPhotoPrompt(
        visitId: visitId,
        timelineItemId: cardId,
        shownAt: now,
      );
      _log('Photo prompt shown');
    } catch (error) {
      _log('Photo prompt failed', error);
    }
  }

  Future<bool> _photoPromptsOn() async =>
      await _settings.getSetting('notifications_enabled') == 'true' &&
      await _settings.getSetting(DiarySettingsKeys.photoPrompts) != 'false';

  void _log(String message, [Object? error]) =>
      unawaited(DiagnosticLogService.record('tracking', message, error: error));

  BackgroundTrackingStatus _emit(BackgroundTrackingStatus status) {
    if (currentStatus == status) return status;
    currentStatus = status;
    _log('Status changed to ${status.name}');
    onStatusChanged?.call(status);
    return status;
  }
}

// A possible stay: the average of the readings since the user stopped.
class _Stay {
  _Stay(Position p)
    : startedAt = p.timestamp.toUtc(),
      latitude = p.latitude,
      longitude = p.longitude {
    _checkStopped(p);
  }

  final DateTime startedAt;
  double latitude;
  double longitude;
  int count = 1;
  int _averaged = 1;

  // On foot the stay starts with the last steps of the walk, so the arrival
  // is the first reading that says the phone stopped moving.
  DateTime? _stoppedAt;
  DateTime get arrivedAt => _stoppedAt ?? startedAt;

  double get confidence => (0.55 + count * 0.08).clamp(0.55, 0.95);

  void add(Position p) {
    latitude = (latitude * _averaged + p.latitude) / (_averaged + 1);
    longitude = (longitude * _averaged + p.longitude) / (_averaged + 1);
    _averaged++;
    count++;
    _checkStopped(p);
  }

  // From the stop on, the place is the average of the still readings only.
  void _checkStopped(Position p) {
    if (_stoppedAt != null || p.speed < 0 || p.speed >= 0.5) return;
    _stoppedAt = p.timestamp.toUtc();
    latitude = p.latitude;
    longitude = p.longitude;
    _averaged = 1;
  }
}
