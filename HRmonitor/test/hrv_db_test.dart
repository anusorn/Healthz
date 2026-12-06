import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hr_db.dart';
import 'package:hr_monitor/hrv.dart';
import 'package:hr_monitor/hrv_hourly.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

HrvResult res(DateTime calc, double rmssd, {HrvSource src = HrvSource.watch, int window = 300}) => HrvResult(
      rmssd: rmssd, sdnn: rmssd * 1.2, meanHr: 72, count: 290, artifacts: 3, windowSeconds: window,
      source: src, calculatedAt: calc, windowStart: calc.subtract(Duration(seconds: window)), windowEnd: calc,
    );

void main() {
  sqfliteFfiInit();
  final f = databaseFactoryFfiNoIsolate;

  Future<HrDatabase> open([String path = inMemoryDatabasePath]) =>
      HrDatabase.open(path, factory: f, flushInterval: const Duration(hours: 1));

  test('migration v1 -> v2 keeps existing data and adds hrv tables', () async {
    final dir = Directory.systemTemp.createTempSync('hrdb');
    final path = '${dir.path}${Platform.pathSeparator}old.db';
    final old = await f.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, v) async {
              for (final sql in HrDatabase.schemaV1) {
                await db.execute(sql);
              }
            }));
    await old.insert('devices', {'name': 'DevB', 'address': 'TEST-ADDR-B', 'first_seen_utc': '2026-01-01T00:00:00.000Z'});
    await old.insert('sessions', {
      'device_id': 1, 'started_at_utc': '2026-01-01T00:00:00.000Z', 'started_at_local': '2026-01-01T07:00:00.000+07:00',
      'ended_at_utc': '2026-01-01T01:00:00.000Z', 'ended_at_local': '2026-01-01T08:00:00.000+07:00',
    });
    await old.insert('readings', {
      'session_id': 1, 'ts_utc': '2026-01-01T00:00:01.000Z', 'ts_local': '2026-01-01T07:00:01.000+07:00', 'bpm': 71,
    });
    await old.close();

    final db = await open(path);
    expect((await db.counts())['readings'], 1);
    expect((await db.devices()).single['name'], 'DevB');
    final tables = (await db.db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'")).map((r) => r['name']).toSet();
    expect(tables, containsAll(['hrv', 'hrv_hourly', 'readings_1min']));
    expect(Sqflite.firstIntValue(await db.db.rawQuery('PRAGMA user_version')), 2);
    await db.addHrv(1, res(DateTime.utc(2026, 1, 1, 0, 5), 42));
    expect(await db.hrvCount(), 1);
    await db.db.close();
    dir.deleteSync(recursive: true);
  });

  test('fresh install has hrv tables + indexes', () async {
    final db = await open();
    final idx = (await db.db.rawQuery('PRAGMA index_list(hrv)')).map((r) => r['name']).toSet();
    expect(idx, contains('idx_hrv_session_end'));
    final cols = (await db.db.rawQuery('PRAGMA table_info(hrv)')).map((r) => r['name']).toSet();
    expect(cols, containsAll(['calculated_at_utc', 'calculated_at_local', 'window_start_utc', 'window_end_utc',
      'rmssd_ms', 'sdnn_ms', 'rr_count', 'artifacts_removed', 'source', 'mean_hr']));
    await db.db.close();
  });

  test('addHrv stores calculation time (UTC + Thai local) and window', () async {
    final db = await open();
    final dev = await db.deviceId('DevB', 'TEST-ADDR-B');
    final s = await db.startSession(dev, at: DateTime.utc(2026, 11, 19, 3));
    final calc = DateTime.utc(2026, 11, 19, 3, 5);
    await db.addHrv(s, res(calc, 41.25));
    final r = (await db.db.query('hrv')).single;
    expect(r['calculated_at_utc'], '2026-11-19T03:05:00.000Z');
    expect(r['calculated_at_local'], '2026-11-19T10:05:00.000+07:00');
    expect(r['window_start_utc'], '2026-11-19T03:00:00.000Z');
    expect(r['window_end_local'], '2026-11-19T10:05:00.000+07:00');
    expect([r['rmssd_ms'], r['rr_count'], r['artifacts_removed'], r['source']], [41.25, 290, 3, 'watch']);
    await db.db.close();
  });

  test('hourly: aggregates completed hours, idempotent, insufficient + baseline + low', () async {
    final db = await open();
    final dev = await db.deviceId('DevB', 'TEST-ADDR-B');
    final base = DateTime.utc(2026, 11, 1, 0);
    final s = await db.startSession(dev, at: base);
    // 27 hours with 8 windows each; hour 26 much lower; hour 5 has only 3 windows
    for (var h = 0; h < 27; h++) {
      final n = h == 5 ? 3 : 8;
      final rmssd = h == 26 ? 18.0 : 40.0 + (h % 3) * 4;
      for (var w = 0; w < n; w++) {
        await db.addHrv(s, res(base.add(Duration(hours: h, minutes: 5 * (w + 1))), rmssd));
      }
    }
    final now = base.add(const Duration(hours: 27, minutes: 10)); // hour 27 still open
    expect(await db.finalizeHours(dev, now), 27);
    expect(await db.finalizeHours(dev, now), 0); // idempotent
    expect(await db.hrvHourlyCount(), 27);
    final rows = await db.recentHourly(dev, 'ble', limit: 40);
    expect(rows.length, 27);
    expect(rows[0].status, HrvHourStatus.buildingBaseline);
    expect(rows[5].status, HrvHourStatus.insufficient);
    expect(rows[5].windowCount, 3);
    expect(rows[10].rmssdMean, closeTo(40.0 + (10 % 3) * 4, 1e-9));
    expect(rows[10].baselineHours, 9); // 10 hours before, minus the insufficient one
    expect(rows[25].status, isIn([HrvHourStatus.balanced, HrvHourStatus.unbalanced]));
    expect(rows[26].status, HrvHourStatus.low);
    expect(rows[26].z, lessThan(-1.5));
    // the open hour is not summarised
    await db.addHrv(s, res(base.add(const Duration(hours: 27, minutes: 5)), 40));
    expect(await db.finalizeHours(dev, now), 0);
    await db.db.close();
  });

  test('demo seed produces every status; real baseline never mixes in demo rows', () async {
    final db = await open();
    final dev = await db.deviceId('DevB', 'TEST-ADDR-B');
    final now = DateTime.utc(2026, 11, 19, 12, 20);
    await db.seedDemoHourly(dev, now);
    await db.seedDemoHourly(dev, now); // once only
    final rows = await db.recentHourly(dev, 'demo', limit: 40);
    expect(rows.length, 34);
    final st = rows.map((r) => r.status).toSet();
    expect(st, containsAll(HrvHourStatus.values));
    expect(await db.recentHourly(dev, 'ble'), isEmpty);
    expect(await db.pastHourlyRmssd(dev, now, 'ble'), isEmpty);
    await db.db.close();
  });

  test('CSV export queries: columns match headers, demo filter, calculated_at included', () async {
    final db = await open();
    final dev = await db.deviceId('DevB', 'TEST-ADDR-B');
    final live = await db.startSession(dev, at: DateTime.utc(2026, 11, 19, 3));
    final demo = await db.startSession(dev, source: 'demo', at: DateTime.utc(2026, 11, 19, 4));
    await db.addHrv(live, res(DateTime.utc(2026, 11, 19, 3, 5), 40));
    await db.addHrv(demo, res(DateTime.utc(2026, 11, 19, 4, 5), 50, window: 30));
    final day = DateTime(2026, 11, 19);
    final all = await db.queryHrv(day, day);
    expect(all.length, 2);
    expect(all.first.length, hrvColumns.length);
    expect((await db.queryHrv(day, day, includeDemo: false)).length, 1);
    final csv = String.fromCharCodes(buildCsvBytes(hrvColumns, all));
    expect(csv, contains('calculated_at_local,calculated_at_utc,window_start_local'));
    expect(csv, contains('2026-11-19T10:05:00.000+07:00'));

    await db.seedDemoHourly(dev, DateTime.utc(2026, 11, 19, 12, 20));
    final h = await db.queryHrvHourly(DateTime(2026, 11, 18), day);
    expect(h, isNotEmpty);
    expect(h.first.length, hrvHourlyColumns.length);
    expect(await db.queryHrvHourly(DateTime(2026, 11, 18), day, includeDemo: false), isEmpty);
    await db.db.close();
  });
}
