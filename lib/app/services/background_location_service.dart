import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter_foreground_task/flutter_foreground_task.dart'
    hide NotificationVisibility;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:developer' as dev;
import 'package:RXrail/app/services/crash_hotspots.dart';
import 'package:RXrail/app/services/park_reminder.dart';
import 'package:RXrail/app/services/crossing_cache_service.dart';
import 'package:RXrail/app/services/crossing_safety.dart';
import 'package:RXrail/app/services/background_watchdog_service.dart';
import 'package:RXrail/app/services/geofence_safety_net_service.dart';
import 'package:RXrail/app/services/test_logger.dart';

class BackgroundLocationService extends GetxService {
  static const String _lastPositionKey = 'last_position';
  static const String _isServiceRunningKey = 'is_service_running';
  static const int _repeatIntervalMs = 5000;
  static const int _serviceId = 257;

  final isRunning = false.obs;
  final Rxn<Position> currentPosition = Rxn<Position>();

  // Callback for location updates
  Function(Position)? onLocationUpdate;
  StreamSubscription<dynamic>? _receivePortSubscription;

  void _startReceivePort() {
    final port = FlutterForegroundTask.receivePort;
    if (port == null) {
      dev.log('⚠️ FlutterForegroundTask.receivePort is null — location updates will not be received');
      return;
    }
    _receivePortSubscription = port.listen((data) {
      if (data is Map && data['type'] == 'location') {
        try {
          final position = Position(
            latitude: (data['latitude'] as num).toDouble(),
            longitude: (data['longitude'] as num).toDouble(),
            accuracy: (data['accuracy'] as num).toDouble(),
            altitude: (data['altitude'] as num? ?? 0).toDouble(),
            heading: (data['heading'] as num? ?? 0).toDouble(),
            speed: (data['speed'] as num? ?? 0).toDouble(),
            timestamp: DateTime.fromMillisecondsSinceEpoch(data['timestamp'] as int),
            speedAccuracy: 0.0,
            altitudeAccuracy: 0.0,
            headingAccuracy: 0.0,
          );
          currentPosition.value = position;
          onLocationUpdate?.call(position);
          // P3 — keep the OS geofence ring centered on the user as they move
          // (self-throttled; cheap no-op most fixes).
          unawaited(GeofenceSafetyNetService.maybeSyncFromMovement(
            position.latitude,
            position.longitude,
          ));
        } catch (e) {
          dev.log('Error parsing location from task: $e');
        }
      }
    });
  }

  @override
  void onInit() {
    super.onInit();
    TestLogger.init(tag: 'MAIN');
    _initForegroundTask();
    _startReceivePort();
    _checkIfServiceWasRunning();
  }

  Future<void> _checkIfServiceWasRunning() async {
    final prefs = await SharedPreferences.getInstance();
    final wasRunning = prefs.getBool(_isServiceRunningKey) ?? false;

    if (wasRunning) {
      await startBackgroundTracking();
    }
  }

  void _initForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'railway_crossing_location',
        channelName: 'Railway Crossing Location Tracking',
        channelDescription: 'Continuous location tracking for railway crossing alerts',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: true,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(_repeatIntervalMs),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
  }

  Future<bool> startBackgroundTracking() async {
    try {
      // The offline-map download re-inits the plugin with its own options.
      _initForegroundTask();
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        TestLogger.log('❌ Location permission denied', tag: 'MAIN');
        return false;
      }

      final result = await FlutterForegroundTask.startService(
        serviceId: _serviceId,
        notificationTitle: 'RXrail Active',
        notificationText: 'Monitoring for railway crossings',
        notificationButtons: [
          const NotificationButton(id: 'stop_tracking', text: 'Stop Tracking'),
        ],
        callback: startLocationTracking,
      );

      if (result is ServiceRequestSuccess) {
        isRunning.value = true;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_isServiceRunningKey, true);
        // P2 — arm the watchdog so a frozen/killed service gets resurrected.
        await BackgroundWatchdogService.start();
        TestLogger.log('✅ Background location service started', tag: 'MAIN');
        return true;
      }

      return false;
    } catch (e) {
      TestLogger.log('❌ Error starting background service: $e', tag: 'MAIN');
      return false;
    }
  }

  Future<bool> stopBackgroundTracking() async {
    try {
      final result = await FlutterForegroundTask.stopService();

      if (result is ServiceRequestSuccess) {
        isRunning.value = false;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_isServiceRunningKey, false);
        // P2 — disarm the watchdog so it stops trying to restart the service.
        await BackgroundWatchdogService.stop();
        // P3 — tear down the OS geofences so they can't wake the app after the
        // user has explicitly turned tracking off.
        await GeofenceSafetyNetService.clear();
        TestLogger.log('✅ Background location service stopped', tag: 'MAIN');
      }

      return result is ServiceRequestSuccess;
    } catch (e) {
      TestLogger.log('❌ Error stopping background service: $e', tag: 'MAIN');
      return false;
    }
  }

  Future<Position?> getLastKnownPosition() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final positionJson = prefs.getString(_lastPositionKey);

      if (positionJson != null) {
        final data = jsonDecode(positionJson);
        return Position(
          latitude: (data['latitude'] as num).toDouble(),
          longitude: (data['longitude'] as num).toDouble(),
          accuracy: (data['accuracy'] as num).toDouble(),
          altitude: (data['altitude'] as num? ?? 0).toDouble(),
          heading: 0.0,
          speed: 0.0,
          timestamp: DateTime.fromMillisecondsSinceEpoch(data['timestamp'] as int),
          speedAccuracy: 0.0,
          altitudeAccuracy: 0.0,
          headingAccuracy: 0.0,
        );
      }
    } catch (e) {
      dev.log('Error loading last position: $e');
    }
    return null;
  }

  @override
  void onClose() {
    _receivePortSubscription?.cancel();
    unawaited(stopBackgroundTracking());
    super.onClose();
  }
}

