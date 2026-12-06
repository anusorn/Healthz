import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hrv.dart';
import 'package:hr_monitor/ppg_rr_estimator.dart';
import 'package:hr_monitor/ppg_synth.dart';

List<double> run(double fs, double Function(int) rr, double seconds, {double noise = 0.0, int chunk = 7}) {
  final gen = SyntheticPpg(fs: fs, rrMs: rr, noise: noise);
  final est = PpgRrEstimator(fs: fs);
  final out = <double>[];
  var left = (seconds * fs).round();
  while (left > 0) {
    final n = left < chunk ? left : chunk;
    out.addAll(est.addSamples(gen.next(n)));
    left -= n;
  }
  return out;
}

void main() {
  group('PPG peak detection -> RR', () {
    test('constant 75 bpm (800 ms) @100 Hz -> intervals ~800 ms', () {
      final rr = run(100, (_) => 800, 60);
      expect(rr.length, inInclusiveRange(70, 75)); // 60 s / 0.8 s minus warm-up
      for (final v in rr) {
        expect(v, closeTo(800, 15));
      }
    });

    test('60 bpm @50 Hz with noise -> intervals ~1000 ms', () {
      final rr = run(50, (_) => 1000, 60, noise: 0.05);
      expect(rr.length, inInclusiveRange(52, 58));
      for (final v in rr) {
        expect(v, closeTo(1000, 30));
      }
    });

    test('alternating 760/840 -> mean 800, RMSSD ~80 after the shared HRV math', () {
      final rr = run(100, (k) => k.isEven ? 760 : 840, 90, noise: 0.05);
      final s = computeHrv(rr)!;
      expect(s.meanRr, closeTo(800, 10));
      expect(s.rmssd, closeTo(80, 10));
      expect(s.artifacts, lessThanOrEqualTo(3)); // a few start-up / noise outliers at most
    });

    test('dicrotic bump / baseline wander do not create extra beats', () {
      final rr = run(100, (_) => 1100, 40); // slow rate = long gap after each bump
      for (final v in rr) {
        expect(v, closeTo(1100, 20));
      }
    });

    test('flat signal -> no intervals', () {
      final est = PpgRrEstimator(fs: 50);
      expect(est.addSamples(List.filled(50 * 30, 0.0)), isEmpty);
    });

    test('rejects sample rates below 20 Hz', () {
      expect(() => PpgRrEstimator(fs: 10), throwsArgumentError);
    });

    test('stream adapter: samples in, RR out', () async {
      final gen = SyntheticPpg(fs: 100, rrMs: (_) => 800);
      final samples = Stream<double>.fromIterable(gen.next(100 * 20));
      final rr = await estimateRrStream(samples, 100).toList();
      expect(rr.length, greaterThan(15));
      expect(rr.every((v) => (v - 800).abs() < 15), isTrue);
    });
  });
}
