import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hrv_hourly.dart';

void main() {
  group('aggregation', () {
    test('mean RMSSD / SDNN and window count', () {
      final a = aggregateHour([const WindowValue(40, 50), const WindowValue(50, 60), const WindowValue(45, 55)])!;
      expect(a.rmssdMean, closeTo(45, 1e-9));
      expect(a.sdnnMean, closeTo(55, 1e-9));
      expect(a.windowCount, 3);
      expect(a.valid, isFalse);
      expect(aggregateHour(const []), isNull);
    });

    test('needs >= 6 windows to be valid', () {
      expect(const HourAggregate(40, 50, 5).valid, isFalse);
      expect(const HourAggregate(40, 50, 6).valid, isTrue);
    });
  });

  group('baseline', () {
    test('mean and sample SD of ln(RMSSD); readiness at 24 hours', () {
      final past = [for (var i = 0; i < 24; i++) i.isEven ? 40.0 : 50.0];
      final b = baselineFrom(past);
      final lns = [log(40), log(50)];
      final mean = (lns[0] + lns[1]) / 2;
      expect(b.meanLn, closeTo(mean, 1e-9));
      final sd = sqrt(24 * pow(lns[0] - mean, 2) / 23);
      expect(b.sd, closeTo(sd, 1e-9));
      expect(b.hours, 24);
      expect(b.ready, isTrue);
      expect(baselineFrom(past.take(23).toList()).ready, isFalse);
    });

    test('SD floor avoids division by ~0', () {
      final b = baselineFrom(List.filled(30, 45.0));
      expect(b.sd, baselineMinSd);
    });
  });

  group('classification edges (z of ln(mean RMSSD))', () {
    test('thresholds', () {
      expect(classifyZ(0), HrvHourStatus.balanced);
      expect(classifyZ(1.0), HrvHourStatus.balanced); // |z| <= 1.0
      expect(classifyZ(-1.0), HrvHourStatus.balanced);
      expect(classifyZ(1.0001), HrvHourStatus.unbalanced); // clearly above
      expect(classifyZ(3), HrvHourStatus.unbalanced);
      expect(classifyZ(-1.0001), HrvHourStatus.unbalanced); // moderately below
      expect(classifyZ(-1.5), HrvHourStatus.unbalanced); // not < -1.5
      expect(classifyZ(-1.5001), HrvHourStatus.low);
      expect(classifyZ(-4), HrvHourStatus.low);
    });
  });

  group('evaluateHour', () {
    final past24 = [for (var i = 0; i < 24; i++) i.isEven ? 40.0 : 50.0];
    test('insufficient when < 6 windows (even with a baseline)', () {
      final v = evaluateHour(const HourAggregate(45, 55, 5), past24);
      expect(v.status, HrvHourStatus.insufficient);
      expect(v.z, isNull);
    });

    test('building baseline until 24 valid past hours', () {
      final v = evaluateHour(const HourAggregate(45, 55, 8), past24.take(23).toList());
      expect(v.status, HrvHourStatus.buildingBaseline);
      expect(v.baseline.hours, 23);
    });

    test('classifies once the baseline is ready', () {
      expect(evaluateHour(const HourAggregate(44.7, 55, 8), past24).status, HrvHourStatus.balanced);
      expect(evaluateHour(const HourAggregate(20, 25, 8), past24).status, HrvHourStatus.low);
      expect(evaluateHour(const HourAggregate(90, 100, 8), past24).status, HrvHourStatus.unbalanced);
      final v = evaluateHour(const HourAggregate(20, 25, 8), past24);
      expect(v.z, lessThan(-1.5));
    });
  });
}
