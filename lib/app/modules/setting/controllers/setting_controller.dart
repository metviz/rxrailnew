import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../../../notification_service.dart';

import '../../../services/crash_hotspots.dart';
import '../../../services/crossing_safety.dart';
import '../../../services/park_reminder.dart';
import '../../../services/test_logger.dart';
import '../../crossing/controllers/crossing_controller.dart';

class SettingController extends GetxController {
  late CrossingController crossingController;
  final runInBackground = false.obs;
  // Warnings Section
  final RxBool isWarningsEnabled = true.obs;
  final RxDouble warningDistance = 200.0.obs; // in meters
  final RxBool isCrashHotspotsEnabled = false.obs;
  final RxBool isParkReminderEnabled = false.obs;
  final RxBool isStallAlertEnabled = true.obs;
  /// Name of the car picked for the park reminder; empty = auto-detect.
  final RxString carBluetoothName = ''.obs;
  /// Hotspots to draw on the map; empty while the toggle is off.
  final RxList<Hotspot> crashHotspots = <Hotspot>[].obs;

  // Warning Method Section
  final RxBool isWarningSoundEnabled = true.obs;
  final RxBool isVibrationEnabled = true.obs;

  // Location Section
  final RxBool isLocationPermissionGranted = false.obs;
  final RxBool isLocationPermissionLoading = false.obs;

  // Distance Unit
  final RxString distanceUnit = 'miles'.obs;

  @override
  void onInit() async {
    super.onInit();
    await _loadPreferences();
    _checkLocationPermissionStatus();
  }

  @override
  void onReady() {
    super.onReady();
    // Refresh offline-map flags (hasOfflineMap / hasPartialDownload) from
    // SharedPreferences each time the Settings page opens so Resume /
    // Re-download buttons always reflect the actual on-disk state — not
    // a stale RxBool left over from a prior CrossingController init.
    crossingController.checkOfflineMapAvailability();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    isWarningsEnabled.value = prefs.getBool('isWarningsEnabled') ?? true;
    warningDistance.value = (prefs.getDouble('warningDistance') ?? 200.0).clamp(100.0, 500.0);
    isCrashHotspotsEnabled.value =
        prefs.getBool(kCrashHotspotsEnabledKey) ?? false;
    isParkReminderEnabled.value =
        prefs.getBool(kParkReminderEnabledKey) ?? false;
    carBluetoothName.value = prefs.getString(kCarNameKey) ?? '';
    isStallAlertEnabled.value = prefs.getBool(kStallAlertEnabledKey) ?? true;
    await _syncCrashHotspots();
    isWarningSoundEnabled.value = prefs.getBool('isWarningSoundEnabled') ?? true;
    isVibrationEnabled.value = prefs.getBool('isVibrationEnabled') ?? true;
    distanceUnit.value = prefs.getString('distanceUnit') ?? 'miles';
  }

