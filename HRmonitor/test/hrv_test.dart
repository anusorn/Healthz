import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hrv.dart';

final t0 = DateTime.utc(2026, 11, 19, 10, 0);

void main() {
  group('computeHrv math', () {
    test('known sequence -> RMSSD / SDNN', () {
      final s = computeHrv([800, 810, 790, 805, 795], minCount: 3)!;
      // successive diffs 10,-20,15,-10 -> sqrt((100+400+225+100)/4)
      expect(s.rmssd, closeTo(sqrt(206.25), 1e-9));
      // mean 800, deviations 0,10,-10,5,-5 -> sqrt(250/4)
      expect(s.sdnn, closeTo(sqrt(62.5), 1e-9));
      expect(s.meanRr, closeTo(800, 1e-9));
      expect(s.count, 5);
      expect(s.artifacts, 0);
      expect(s.meanHr, closeTo(75, 1e-9));
    });

    test('alternating 780/820 -> RMSSD 40', () {
      final rr = [for (var i = 0; i < 100; i++) i.isEven ? 780.0 : 820.0];
      final s = computeHrv(rr)!;
      expect(s.rmssd, closeTo(40, 1e-9));
      expect(s.sdnn, closeTo(20.1, 0.1)); // sample SD of +-20 around 800
    });

    test('rejects out-of-range RR (<300, >2000)', () {
      final s = computeHrv([800, 810, 250, 790, 2500, 805, 795])!;
      expect(s.count, 5);
      expect(s.artifacts, 2);
    });

    test('rejects >25% jump vs neighbours and does not bridge the gap in RMSSD', () {
      final ok = rrValidity([800, 820, 1100, 810, 790, 800]);
      expect(ok, [true, true, false, true, true, true]);
      final s = computeHrv([800, 820, 1100, 810, 790, 800])!;
      // pairs (800,820)=20, (810,790)=-20, (790,800)=10 -> sqrt(900/3)
      expect(s.rmssd, closeTo(sqrt(300), 1e-9));
      expect(s.artifacts, 1);
    });

    test('a gradual drift is not an artifact', () {
      final rr = [for (var i = 0; i < 20; i++) 800.0 + 15 * i];
      expect(rrValidity(rr).every((e) => e), isTrue);
    });

    test('too few intervals -> null', () {
      expect(computeHrv([800, 810]), isNull);
      expect(computeHrv([for (var i = 0; i < 9; i++) 800.0 + i], minCount: 10), isNull);
    });
  });

  group('HrvTracker (5-minute window + cadence)', () {
    List<double> beat(int i) => [i.isEven ? 780.0 : 820.0];

    test('collecting before 5 min, first value at 5:00, then every 5 min only', () {
      final t = HrvTracker(); // 300 s, min 60
      DateTime at(int s) => t0.add(Duration(seconds: s));
      final results = <HrvResult>[];
      for (var s = 0; s <= 600; s++) {
        t.add(at(s), beat(s), HrvSource.watch);
        final r = t.tick(at(s));
        if (r != null) results.add(r);
        if (s == 120) {
          expect(t.last, isNull); // still collecting
          expect(t.progressSeconds(at(s)), closeTo(120, 1));
          expect(t.collected, 121);
        }
      }
      expect(results.length, 2); // at 300 s and 600 s - not continuously
      expect(results[0].calculatedAt, at(300));
      expect(results[1].calculatedAt, at(600));
      expect(results[0].windowStart, at(0));
      expect(results[0].windowEnd, at(300));
      expect(results[0].rmssd, closeTo(40, 1e-9));
      expect(results[0].source, HrvSource.watch);
      // rolling window: second result only uses the LAST 5 minutes (<= 301 beats)
      expect(results[1].count, inInclusiveRange(300, 301));
      expect(t.nextCalculation, at(900));
      expect(t.history.length, 2);
    });

    test('window trimming drops intervals older than 5 min', () {
      final t = HrvTracker(windowSeconds: 300, minIntervals: 10);
      t.add(t0, [800, 810, 790, 800, 805, 795, 800, 810, 790, 800, 805, 795], HrvSource.watch);
      expect(t.watchCount, 12);
      t.tick(t0.add(const Duration(seconds: 299)));
      expect(t.watchCount, 12);
      t.tick(t0.add(const Duration(seconds: 301))); // computes (due 300) then trimmed on next tick
      t.tick(t0.add(const Duration(seconds: 302)));
      expect(t.watchCount, 0);
    });

    test('falls back to PPG-estimated RR only when the watch gives none', () {
      final t = HrvTracker(windowSeconds: 30, minIntervals: 10);
      for (var s = 0; s <= 30; s++) {
        t.add(t0.add(Duration(seconds: s)), beat(s), HrvSource.ppg);
        t.tick(t0.add(Duration(seconds: s)));
      }
      expect(t.last!.source, HrvSource.ppg);
      expect(t.activeSource, HrvSource.ppg);

      final w = HrvTracker(windowSeconds: 30, minIntervals: 10);
      for (var s = 0; s <= 30; s++) {
        final at = t0.add(Duration(seconds: s));
        w.add(at, beat(s), HrvSource.watch);
        w.add(at, [900.0 + (s % 5) * 50], HrvSource.ppg);
        w.tick(at);
      }
      expect(w.last!.source, HrvSource.watch);
      expect(w.last!.rmssd, closeTo(40, 1e-9)); // PPG values not mixed in
    });

    test('too few valid intervals at the scheduled time -> no value, flagged', () {
      final t = HrvTracker(windowSeconds: 60, minIntervals: 30);
      for (var s = 0; s <= 60; s += 10) {
        t.add(t0.add(Duration(seconds: s)), beat(s), HrvSource.watch);
        t.tick(t0.add(Duration(seconds: s)));
      }
      expect(t.last, isNull);
      expect(t.lastAttemptFailed, isTrue);
    });

    test('no data at all: nothing to show', () {
      final t = HrvTracker();
      expect(t.tick(t0), isNull);
      expect(t.activeSource, isNull);
      expect(t.hasAnyData, isFalse);
      expect(t.progressSeconds(t0), 0);
    });
  });
}