// ── Top-level constants ────────────────────────────────────────────────────────
const String _kLastPositionKey = 'last_position';
const int _kDistanceFilterMeters = 10;

/// Returns distance in meters between two lat/lng points.
double _haversineDistanceMeters(
  double lat1, double lon1,
  double lat2, double lon2,
) {
  const r = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt((1 - a).clamp(0.0, 1.0)));
}

/// Initial bearing (degrees, 0-360) from point 1 to point 2.
double bearingDegrees(double lat1, double lon1, double lat2, double lon2) {
  final phi1 = lat1 * math.pi / 180;
  final phi2 = lat2 * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180;
  final y = math.sin(dLon) * math.cos(phi2);
  final x = math.cos(phi1) * math.sin(phi2) -
      math.sin(phi1) * math.cos(phi2) * math.cos(dLon);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// Minimum speed at which GPS heading is trustworthy enough to gate on.
const double _kHeadingGateMinSpeed = 3.0; // m/s (~11 km/h)

/// Half-angle of the "ahead" cone. Wide enough for curved approaches,
/// narrow enough to reject a track running alongside the road (90°).
const double _kAheadHalfAngle = 60.0;

/// True when the crossing lies roughly ahead of the direction of travel.
/// Below driving speed (or without a heading) everything passes — walking
/// users get the alert regardless of orientation.
bool isCrossingAhead(Position position, double lat, double lng) {
  if (position.speed < _kHeadingGateMinSpeed) return true;
  final heading = position.heading;
  if (heading.isNaN || heading < 0) return true;
  final bearing =
      bearingDegrees(position.latitude, position.longitude, lat, lng);
  final diff = ((bearing - heading + 540) % 360) - 180;
  return diff.abs() <= _kAheadHalfAngle;
}

/// Within this distance of a crossing already alerted this visit, another
/// crossing counts as the same alert: FRA duplicate rows and adjacent tracks
/// (S26 10-22: 244168T sits 85 m past 946853A; it alerted at 17 m, 5 s after
/// the first — noise). Farther apart it is a separate crossing and alerts
/// as soon as it is in range and ahead, not when it finally becomes nearest.
const double _kClusterRadius = 150.0;

/// Identity is id + coordinates: FRA reuses some crossing ids for distinct
/// locations (904436A appears at two spots 1.4 km apart).
typedef CrossingPoint = ({String key, double lat, double lng});
typedef InRangeCrossing = ({CrossingPoint c, double distance, bool ahead});

/// Decides this tick's alert. [alerted] holds crossings already alerted (or
/// absorbed) this visit. Returns the crossing to alert, if any, and every
/// crossing to mark alerted — the alert itself plus its cluster.
({InRangeCrossing? alert, List<CrossingPoint> consumed}) pickAlert(
  List<InRangeCrossing> inRange,
  Iterable<CrossingPoint> alerted,
) {
  bool near(CrossingPoint a, CrossingPoint b) =>
      _haversineDistanceMeters(a.lat, a.lng, b.lat, b.lng) <= _kClusterRadius;

  final alertedKeys = {for (final a in alerted) a.key};
  final consumed = <CrossingPoint>[];
  final fresh = <InRangeCrossing>[];
  for (final x in inRange) {
    if (alertedKeys.contains(x.c.key)) continue;
    if (alerted.any((a) => near(a, x.c))) {
      consumed.add(x.c);
    } else {
      fresh.add(x);
    }
  }

  InRangeCrossing? best;
  for (final x in fresh) {
    if (x.ahead && (best == null || x.distance < best.distance)) best = x;
  }
  if (best != null) {
    consumed.addAll(fresh.where((x) => near(x.c, best!.c)).map((x) => x.c));
  }
  return (alert: best, consumed: consumed);
}

/// Fire a high-priority crossing alert from within the background isolate.
/// [payload] reaches the UI isolate when the notification is tapped
/// (NotificationService dials a tel: payload).
Future<void> _showCrossingAlert(
  FlutterLocalNotificationsPlugin plugin,
  int notifId,
  String title,
  String body, {
  String? payload,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final soundEnabled = prefs.getBool('isWarningSoundEnabled') ?? true;
  final vibrationEnabled = prefs.getBool('isVibrationEnabled') ?? true;

  // Android 8+ locks sound/vibration on a NotificationChannel at creation
  // time; later mutations via AndroidNotificationDetails are ignored. Route
  // through one of four pre-configured channels so the user's toggles take
  // effect on the next alert.
  //
  // `_v2` channels use the ALARM audio usage: the notification stream is
  // muted whenever the phone is in vibrate/silent mode (S26 field logs:
  // 18 alerts fired, none audible, ringer=VIBRATE) and is not routed to a
  // car head unit. The alarm stream ignores ringer mode and plays over
  // Bluetooth A2DP.
  final String channelId;
  final String channelName;
  if (soundEnabled && vibrationEnabled) {
    channelId = 'railway_crossing_sound_vibe_v2';
    channelName = 'Railway Crossings (Sound + Vibration)';
  } else if (soundEnabled) {
    channelId = 'railway_crossing_sound_v2';
    channelName = 'Railway Crossings (Sound)';
  } else if (vibrationEnabled) {
    channelId = 'railway_crossing_vibe_v2';
    channelName = 'Railway Crossings (Vibration)';
  } else {
    channelId = 'railway_crossing_silent_v2';
    channelName = 'Railway Crossings (Silent)';
  }

  final androidDetails = AndroidNotificationDetails(
    channelId,
    channelName,
    channelDescription: 'High priority alerts for nearby railway crossings',
    importance: Importance.high,
    priority: Priority.high,
    audioAttributesUsage: AudioAttributesUsage.alarm,
    // DND / Samsung Driving & Sleep modes let alarm-category notifications
    // through by default; uncategorised ones are silenced.
    category: AndroidNotificationCategory.alarm,
    visibility: NotificationVisibility.public,
    enableLights: true,
    enableVibration: vibrationEnabled,
    playSound: soundEnabled,
    autoCancel: true,
    icon: '@mipmap/ic_launcher',
    // Expandable: the advice / stall instructions run past one line.
    styleInformation: BigTextStyleInformation(body),
  );

  await plugin.show(
    notifId,
    title,
    body,
    NotificationDetails(
      android: androidDetails,
      // ponytail: follows the mute switch. Sounding through silent mode
      // needs Apple's Critical Alerts entitlement (by application).
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentSound: soundEnabled,
        interruptionLevel: InterruptionLevel.timeSensitive,
      ),
    ),
    payload: payload,
  );
}

/// Advisory notice for a crash-prone place. Its own default-importance
/// channel, not the alarm one: a statistical hazard must not sound like a
/// train, and the user can mute it without touching crossing alerts.
/// Heads-up, audible park reminder. Own channel: Android locks a channel's
/// sound and importance at creation.
Future<void> _showParkReminder(FlutterLocalNotificationsPlugin plugin) async {
  await plugin.show(
    kParkReminderNotificationId,
    kParkReminderTitle,
    kParkReminderBody,
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'park_reminder_v1',
        'Park Reminder',
        channelDescription:
            'Reminder to check for kids, pets and belongings after parking',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        visibility: NotificationVisibility.public,
        autoCancel: true,
        icon: '@mipmap/ic_launcher',
      ),
    ),
  );
}