  Future<void> _savePreferences() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isWarningsEnabled', isWarningsEnabled.value);
    await prefs.setDouble('warningDistance', warningDistance.value);
    await prefs.setBool(kCrashHotspotsEnabledKey, isCrashHotspotsEnabled.value);
    await prefs.setBool(kParkReminderEnabledKey, isParkReminderEnabled.value);
    await prefs.setBool(kStallAlertEnabledKey, isStallAlertEnabled.value);
    await prefs.setBool('isWarningSoundEnabled', isWarningSoundEnabled.value);
    await prefs.setBool('isVibrationEnabled', isVibrationEnabled.value);
    await prefs.setString('distanceUnit', distanceUnit.value);
  }

  Future<void> _checkLocationPermissionStatus() async {
    final status = await Geolocator.checkPermission();
    isLocationPermissionGranted.value = status == LocationPermission.always;
  }

  Future<void> requestLocationPermission() async {
    isLocationPermissionLoading.value = true;

    try {
      var status = await Geolocator.checkPermission();

      if (status == LocationPermission.denied) {
        status = await Geolocator.requestPermission();
      }

      if (status == LocationPermission.deniedForever) {
        Get.snackbar(
          'Permission Required',
          'Location permission is permanently denied. Please enable it in app settings.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.red,
          colorText: Colors.white,
        );
        isLocationPermissionGranted.value = false;
        return;
      }

      if (status == LocationPermission.whileInUse) {
        // Show dialog to explain why background permission is needed
        await Get.defaultDialog(
          title: 'Background Permission Needed',
          middleText: "To keep the app working properly, please allow background location access. Tap 'Allow all the time' when asked, or enable it in your device settings",
          textConfirm: 'Open Settings',
          textCancel: 'Cancel',
          confirmTextColor: Colors.white,
          onConfirm: () async {
            Get.back(); // close dialog
            await Geolocator.openAppSettings();
          },
        );

        status = await Geolocator.checkPermission(); // Check again after returning
      }

      isLocationPermissionGranted.value = status == LocationPermission.always;

      if (isLocationPermissionGranted.value) {
        Get.snackbar(
          'Success',
          'Location permission granted',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.green,
          colorText: Colors.white,
        );
      }
    } catch (e) {
      Get.snackbar(
        'Error',
        'Failed to request location permission: $e',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    } finally {
      isLocationPermissionLoading.value = false;
      await _savePreferences();
    }
  }


  void toggleWarnings(bool value) {
    isWarningsEnabled.value = value;
    if (!value) {
      isWarningSoundEnabled.value = false;
      isVibrationEnabled.value = false;
    }
    _savePreferences();
  }

  /// Re-reads the map's hotspot list, e.g. after a state download.
  Future<void> refreshCrashHotspots() => _syncCrashHotspots();

  Future<void> _syncCrashHotspots() async {
    try {
      crashHotspots.value = isCrashHotspotsEnabled.value
          ? await CrashHotspots.load()
          : const [];
    } catch (e) {
      await TestLogger.log('⚠️ crash hotspots failed to load: $e', tag: 'UI');
    }
  }

  void toggleCrashHotspots(bool value) {
    isCrashHotspotsEnabled.value = value;
    _syncCrashHotspots();
    _savePreferences();
  }

  void toggleStallAlert(bool value) {
    isStallAlertEnabled.value = value;
    _savePreferences();
  }

  /// Posts a sample stall alert so the alarm and tap-to-dial can be tried
  /// without stopping on a crossing. 555-0100 is a fictional number; the
  /// dialer opens with it filled in and nothing is called.
  Future<void> sendTestStallAlert() => NotificationService()
      .notificationsPlugin
      .show(
        kStallNotificationId,
        kStallTitle,
        'TEST. ${stallBody('TEST', '8005550100')}',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'railwaycrossingalerts',
            'Railway Crossing Alerts',
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
        payload: stallDialUri('8005550100'),
      );

  void toggleParkReminder(bool value) {
    isParkReminderEnabled.value = value;
    _savePreferences();
    // Lets a car-Bluetooth disconnect trigger the reminder at once; if
    // denied it still fires from the GPS timer.
    if (value && GetPlatform.isAndroid) Permission.bluetoothConnect.request();
  }

  /// Paired Bluetooth devices as (name, address); empty if the permission
  /// is denied or Bluetooth is off.
  Future<List<({String name, String address})>> pairedBluetoothDevices() async {
    // iOS does not let apps list paired devices; the GPS timer covers it.
    if (!GetPlatform.isAndroid) return [];
    try {
      await Permission.bluetoothConnect.request();
      final raw = await const MethodChannel('com.rxrail.app/oem_survival')
          .invokeListMethod<Map<dynamic, dynamic>>('getPairedBluetoothDevices');
      return [
        for (final d in raw ?? const <Map<dynamic, dynamic>>[])
          (name: d['name'] as String, address: d['address'] as String),
      ];
    } catch (e) {
      await TestLogger.log('⚠️ paired devices failed: $e', tag: 'UI');
      return [];
    }
  }

  /// Picks the car whose disconnect means "parked"; null = auto-detect.
  Future<void> setCarBluetooth(({String name, String address})? car) async {
    final prefs = await SharedPreferences.getInstance();
    if (car == null) {
      await prefs.remove(kCarAddressKey);
      await prefs.remove(kCarNameKey);
    } else {
      await prefs.setString(kCarAddressKey, car.address);
      await prefs.setString(kCarNameKey, car.name);
    }
    carBluetoothName.value = car?.name ?? '';
  }

  void updateWarningDistance(double value) {
    warningDistance.value = value;
    _savePreferences();
  }

  void toggleWarningSound(bool value) {
    isWarningSoundEnabled.value = value;
    _savePreferences();
  }

  void toggleVibration(bool value) {
    isVibrationEnabled.value = value;
    _savePreferences();
  }

  void updateDistanceUnit(String value) {
    distanceUnit.value = value;
    _savePreferences();
  }

  // ── Test Logs ──────────────────────────────────────────────────────────────
  final RxString logFileSize = '…'.obs;
  final RxString logFilePath = ''.obs;

  Future<void> refreshLogInfo() async {
    logFilePath.value = TestLogger.filePath ?? 'No log file yet';
    logFileSize.value = await TestLogger.fileSize();
  }

  void copyAdbCommand() {
    final path = TestLogger.filePath;
    if (path == null) return;
    // Strip the filename — pull the whole directory so all log files come over
    final dir = path.substring(0, path.lastIndexOf('/'));
    final cmd = 'adb pull $dir/ .';
    Clipboard.setData(ClipboardData(text: cmd));
    Get.snackbar(
      'Copied',
      'ADB command copied to clipboard',
      snackPosition: SnackPosition.BOTTOM,
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> clearLogs() async {
    await TestLogger.clearAll();
    await refreshLogInfo();
    Get.snackbar(
      'Logs cleared',
      'All test log files deleted',
      snackPosition: SnackPosition.BOTTOM,
    );
  }
}