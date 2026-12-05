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

/// While the car's Bluetooth is still connected a stop is a red light, not
/// parking, so the timer waits for the disconnect, up to this long.
// ponytail: the cap covers a missed disconnect broadcast (Bluetooth switched
// off mid-trip). Query the live connection state if it ever misfires.
const Duration kParkConnectedCap = Duration(minutes: 5);

/// Epoch ms of the last car-Bluetooth connect and disconnect, written by
/// CarBluetoothReceiver.kt.
const String kCarConnectKey = 'carBtConnectedMs';
const String kCarDisconnectKey = 'carBtDisconnectedMs';

/// The car picked in Settings (MAC address, display name); unset means
/// auto-detect by device class. Read by CarBluetoothReceiver.kt.
const String kCarAddressKey = 'carBtAddress';
const String kCarNameKey = 'carBtName';

/// One tick of park detection; fires once per trip, with [via] naming the
/// trigger. [speed] and [fixTime] describe the latest fix, which may be old:
/// fixes stop arriving once the car stops, so the timer keeps replaying the
/// last one. [carConnect] and [carDisconnect] are the car's last Bluetooth
/// events: a disconnect fires sooner than the timer, and a car that is still
/// connected holds the timer back.
({ParkState state, bool fire, String? via}) parkTick(
    ParkState state, double speed, DateTime fixTime, DateTime now,
    {DateTime? carConnect, DateTime? carDisconnect}) {
  final last = state.lastDriving;
  if (speed >= kParkDrivingSpeed && (last == null || fixTime.isAfter(last))) {
    state = (lastDriving: fixTime, fired: false);
  }
  final driving = state.lastDriving;
  if (state.fired || driving == null) {
    return (state: state, fire: false, via: null);
  }
  final stopped = now.difference(driving);
  final connected = carConnect != null &&
      (carDisconnect == null || carConnect.isAfter(carDisconnect));
  String? via;
  if (connected) {
    if (stopped >= kParkConnectedCap) via = 'timer-connected';
  } else if (carDisconnect != null &&
      carDisconnect.isAfter(driving) &&
      stopped >= kParkBluetoothDelay) {
    via = 'bluetooth';
  } else if (stopped >= kParkDelay) {
    via = 'timer';
  }
  if (via == null) return (state: state, fire: false, via: null);
  return (state: (lastDriving: driving, fired: true), fire: true, via: via);
}
