import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hr_db.dart';
import 'package:hr_monitor/hr_export.dart';
import 'package:hr_monitor/hr_parser.dart';
import 'package:hr_monitor/hr_summary.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

HrMeasurement m(int bpm) => parseHrMeasurement(buildHrPacket(bpm, contact: true));
DateTime bkk(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0, int ms = 0]) =>
    DateTime.utc(y, mo, d, h, mi, s, ms).subtract(const Duration(hours: 7));

double mean(List<int> v) => v.reduce((a, b) => a + b) / v.length;
double sampleStd(List<int> v) {
  final mu = mean(v);
  return sqrt(v.map((x) => (x - mu) * (x - mu)).reduce((a, b) => a + b) / (v.length - 1));
}

double r2(double v) => (v * 100).round() / 100;

void main() {
  sqfliteFfiInit();

  test('Stats against known values (sample std, n-1)', () {
    final s = Stats.of([2, 4, 4, 4, 5, 5, 7, 9]);
    expect(s.mean, 5);
    expect(s.min, 2);
    expect(s.max, 9);
    expect(s.std, closeTo(2.13809, 1e-5)); // population std would be 2.0
    expect(Stats.of([60, 70, 80]).std, closeTo(10, 1e-9));
    expect(Stats.of([75]).std, isNull);
    expect(Stats.of([]).mean, isNull);
  });

  group('summary from database rows', () {
    late HrDatabase db;
    late List<int> inst, inst2, hel;

    setUp(() async {
      db = await HrDatabase.open(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate, flushInterval: const Duration(hours: 1));
      final d1 = await db.deviceId('Test Device A', 'TEST-ADDR-A');
      final d2 = await db.deviceId('Test Device B', 'TEST-ADDR-B');
      final s1 = await db.startSession(d1);
      final s2 = await db.startSession(d2, source: 'demo');
      final rnd = Random(7);
      inst = [for (var i = 0; i < 60; i++) 65 + rnd.nextInt(30)];
      inst.setRange(10, 15, [125, 130, 135, 128, 122]);
      inst.setRange(30, 33, [45, 44, 48]);
      final t0 = bkk(2026, 11, 11, 23, 59, 0); // crosses Thai midnight
      for (var i = 0; i < inst.length; i++) {
        db.addReading(s1, m(inst[i]), at: t0.add(Duration(seconds: i)));
      }
      inst2 = [for (var i = 0; i < 10; i++) 70 + i];
      final t1 = bkk(2026, 11, 12, 10);
      for (var i = 0; i < inst2.length; i++) {
        db.addReading(s1, m(inst2[i]), at: t1.add(Duration(seconds: i)));
      }
      hel = [80, 82, 84, 86, 88, 90, 92, 94, 96, 98, 100, 98, 96, 94, 92, 90, 88, 86, 84, 82];
      for (var i = 0; i < hel.length; i++) {
        db.addReading(s2, m(hel[i]), at: t1.add(Duration(seconds: i, milliseconds: 500)));
      }
      await db.flush();
      await db.addAlert(d1, 'high', 125, 120, sessionId: s1, at: t0.add(const Duration(seconds: 13)));
      await db.addAlert(d1, 'low', 45, 50, sessionId: s1, at: t0.add(const Duration(seconds: 33)));
    });
    tearDown(() async => db.db.close());

    Future<Summary> summarize({int? deviceId, bool includeDemo = true, LimitsFn? limits}) async {
      final rows = await db.queryRange(DateTime(2026, 11, 11), DateTime(2026, 11, 12),
          deviceId: deviceId, includeDemo: includeDemo);
      final al = await db.queryAlerts(DateTime(2026, 11, 11), DateTime(2026, 11, 12),
          deviceId: deviceId, includeDemo: includeDemo);
      return computeSummary(rows, al, limits: limits);
    }

    test('per device + All devices match reference stats', () async {
      final s = await summarize();
      final g = s.devices[0], h = s.devices[1], t = s.total!;
      final all = [...inst, ...inst2];
      expect(g['device_name'], 'Test Device A');
      expect(g['address'], 'TEST-ADDR-A');
      expect(g['readings_count'], 70);
      expect(g['mean_bpm'], r2(mean(all)));
      expect(g['std_bpm'], r2(sampleStd(all)));
      expect([g['min_bpm'], g['max_bpm']], [44, 135]);
      expect(g['min_bpm_time'], '2026-11-11 23:59:31');
      expect(g['max_bpm_time'], '2026-11-11 23:59:12');
      expect([g['first_ts'], g['last_ts']], ['2026-11-11 23:59:00', '2026-11-12 10:00:09']);
      expect([g['alerts_high'], g['alerts_low']], [1, 1]);
      expect([g['seconds_above_high'], g['seconds_below_low']], [5.0, 3.0]);
      expect(h['mean_bpm'], r2(mean(hel)));
      expect(h['std_bpm'], r2(sampleStd(hel)));
      expect(t['device_name'], 'All devices');
      expect(t['readings_count'], 90);
      expect(t['std_bpm'], r2(sampleStd([...all, ...hel])));
    });

    test('per-day breakdown uses Thai dates', () async {
      final s = await summarize();
      expect(s.days.map((d) => [d['date'], d['readings_count']]), [
        ['2026-11-11', 60],
        ['2026-11-12', 10],
        ['2026-11-12', 20],
      ]);
      expect(s.days.first['std_bpm'], r2(sampleStd(inst)));
    });

    test('demo excluded -> single device, no All row; custom limits', () async {
      final s = await summarize(includeDemo: false, limits: (n, a) => (130, 46));
      expect(s.total, isNull);
      expect(s.devices.single['device_name'], 'Test Device A');
      expect(s.devices.single['high_limit'], 130);
      expect(s.devices.single['seconds_above_high'], 1.0); // only 135 is > 130
      expect(s.devices.single['seconds_below_low'], 2.0); // 45 and 44 are < 46
    });

    test('summary CSV + ZIP with three files', () async {
      final s = await summarize();
      final rows = await db.queryRange(DateTime(2026, 11, 11), DateTime(2026, 11, 12));
      final al = await db.queryAlerts(DateTime(2026, 11, 11), DateTime(2026, 11, 12));
      final files = buildExportFiles('hr_export', rows, al, s, DateTime(2026, 11, 11), DateTime(2026, 11, 12),
          filter: 'All devices', source: 'ble, demo', generatedAt: '2026-11-12T18:00:00.000+07:00');
      final z = ZipDecoder().decodeBytes(buildExportZip(files));
      expect(z.files.map((f) => f.name).toList()..sort(),
          ['hr_export.csv', 'hr_export_alerts.csv', 'hr_export_summary.csv']);
      for (final f in z.files) {
        final b = f.content as List<int>;
        expect(b.sublist(0, 3), [0xEF, 0xBB, 0xBF], reason: f.name);
      }
      String text(String n) => utf8.decode((z.findFile(n)!.content as List<int>).sublist(3));
      final readings = text('hr_export.csv').trim().split('\r\n');
      expect(readings.length, 91);
      final sum = text('hr_export_summary.csv').split('\r\n');
      expect(sum.first, 'HR Monitor summary report');
      expect(sum.any((l) => l.startsWith('export_range,2026-11-11 00:00:00 to 2026-11-12 23:59:59')), isTrue);
      expect(sum.any((l) => l.contains('n-1')), isTrue);
      final i = sum.indexOf('[Per device]');
      expect(sum[i + 1].split(',').sublist(0, 6),
          ['device_name', 'address', 'first_ts', 'last_ts', 'readings_count', 'mean_bpm']);
      expect(sum[i + 2].startsWith('Test Device A,TEST-ADDR-A,'), isTrue);
      expect(sum.any((l) => l.startsWith('All devices,')), isTrue);
      expect(sum.contains('[Per day]'), isTrue);
      expect(text('hr_export_alerts.csv').split('\r\n').first.startsWith('timestamp_local,timestamp_utc,device_name'), isTrue);
    });
  });
}