Future<void> _showHotspotAlert(
    FlutterLocalNotificationsPlugin plugin, Hotspot spot) async {
  await plugin.show(
    hotspotKey(spot).hashCode.abs(),
    'High-crash area ahead',
    spot.label,
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'crash_hotspot_v1',
        'Crash Hotspots',
        channelDescription: 'Advisory notices for crash-prone road locations',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        visibility: NotificationVisibility.public,
        autoCancel: true,
        timeoutAfter: 60000,
        icon: '@mipmap/ic_launcher',
      ),
    ),
  );
}

// ── Background isolate entry point ─────────────────────────────────────────────
@pragma('vm:entry-point')
void startLocationTracking() {
  FlutterForegroundTask.setTaskHandler(LocationTaskHandler());
}

class LocationTaskHandler extends TaskHandler {
  StreamSubscription<Position>? _positionStream;

  // Crossings alerted (or absorbed into an alert's cluster) this visit,
  // keyed by id@lat,lng. One audible alert per approach: with 2, the GPS
  // path and the 5-s timer fired the second ~2 s after the first and
  // Android muted it as a rapid repeat. Departure hysteresis (past
  // threshold*1.2) removes the entry, so re-passing later re-arms it.
  final Map<String, CrossingPoint> _alerted = {};
  final Map<String, int> _activeNotifIds = {};

