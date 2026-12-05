// "Check for kids, pets and belongings" reminder when the car is parked.

/// SharedPreferences key for the settings toggle. Off by default.
const String kParkReminderEnabledKey = 'isParkReminderEnabled';

/// At or above this (~18 km/h) the user is driving.
const double kParkDrivingSpeed = 5.0;

/// Time without a driving-speed fix before the car counts as parked. Long
/// enough to sit out most red lights; tune from field logs.
// ponytail: speed + timer only, so a 90 s jam or GPS dropout also fires.
// Car-Bluetooth disconnect or activity recognition is the upgrade path.
const Duration kParkDelay = Duration(seconds: 90);

const int kParkReminderNotificationId = 7275;
const String kParkReminderTitle = 'Parked? Look before you lock';
const String kParkReminderBody = 'Check for kids, pets and belongings.';

/// Park-detection state: the last driving-speed fix (null = no drive yet)
/// and whether its reminder has already fired.
typedef ParkState = ({DateTime? lastDriving, bool fired});

const ParkState kParkIdle = (lastDriving: null, fired: false);

/// Without a driving fix for this long, a car-Bluetooth disconnect means
/// parked. Rides out a mid-drive Bluetooth glitch: the next driving fix
/// lands first.
const Duration kParkBluetoothDelay = Duration(seconds: 10);

/// Epoch ms of the last car-Bluetooth disconnect, written by
/// CarBluetoothReceiver.kt.
const String kCarDisconnectKey = 'carBtDisconnectedMs';

/// The car picked in Settings (MAC address, display name); unset means
/// auto-detect by device class. Read by CarBluetoothReceiver.kt.
const String kCarAddressKey = 'carBtAddress';
const String kCarNameKey = 'carBtName';

/// One tick of park detection; fires once per trip. [speed] and [fixTime]
/// describe the latest fix, which may be old: fixes stop arriving once the
/// car stops, so the timer keeps replaying the last one. [carDisconnect]
/// is the last car-Bluetooth disconnect, which fires sooner than the timer.
({ParkState state, bool fire}) parkTick(
    ParkState state, double speed, DateTime fixTime, DateTime now,
    {DateTime? carDisconnect}) {
  final last = state.lastDriving;
  if (speed >= kParkDrivingSpeed && (last == null || fixTime.isAfter(last))) {
    state = (lastDriving: fixTime, fired: false);
  }
  final driving = state.lastDriving;
  if (state.fired || driving == null) return (state: state, fire: false);
  final stopped = now.difference(driving);
  final viaBluetooth = carDisconnect != null &&
      carDisconnect.isAfter(driving) &&
      stopped >= kParkBluetoothDelay;
  if (!viaBluetooth && stopped < kParkDelay) {
    return (state: state, fire: false);
  }
  return (state: (lastDriving: driving, fired: true), fire: true);
}
