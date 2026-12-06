// "Check for kids, pets and belongings" reminder when the car is parked.

/// SharedPreferences key for the settings toggle. Off by default.
const String kParkReminderEnabledKey = 'isParkReminderEnabled';

/// At or above this (~18 km/h) the user is driving.
const double kParkDrivingSpeed = 5.0;

/// Mid-trip, a fix at or above this still counts as the car moving, so a
/// crawl (queue, car park, drive-through) does not run the park timer down.
/// Field log 2026-12-06: two reminders fired after 150 s at 1.5-4.2 m/s,
/// seconds before the car drove off.
// ponytail: not lower. Walking away from the car is ~1.4 m/s and must not
// hold the reminder back; a crawl that never tops this still fires.
const double kParkCrawlSpeed = 2.5;

/// Time without a moving fix before the car counts as parked, when no car
/// Bluetooth says otherwise. 90 s fired at a 119 s stop at a light (field
/// log 2026-12-05); tune from further logs.
// ponytail: speed + timer only, so a longer jam or a GPS dropout also fires.
// Activity recognition is the upgrade path for cars without Bluetooth.
const Duration kParkDelay = Duration(seconds: 150);

/// After a reminder, driving fixes this soon do not start a new trip:
/// shuffling the car into another space must not remind twice.
const Duration kReparkWindow = Duration(seconds: 60);

const int kParkReminderNotificationId = 7275;
const String kParkReminderTitle = 'Parked? Look before you lock';
const String kParkReminderBody = 'Check for kids, pets and belongings.';

/// Park-detection state: the last fix with the car moving (null = no drive
/// yet; see [kParkCrawlSpeed])
/// and when its reminder fired (null = not yet).
typedef ParkState = ({DateTime? lastDriving, DateTime? firedAt});

const ParkState kParkIdle = (lastDriving: null, firedAt: null);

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
  final firedAt = state.firedAt;
  // A trip starts at driving speed; once under way a crawl keeps it going.
  final midTrip = last != null && firedAt == null;
  if (speed >= (midTrip ? kParkCrawlSpeed : kParkDrivingSpeed) &&
      (last == null || fixTime.isAfter(last)) &&
      (firedAt == null || fixTime.difference(firedAt) >= kReparkWindow)) {
    state = (lastDriving: fixTime, firedAt: null);
  }
  final driving = state.lastDriving;
  if (state.firedAt != null || driving == null) {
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
  return (state: (lastDriving: driving, firedAt: now), fire: true, via: via);
}