  final FlutterLocalNotificationsPlugin _notifPlugin =
      FlutterLocalNotificationsPlugin();
  bool _notifInitialized = false;
  // Spoken alert on the navigation-guidance stream: not muted by ringer
  // mode, routed to the car head unit, ducks music (Waze-style).
  // Constructed in onStart: the FlutterTts constructor registers a method
  // channel handler, which needs the isolate's ServicesBinding — not yet
  // initialised when the TaskHandler itself is built (crashed the FGS
  // isolate at startup with "Null check operator used on a null value").
  FlutterTts? _tts;

  Position? _lastPosition;
  DateTime? _lastFraFetch;
  bool _checkInProgress = false;
  static const String _kLastFraFetchKey = 'bg_last_fra_fetch';

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await TestLogger.init(tag: 'BG');
    await TestLogger.log('🚀 Location tracking started', tag: 'BG');
    // Restore persisted throttle timestamp so restarts don't bypass the 30-min limit
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLastFraFetchKey);
    if (raw != null) _lastFraFetch = DateTime.tryParse(raw);

    // iOS has no foreground service: the app stays awake in the background
    // only while this stream asks for background location updates.
    final locationSettings = Platform.isIOS
        ? AppleSettings(
            accuracy: LocationAccuracy.best,
            distanceFilter: _kDistanceFilterMeters,
            activityType: ActivityType.automotiveNavigation,
            pauseLocationUpdatesAutomatically: false,
            allowBackgroundLocationUpdates: true,
            showBackgroundLocationIndicator: true,
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.best,
            distanceFilter: _kDistanceFilterMeters,
          );

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    // iOS: initialize throws without Darwin settings. Permission is asked
    // by the UI isolate (NotificationService), never from here.
    await _notifPlugin.initialize(const InitializationSettings(
      android: androidInit,
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    ));
    _notifInitialized = true;
    try {
      final tts = FlutterTts();
      if (Platform.isIOS) {
        // Playback category speaks with the mute switch on and in the
        // background (needs the "audio" background mode); ducks music.
        await tts.setSharedInstance(true);
        await tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [IosTextToSpeechAudioCategoryOptions.duckOthers],
          IosTextToSpeechAudioMode.voicePrompt,
        );
      } else {
        await tts.setAudioAttributesForNavigation();
      }
      await tts.setSpeechRate(0.5);
      _tts = tts;
      await TestLogger.log('🔊 TTS ready (navigation stream)', tag: 'BG');
    } catch (e) {
      await TestLogger.log('⚠️ TTS init failed: $e', tag: 'BG');
    }

    _positionStream = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(
      (Position position) async {
        _lastPosition = position;
        await _savePositionToPrefs(position);
        FlutterForegroundTask.sendDataToMain({
          'type': 'location',
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracy': position.accuracy,
          'altitude': position.altitude,
          'heading': position.heading,
          'speed': position.speed,
          'timestamp': position.timestamp.millisecondsSinceEpoch,
        });
        // Check proximity on every GPS fix, not just on the repeat timer.
        // At driving speed (~60 km/h = 17 m/s) the 5 s timer fires every
        // ~85 m — a crossing zone could be entered and exited between ticks.
        // Guard against concurrent executions (GPS fixes can arrive faster
        // than _checkProximity completes at highway speed).
        if (_checkInProgress) return;
        _checkInProgress = true;
        _checkProximity(source: 'GPS').whenComplete(() => _checkInProgress = false);
      },
      onError: (error) {
        TestLogger.log('❌ Location stream error: $error', tag: 'BG');
      },
    );
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    if (_checkInProgress) return;
    _checkInProgress = true;
    _checkProximity(source: 'TIMER').whenComplete(() => _checkInProgress = false);
  }

  /// Voice alert; honours the warning-sound toggle. Never throws into the
  /// proximity tick — a TTS failure must not cost the visual alert.
  ParkState _parkState = kParkIdle;

  /// Park reminder (opt-in). Independent of the warnings toggle and the
  /// accuracy gate; never throws into the crossing check.
  Future<void> _checkParked(Position position, String source) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      DateTime? carConnect, carDisconnect;
      // Only mid-trip: the reload is disk IO on every 5 s tick.
      if (_parkState.lastDriving != null && _parkState.firedAt == null) {
        await prefs.reload();
        DateTime? at(String key) {
          final ms = prefs.getInt(key);
          return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
        }

        carConnect = at(kCarConnectKey);
        carDisconnect = at(kCarDisconnectKey);
      }
      final now = DateTime.now();
      final r = parkTick(_parkState, position.speed, position.timestamp, now,
          carConnect: carConnect, carDisconnect: carDisconnect);
      _parkState = r.state;
      if (!r.fire) return;
      // Written by the UI isolate; see _checkHotspots.
      await prefs.reload();
      if (!(prefs.getBool(kParkReminderEnabledKey) ?? false)) return;
      await TestLogger.log(
        '[$source] 🅿️ PARKED — reminder via=${r.via} '
        'stopped=${now.difference(r.state.lastDriving!).inSeconds}s',
        tag: 'BG',
      );
      if (_notifInitialized) await _showParkReminder(_notifPlugin);
      await _speak('Parked. $kParkReminderBody', source);
    } catch (e) {
      await TestLogger.log('[$source] ⚠️ park check failed: $e', tag: 'BG');
    }
  }

  // Hotspot key -> last alert time; see kHotspotCooldown.
  final Map<String, DateTime> _hotspotAlerted = {};

  /// Crash-hotspot advisory (opt-in). Independent of the crossing check and
  /// never throws into it.
  Future<void> _checkHotspots(Position position, String source) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // The toggle is written by the UI isolate; this isolate's cache
      // would otherwise keep the value from service start.
      await prefs.reload();
      if (!(prefs.getBool(kCrashHotspotsEnabledKey) ?? false)) return;
      final now = DateTime.now();
      final spot = pickHotspot(
          position, await CrashHotspots.load(), _hotspotAlerted, now);
      if (spot == null) return;
      _hotspotAlerted[hotspotKey(spot)] = now;
      await TestLogger.log(
        '[$source] 🚧 HOTSPOT — ${spot.label} '
        '(spd=${position.speed.toStringAsFixed(1)}m/s '
        'hdg=${position.heading.round()})',
        tag: 'BG',
      );
      if (_notifInitialized) await _showHotspotAlert(_notifPlugin, spot);
      await _speak('High crash area ahead, ${spot.label.toLowerCase()}', source);
    } catch (e) {
      await TestLogger.log('[$source] ⚠️ hotspot check failed: $e', tag: 'BG');
    }
  }

  Future<void> _speakAlert(
      String street, double distance, String advice, String source) async {
    final where = street.trim().isEmpty || street == 'Railway Crossing'
        ? ''
        : ' at ${street.toLowerCase()}';
    await _speak(
        'Railway crossing ahead$where, ${distance.round()} meters. $advice',
        source);
  }

  StallState _stallState = kStallIdle;

  /// Stalled-on-tracks alert for the nearest crossing. Never throws into
  /// the crossing check.
  Future<void> _checkStall(Map<String, dynamic> crossing, double distance,
      Position position, String source) async {
    try {
      final id = crossing['crossingid'] as String;
      final r = stallTick(
          _stallState, id, distance, position.accuracy, DateTime.now(),
          lastDriving: _parkState.lastDriving);
      _stallState = r.state;
      if (distance <= kStallRadius && position.accuracy > kStallMaxAccuracy) {
        // For tuning the gate: how often it hides a fix on the tracks.
        await TestLogger.log(
            '[$source] stall: fix rejected for accuracy — $id '
            '${distance.toStringAsFixed(1)}m acc=${position.accuracy.round()}m '
            '> ${kStallMaxAccuracy.round()}m',
            tag: 'BG');
      }
      if (!r.fire) return;
      // Written by the UI isolate; see _checkHotspots.
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (!(prefs.getBool(kStallAlertEnabledKey) ?? true)) return;
      // The timer replays the last fix while no new one arrives, which is
      // the same whether the car is stationary or GPS dropped out mid-
      // crossing. Confirm with a fresh fix; on failure the dwell restarts.
      final fresh = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.best,
              timeLimit: Duration(seconds: 5)));
      final lat = double.parse(crossing['latitude'] as String);
      final lng = double.parse(crossing['longitude'] as String);
      final d = _haversineDistanceMeters(
          fresh.latitude, fresh.longitude, lat, lng);
      if (d > kStallRadius || fresh.accuracy > kStallMaxAccuracy) {
        _stallState = kStallIdle;
        await TestLogger.log(
            '[$source] stall not confirmed: $id fresh=${d.round()}m '
            'acc=${fresh.accuracy.round()}m',
            tag: 'BG');
        return;
      }
      final ens = crossing['ens'] as String?;
      await TestLogger.log(
          '[$source] 🚨 STALL — $id ${d.toStringAsFixed(1)}m '
          'acc=${fresh.accuracy.round()}m ens=${ens ?? 'none'}',
          tag: 'BG');
      if (_notifInitialized) {
        await _showCrossingAlert(_notifPlugin, kStallNotificationId,
            kStallTitle, stallBody(id, ens),
            payload: stallDialUri(ens));
      }
      await _speak(kStallSpeech, source);
    } catch (e) {
      _stallState = kStallIdle;
      await TestLogger.log('[$source] ⚠️ stall check failed: $e', tag: 'BG');
    }
  }

  Future<void> _speak(String text, String source) async {
    final tts = _tts;
    if (tts == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('isWarningSoundEnabled') ?? true)) return;
    try {
      await tts.stop();
      await tts.speak(text, focus: true);
    } catch (e) {
      await TestLogger.log('[$source] ⚠️ TTS failed: $e', tag: 'BG');
    }
  }

  Future<void> _checkProximity({String source = 'TIMER'}) async {
    try {
      // 1. Resolve position
      Position? position = _lastPosition;
      if (position == null) {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_kLastPositionKey);
        if (raw != null) {
          try {
            final data = jsonDecode(raw) as Map<String, dynamic>;
            position = Position(
              latitude: (data['latitude'] as num).toDouble(),
              longitude: (data['longitude'] as num).toDouble(),
              accuracy: (data['accuracy'] as num? ?? 0).toDouble(),
              altitude: 0.0,
              heading: 0.0,
              speed: 0.0,
              timestamp: DateTime.fromMillisecondsSinceEpoch(
                  data['timestamp'] as int),
              speedAccuracy: 0.0,
              altitudeAccuracy: 0.0,
              headingAccuracy: 0.0,
            );
            // Reject stale saved fixes to avoid false alerts near a
            // previously-visited crossing after service kill / reboot.
            final age = DateTime.now().difference(position.timestamp);
            if (age > const Duration(seconds: 60)) {
              await TestLogger.log(
                '[$source] saved position is ${age.inSeconds}s old — skipping',
                tag: 'BG',
              );
              return;
            }
            await TestLogger.log(
              '[$source] using saved position '
              '${position.latitude.toStringAsFixed(5)}, '
              '${position.longitude.toStringAsFixed(5)} '
              '(${age.inSeconds}s old)',
              tag: 'BG',
            );
          } catch (_) {}
        }
        if (position == null) {
          await TestLogger.log('[$source] no position yet — skipping', tag: 'BG');
          return;
        }
      }

      await _checkParked(position, source);

      // 2. Accuracy gate — skip noisy fixes
      if (position.accuracy > 50) {
        await TestLogger.log(
          '[$source] accuracy=${position.accuracy.round()}m > 50m — skipping',
          tag: 'BG',
        );
        return;
      }

      // 3. Load settings
      final settings = await CrossingCacheService.loadWarningSettings();
      if (!settings.enabled) return;

      await _checkHotspots(position, source);

      // 4. Load crossings — fetch from FRA if cache is empty OR if the
      // user has driven far from the centre of the last bbox fetch.
      // Without this, a 25 km drive (Apex → Raleigh) leaves the user in
      // an area whose crossings were never cached, and no alert fires
      // even when right next to a tracked crossing.
      List<Map<String, dynamic>> crossings =
          await CrossingCacheService.loadCrossings();
      bool forceRefetch = false;
      final prefs = await SharedPreferences.getInstance();
      final lastLat = prefs.getDouble('bg_last_fetch_lat');
      final lastLng = prefs.getDouble('bg_last_fetch_lng');
      if (lastLat != null && lastLng != null) {
        final drift = _haversineDistanceMeters(
            position.latitude, position.longitude, lastLat, lastLng);
        // 15 km — leaves ~10 km of bbox slack so the user can keep moving
        // for a few more minutes before the next refetch is needed. This
        // also overrides the 30-minute throttle when the user has driven
        // out of coverage, so they don't drive a whole half-hour with the
        // wrong crossing set loaded.
        if (drift > 15000) {
          await TestLogger.log(
              '[$source] cache drift ${(drift / 1000).toStringAsFixed(1)} km — refetching',
              tag: 'BG');
          forceRefetch = true;
          _lastFraFetch = null; // bypass 30-min throttle
        }
      }
      if (crossings.isEmpty || forceRefetch) {
        crossings = await _fetchAndCacheCrossings(position);
        if (crossings.isEmpty) {
          // No signal (or throttled): fall back to the whole-state list
          // saved with the offline map.
          crossings = await OfflineCrossings.near(
              position.latitude, position.longitude);
          if (crossings.isNotEmpty) {
            await CrossingCacheService.saveCrossings(crossings);
            await prefs.setDouble('bg_last_fetch_lat', position.latitude);
            await prefs.setDouble('bg_last_fetch_lng', position.longitude);
            await TestLogger.log(
                '[$source] loaded ${crossings.length} crossings from '
                'offline state cache',
                tag: 'BG');
          }
        }
        if (crossings.isEmpty) {
          await TestLogger.log('[$source] no cached crossings', tag: 'BG');
          return;
        }
      }

      final double threshold = settings.distanceMeters;
      final Set<String> stillNear = {};
      // Track the closest crossing this tick so the summary line tells us
      // whether the user was anywhere near one — silent "checked N" logs
      // were hiding the answer to "did the user actually pass a crossing?".
      double nearestDist = double.infinity;
      String nearestId = '';
      String nearestStreet = '';
      Map<String, dynamic>? nearest;
      // Rows carrying the FRA safety fields; 0 means the cache predates them.
      int withSafety = 0;
      final List<InRangeCrossing> inRange = [];
      final Map<String, Map<String, dynamic>> rows = {};
      int gated = 0;

      for (final crossing in crossings) {
        final id = crossing['crossingid'] as String? ?? '';
        if (id.isEmpty) continue;
        final lat = double.tryParse(crossing['latitude'] as String? ?? '') ?? 0;
        final lng =
            double.tryParse(crossing['longitude'] as String? ?? '') ?? 0;
        final street = crossing['street'] as String? ?? 'Railway Crossing';
        if (lat == 0 || lng == 0) continue;
        if (crossing.containsKey('gates')) withSafety++;

        final distance = _haversineDistanceMeters(
          position.latitude, position.longitude, lat, lng,
        );

        if (distance < nearestDist) {
          nearestDist = distance;
          nearestId = id;
          nearestStreet = street;
          nearest = crossing;
        }

        // Hysteresis: keep the notification alive until the user is past
        // 1.2x the alert threshold. 2x kept the alert lingering ~30 s past
        // the crossing at highway speed; 1.2x clears it within ~5 s.
        final key = '$id@$lat,$lng';
        if (distance <= threshold * 1.2) stillNear.add(key);

        if (distance <= threshold) {
          // Heading gate: at driving speed only crossings roughly ahead
          // count. Rejects crossings on a parallel track/spur beside the
          // road (S26 logs: alerts at 173-211m for spurs never crossed).
          final ahead = isCrossingAhead(position, lat, lng);
          if (!ahead) gated++;
          inRange.add((c: (key: key, lat: lat, lng: lng), distance: distance, ahead: ahead));
          rows[key] = crossing;
        }
      }

      // One alert per cluster (duplicate FRA rows, adjacent tracks):
      // pickAlert absorbs crossings near one already alerted.
      final pick = pickAlert(inRange, _alerted.values);
      for (final c in pick.consumed) {
        _alerted[c.key] = c;
      }
      final best = pick.alert;
      if (best != null) {
        final row = rows[best.c.key]!;
        final bestStreet = row['street'] as String? ?? 'Railway Crossing';
        final advice = crossingAdvice(row);
        await TestLogger.log(
          '[$source] 🔔 ALERT — $bestStreet ${best.distance.round()}m '
          '(acc=${position.accuracy.round()}m spd=${position.speed.toStringAsFixed(1)}m/s '
          'hdg=${position.heading.round()} consumed=${pick.consumed.length} '
          'advice="$advice")',
          tag: 'BG',
        );
        if (_notifInitialized) {
          final notifId = best.c.key.hashCode.abs();
          final distanceText = best.distance < 1000
              ? '${best.distance.round()}m away'
              : '${(best.distance / 1000).toStringAsFixed(1)}km away';
          await _showCrossingAlert(_notifPlugin, notifId,
              '⚠️ Railway Crossing Ahead',
              '$bestStreet — $distanceText. $advice'.trim());
          _activeNotifIds[best.c.key] = notifId;
          await _speakAlert(bestStreet, best.distance, advice, source);
        } else {
          await TestLogger.log(
            '[$source] ⚠️ alert SUPPRESSED: _notifInitialized=false',
            tag: 'BG',
          );
        }
      } else if (pick.consumed.isNotEmpty) {
        await TestLogger.log(
          '[$source] 🔕 clustered ${pick.consumed.length} crossing(s) '
          'with an alert already given',
          tag: 'BG',
        );
      }

      if (nearest != null) {
        await _checkStall(nearest, nearestDist, position, source);
      }

      // 5. Hysteresis — cancel notifications when user departs
      final departed =
          _alerted.keys.where((id) => !stillNear.contains(id)).toList();
      for (final id in departed) {
        final notifId = _activeNotifIds.remove(id);
        _alerted.remove(id);
        if (notifId != null) {
          try {
            await _notifPlugin.cancel(notifId);
            await TestLogger.log('[$source] 🔕 departed crossing $id', tag: 'BG');
          } catch (e) {
            await TestLogger.log(
                '[$source] ⚠️ cancel failed for $id: $e', tag: 'BG');
          }
        }
      }

      final nearestText = nearestDist.isFinite
          ? 'nearest=${nearestDist.round()}m ($nearestId $nearestStreet)'
          : 'nearest=∞';
      await TestLogger.log(
        '[$source] checked ${crossings.length} crossings '
        'safety=$withSafety '
        'threshold=${threshold.round()}m '
        '$nearestText '
        'pos=${position.latitude.toStringAsFixed(5)},${position.longitude.toStringAsFixed(5)} '
        'acc=${position.accuracy.round()}m '
        'spd=${position.speed.toStringAsFixed(1)}m/s '
        'hdg=${position.heading.round()} gated=$gated '
        'notifInit=$_notifInitialized',
        tag: 'BG',
      );
    } catch (e) {
      await TestLogger.log('[$source] ❌ error: $e', tag: 'BG');
    }
  }

  // Fetch at-grade crossings from FRA API when cache is empty.
  // Throttled to once per 30 minutes to avoid hammering the API.
  Future<List<Map<String, dynamic>>> _fetchAndCacheCrossings(
      Position position) async {
    final now = DateTime.now();
    if (_lastFraFetch != null &&
        now.difference(_lastFraFetch!).inMinutes < 30) {
      return [];
    }
    // Set before attempt so failures don't cause hammering every 5 seconds.
    // Persisted to SharedPreferences so the throttle survives service restarts.
    _lastFraFetch = now;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLastFraFetchKey, now.toIso8601String());
    // Record fetch center so _checkProximity can detect "user has driven
    // out of the last cached bbox" and trigger a refetch.
    await prefs.setDouble('bg_last_fetch_lat', position.latitude);
    await prefs.setDouble('bg_last_fetch_lng', position.longitude);
    try {
      // Stream the body via Client().send() so we can apply a generous read
      // timeout independent of header timeout — http.get's single timeout
      // covers the full request/response lifecycle and was getting tripped
      // on slow cellular connections, leaving us with a half-read body.
      final crossings = <Map<String, dynamic>>[];
      final client = http.Client();
      try {
        for (var page = 0; page < kFraMaxPages; page++) {
          final streamed = await client
              .send(http.Request('GET',
                  fraCrossingsUri(position.latitude, position.longitude,
                      page: page)))
              .timeout(const Duration(seconds: 30));
          if (streamed.statusCode != 200) {
            final preview =
                await streamed.stream.bytesToString().timeout(
                    const Duration(seconds: 5),
                    onTimeout: () => '');
            await TestLogger.log(
                '[BG] FRA fetch failed: ${streamed.statusCode} — '
                '${preview.length > 200 ? preview.substring(0, 200) : preview}',
                tag: 'BG');
            return [];
          }
          final body = await streamed.stream
              .bytesToString()
              .timeout(const Duration(seconds: 45));
          final data = jsonDecode(body) as List<dynamic>;
          for (final e in data) {
            final row = crossingRow(e);
            if (row != null) crossings.add(row);
          }
          if (data.length < kFraPageSize) break;
        }
      } finally {
        client.close();
      }

      await CrossingCacheService.saveCrossings(crossings);
      await TestLogger.log(
          '[BG] fetched ${crossings.length} crossings from FRA', tag: 'BG');
      return crossings;
    } catch (e) {
      await TestLogger.log('[BG] FRA fetch error: $e', tag: 'BG');
      return [];
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await TestLogger.log(
      '🛑 Location tracking stopped (isTimeout=$isTimeout)',
      tag: 'BG',
    );
    await _positionStream?.cancel();
    _positionStream = null;

    // Mark "service should auto-restart on next opportunity" so the MAIN
    // isolate's BackgroundLocationService.onInit detects it via the
    // existing _isServiceRunningKey check and re-starts the service the
    // next time the app boots. Without this, an Android-killed service
    // stays dead until the user manually re-toggles tracking — which is
    // exactly what we saw in field tests (no alerts after the service
    // died mid-drive).
    try {
      // Mirror BackgroundLocationService._isServiceRunningKey — string
      // literal because that field is private to the MAIN-isolate class.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('is_service_running', true);
    } catch (_) {}
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'stop_tracking') {
      FlutterForegroundTask.stopService();
    }
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp('/');
  }

  Future<void> _savePositionToPrefs(Position position) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final positionJson = jsonEncode({
        'latitude': position.latitude,
        'longitude': position.longitude,
        'accuracy': position.accuracy,
        'altitude': position.altitude,
        'timestamp': position.timestamp.millisecondsSinceEpoch,
      });
      await prefs.setString(_kLastPositionKey, positionJson);
    } catch (e) {
      dev.log('Error saving position: $e');
    }
  }
}
