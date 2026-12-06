// Stalled-on-tracks detection and warning-device advice for a crossing.
// Pure functions; the background isolate feeds them (see _checkStall).

/// SharedPreferences key for the settings toggle. On by default.
const String kStallAlertEnabledKey = 'isStallAlertEnabled';

/// Within this distance of the FRA crossing point the vehicle counts as on
/// the tracks. Small on purpose: the phone in the first car waiting at the
/// stop line is roughly 7 m from the point (line ~4.5 m before the nearest
/// rail, phone ~2 m behind the bumper) and must not alert.
// ponytail: point + radius. FRA points can be several metres off and a wide
// multi-track crossing is bigger than this, so some real stalls are missed;
// GPS alone cannot do better. Tune from the STALL log lines.
const double kStallRadius = 4.0;

/// Fixes worse than this cannot tell "on the tracks" from "at the stop line".
/// Not lower: the S26 reports 6 m even when parked, and a gate no fix can
/// pass turns the alert off. 2026-12-05 drives: 84% of fixes were <= 7 m,
/// nearly all the rest 10 m.
const double kStallMaxAccuracy = 7.0;

/// Continuous time inside [kStallRadius] before alerting. A car crossing at
/// walking pace clears 20 m in under 15 s.
const Duration kStallHold = Duration(seconds: 15);

/// Only a vehicle can stall: the dwell must start this soon after a
/// driving-speed fix. Keeps pedestrians at the crossing quiet.
const Duration kStallDriveWindow = Duration(seconds: 120);

/// Past this the visit is over and the alert re-arms.
const double kStallExitRadius = 30.0;

const int kStallNotificationId = 7276;
const String kStallTitle = '🚨 Stopped on the tracks?';
const String kStallSpeech =
    'Warning. You may be stopped on railroad tracks. If your vehicle is '
    'stuck, get everyone out and away from the tracks, then call the '
    'emergency number on the blue sign.';

typedef StallState = ({String? key, DateTime? since, bool fired});
const StallState kStallIdle = (key: null, since: null, fired: false);

/// One tick for the nearest crossing [key] at [distance] metres. Fires once
/// per visit, after [kStallHold] continuously on the tracks.
({StallState state, bool fire}) stallTick(
    StallState state, String key, double distance, double accuracy,
    DateTime now,
    {DateTime? lastDriving}) {
  if (distance > kStallExitRadius) return (state: kStallIdle, fire: false);
  if (key != state.key) state = (key: key, since: null, fired: false);
  if (distance > kStallRadius || accuracy > kStallMaxAccuracy) {
    // Between the radii: the dwell restarts, but a fired visit stays fired.
    return (state: (key: key, since: null, fired: state.fired), fire: false);
  }
  if (state.fired) return (state: state, fire: false);
  var since = state.since;
  if (since == null) {
    if (lastDriving == null ||
        now.difference(lastDriving) > kStallDriveWindow) {
      return (state: state, fire: false);
    }
    since = now;
  }
  final fire = now.difference(since) >= kStallHold;
  return (state: (key: key, since: since, fired: fire), fire: fire);
}

/// Body of the stall notification. [ens] is the railroad's emergency number
/// from the FRA inventory; without one the advice is 911.
String stallBody(String crossingId, String? ens) {
  final call = stallDialUri(ens) == null
      ? 'call 911'
      : 'call the railroad at $ens (tap to dial) or 911';
  return 'If stuck: get everyone out and away from the tracks, then $call. '
      'Crossing ID $crossingId.';
}

/// tel: URI for the notification tap, or null when [ens] is not a number.
String? stallDialUri(String? ens) {
  final digits = (ens ?? '').replaceAll(RegExp(r'\D'), '');
  return digits.length >= 10 ? 'tel:$digits' : null;
}

/// Extra sentence(s) for the crossing-ahead alert from the cached FRA row
/// (see crossingRow). Missing fields claim nothing: rows cached before
/// these fields existed stay silent rather than wrongly say "no gates".
String crossingAdvice(Map<String, dynamic> c) => [
      if (c['gates'] == '0' && c['fl'] == '0' && c['mfl'] == '0')
        'No gates or lights. Look both ways.',
      if (c['wb'] != null && c['wb'] != '0')
        'Trains may not sound their horn here.',
    ].join(' ');
