import 'package:flutter_test/flutter_test.dart';
import 'package:RXrail/app/services/crossing_cache_service.dart';
import 'package:RXrail/app/services/crossing_safety.dart';

void main() {
  final t0 = DateTime(2026, 12, 5, 12);
  DateTime at(int s) => t0.add(Duration(seconds: s));
  final hold = kStallHold.inSeconds;

  /// Replays [distances], one per 5 s tick, after a driving fix at t0.
  /// Returns the tick indexes that fired.
  List<int> run(List<double> distances,
      {double accuracy = 5, bool drove = true}) {
    var s = kStallIdle;
    final fired = <int>[];
    for (var i = 0; i < distances.length; i++) {
      final r = stallTick(s, 'X', distances[i], accuracy, at(5 + i * 5),
          lastDriving: drove ? t0 : null);
      s = r.state;
      if (r.fire) fired.add(i);
    }
    return fired;
  }

  test('driving across the tracks never fires', () {
    expect(run([40, 8, 45, 200]), isEmpty);
  });

  test('stopped on the tracks fires once after the hold', () {
    final ticks = hold ~/ 5; // dwell starts at tick 0
    expect(run(List.filled(ticks + 6, 3.0)), [ticks]);
  });

  test('waiting at the stop line, 7 m out, never fires', () {
    expect(run(List.filled(40, 7.0)), isEmpty);
  });

  test('a poor fix does not count as on the tracks', () {
    expect(run(List.filled(10, 3.0), accuracy: 12), isEmpty);
  });

  test('accuracy gate: a 7 m fix counts, an 8 m fix does not', () {
    expect(kStallMaxAccuracy, 7.0);
    final stall = List.filled(hold ~/ 5 + 1, 3.0);
    expect(run(stall, accuracy: 7).length, 1);
    expect(run(stall, accuracy: 8), isEmpty);
  });

  test('a pedestrian (no recent driving) never fires', () {
    expect(run(List.filled(10, 3.0), drove: false), isEmpty);
  });

  test('jitter past the radius restarts the dwell', () {
    expect(run([3, 3, 7, 3, 3, 7, 3, 3]), isEmpty);
  });

  test('leaving and stalling again re-arms', () {
    final stall = List.filled(hold ~/ 5 + 1, 3.0);
    expect(run([...stall, 60, ...stall]).length, 2);
  });

  test('advice: passive crossing and horn ban, silent when unknown', () {
    expect(crossingAdvice({'gates': '0', 'fl': '0', 'mfl': '0', 'wb': '0'}),
        'No gates or lights. Look both ways.');
    expect(crossingAdvice({'gates': '2', 'fl': '4', 'mfl': '2', 'wb': '1'}),
        'Trains may not sound their horn here.');
    expect(crossingAdvice({'gates': '0', 'fl': '0', 'mfl': '2'}), '');
    expect(crossingAdvice({'street': 'MAIN ST'}), '');
  });

  test('stall body dials the railroad only for a real number', () {
    expect(stallDialUri('800-232-0144'), 'tel:8002320144');
    expect(stallDialUri('N/A'), isNull);
    expect(stallBody('946853A', null), contains('call 911. Crossing ID 946853A'));
    expect(stallBody('946853A', '8002320144'), contains('8002320144'));
  });

  test('cache row keeps safety fields and drops missing ones', () {
    final row = crossingRow({
      'crossingid': ' 946853A ', 'latitude': '35.81', 'longitude': '-78.82',
      'street': 'PKWY', 'ens': '8002320144', 'gates': '2', 'wb': '0',
    })!;
    expect(row['crossingid'], '946853A');
    expect(row['ens'], '8002320144');
    expect(row.containsKey('fl'), isFalse);
    expect(crossingRow({'crossingid': '', 'latitude': '1', 'longitude': '1'}),
        isNull);
    final q = Uri.decodeFull(fraCrossingsUri(35.7, -78.9).query);
    expect(q, contains('max(emergencytelephonenumber) AS ens'));
    expect(q, contains('max(whistlebancode) AS wb'));
  });
}
