import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hr_alerts.dart';
import 'package:hr_monitor/hr_backend.dart';

List<(int, String, int, int, bool)> feed(AlertState a, List<int> values, [int t0 = 0]) {
  final out = <(int, String, int, int, bool)>[];
  for (var i = 0; i < values.length; i++) {
    final e = a.update(values[i], (t0 + i).toDouble());
    if (e != null) out.add((t0 + i, e.kind, e.bpm, e.threshold, e.reminder));
  }
  return out;
}

void main() {
  test('needs 3 consecutive seconds', () {
    var a = AlertState();
    expect(feed(a, [130, 130, 100, 130, 130]), isEmpty);
    a = AlertState();
    expect(feed(a, [130, 131, 132, 133]), [(3, 'high', 133, 120, false)]);
    expect(a.active, 'high');
  });

  test('no spam, reminder after cooldown', () {
    final ev = feed(AlertState(), List.filled(125, 130));
    expect(ev.map((e) => e.$1), [3, 63, 123]);
    expect(ev.map((e) => e.$5), [false, true, true]);
  });

  test('hysteresis then re-arm', () {
    final a = AlertState();
    feed(a, List.filled(4, 130));
    expect(feed(a, [119, 120, 119, 119, 119], 4), isEmpty);
    expect(a.active, 'high');
    feed(a, [100, 100, 100, 100], 9);
    expect(a.active, isNull);
    expect(feed(a, List.filled(4, 125), 13), [(16, 'high', 125, 120, false)]);
  });

  test('low, switching, limits exactly on the line, disabled', () {
    final a = AlertState();
    expect(feed(a, List.filled(4, 45)), [(3, 'low', 45, 50, false)]);
    expect(feed(a, List.filled(4, 140), 4), [(7, 'high', 140, 120, false)]);
    expect(feed(AlertState(), [...List.filled(10, 120), ...List.filled(10, 50)]), isEmpty);
    final d = AlertState(enabled: false);
    expect(feed(d, List.filled(10, 200)), isEmpty);
    d.setLimits(150, 40, true);
    expect(feed(d, List.filled(4, 200)), [(3, 'high', 200, 150, false)]);
  });

  test('demo profile crosses both limits', () {
    expect(DemoBackend.profile(35), greaterThan(120));
    expect(DemoBackend.profile(75), lessThan(50));
    expect(DemoBackend.profile(10), inInclusiveRange(70, 82));
  });
}
