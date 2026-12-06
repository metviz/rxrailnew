import 'package:flutter_test/flutter_test.dart';
import 'package:RXrail/app/services/park_reminder.dart';

void main() {
  final t0 = DateTime(2026, 12, 5, 12);
  DateTime at(int s) => t0.add(Duration(seconds: s));
  final delay = kParkDelay.inSeconds;

  test('never fires without a drive', () {
    final r = parkTick(kParkIdle, 0, t0, at(600));
    expect(r.fire, isFalse);
    expect(r.state, kParkIdle);
  });

  test('fires once, kParkDelay after the last driving fix', () {
    var r = parkTick(kParkIdle, 15, t0, t0);
    expect(r.fire, isFalse);
    // Stopped: the same stale fix keeps coming back from the timer.
    r = parkTick(r.state, 15, t0, at(delay - 1));
    expect(r.fire, isFalse);
    r = parkTick(r.state, 15, t0, at(delay));
    expect(r.fire, isTrue);
    expect(r.via, 'timer');
    r = parkTick(r.state, 15, t0, at(delay + 5));
    expect(r.fire, isFalse, reason: 'stale driving fix must not re-arm');
  });

  test('a red light shorter than the delay does not fire', () {
    var r = parkTick(kParkIdle, 15, t0, t0);
    r = parkTick(r.state, 0, at(60), at(60));
    expect(r.fire, isFalse);
    r = parkTick(r.state, 12, at(70), at(70));
    r = parkTick(r.state, 12, at(70), at(70 + delay - 1));
    expect(r.fire, isFalse);
  });

  test('car Bluetooth disconnect fires 10 s after the last driving fix', () {
    var r = parkTick(kParkIdle, 15, t0, t0);
    r = parkTick(r.state, 15, t0, at(9), carDisconnect: at(8));
    expect(r.fire, isFalse);
    r = parkTick(r.state, 15, t0, at(10), carDisconnect: at(8));
    expect(r.fire, isTrue);
    expect(r.via, 'bluetooth');
    r = parkTick(r.state, 15, t0, at(delay), carDisconnect: at(8));
    expect(r.fire, isFalse, reason: 'timer must not fire a second reminder');
  });

  test('ignores a disconnect from before the drive or mid-drive', () {
    var r = parkTick(kParkIdle, 15, t0, at(30), carDisconnect: at(-500));
    expect(r.fire, isFalse);
    // Glitch at 40 s, still driving at 45 s.
    r = parkTick(r.state, 15, at(45), at(60), carDisconnect: at(40));
    expect(r.fire, isFalse);
  });

  test('a connected car holds the timer until it disconnects', () {
    // Connected before the trip; an older disconnect from the last trip.
    final c = at(-600), d = at(-3000);
    var r = parkTick(kParkIdle, 15, t0, at(delay + 30),
        carConnect: c, carDisconnect: d);
    expect(r.fire, isFalse, reason: 'long red light, car still connected');
    r = parkTick(r.state, 15, t0, at(delay + 40),
        carConnect: c, carDisconnect: at(delay + 38));
    expect(r.fire, isTrue);
    expect(r.via, 'bluetooth');
  });

  test('a car that never disconnects still fires at the cap', () {
    var r = parkTick(kParkIdle, 15, t0, at(299), carConnect: at(-600));
    expect(r.fire, isFalse);
    r = parkTick(r.state, 15, t0, at(300), carConnect: at(-600));
    expect(r.via, 'timer-connected');
  });

  test('re-arms on the next drive', () {
    var r = parkTick(kParkIdle, 15, t0, at(delay));
    expect(r.fire, isTrue);
    r = parkTick(r.state, 15, at(1000), at(1000));
    expect(r.fire, isFalse);
    r = parkTick(r.state, 0, at(1010), at(1000 + delay));
    expect(r.fire, isTrue);
  });

  test('re-parking within 60 s of a reminder does not remind again', () {
    var r = parkTick(kParkIdle, 15, t0, at(delay));
    expect(r.fire, isTrue);
    // Field log 2026-12-05: one 8 m/s fix 12 s after the reminder.
    r = parkTick(r.state, 8, at(delay + 12), at(delay + 12));
    r = parkTick(r.state, 0, at(delay + 30), at(delay + 12 + delay));
    expect(r.fire, isFalse);
    // Still driving a minute on: that is a new trip.
    r = parkTick(r.state, 15, at(delay + 60), at(delay + 60));
    r = parkTick(r.state, 15, at(delay + 60), at(delay + 60 + delay));
    expect(r.fire, isTrue);
  });

  /// Replays (seconds, m/s) fixes after a driving fix at t0, ticking every
  /// 5 s the way the timer does. Returns whether any tick fired.
  bool replay(List<(int, double)> fixes, {required int until}) {
    var r = parkTick(kParkIdle, 15, t0, t0);
    var fired = false;
    var i = 0;
    var fix = (0, 15.0);
    for (var s = 5; s <= until; s += 5) {
      while (i < fixes.length && fixes[i].$1 <= s) {
        fix = fixes[i++];
      }
      r = parkTick(r.state, fix.$2, at(fix.$1), at(s));
      fired = fired || r.fire;
    }
    return fired;
  }

  test('crawling in a queue is not parked', () {
    // Field log 2026-12-06 12:23-12:25: 150 s at 1.5-4.2 m/s fired a
    // reminder 15 s before the car drove off.
    expect(
        replay([
          (10, 2.2), (20, 4.0), (35, 2.1), (46, 3.0), (57, 1.6), (70, 2.1),
          (85, 2.7), (95, 1.8), (115, 1.8), (131, 1.5), (142, 4.2), (155, 2.1),
          (165, 6.8),
        ], until: 170),
        isFalse);
  });

  test('walking away from the parked car still reminds', () {
    expect(
        replay([for (var s = 10; s <= delay; s += 10) (s, 1.4)],
            until: delay),
        isTrue);
  });

  test('a crawl does not start a trip', () {
    var r = parkTick(kParkIdle, 3, t0, t0);
    r = parkTick(r.state, 3, t0, at(delay));
    expect(r.fire, isFalse);
  });
}
