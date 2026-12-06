import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hr_db.dart';
import 'package:hr_monitor/hrv.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late HrDatabase db;
  late int dev, sess;
  final now = DateTime.utc(2026, 11, 30, 12, 0, 30);

  Future<void> raw(DateTime t, int bpm, String? rr) => db.db.insert('readings', {
        'session_id': sess, 'ts_utc': utcIso(t), 'ts_local': utcIso(t), 'bpm': bpm, 'rr_ms': rr,
      });

  setUp(() async {
    db = await HrDatabase.open(inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate, flushInterval: const Duration(hours: 1));
    dev = await db.deviceId('DevB', 'TEST-ADDR-B');
    sess = await db.startSession(dev, at: DateTime.utc(2026, 11, 1));
  });
  tearDown(() async => db.db.close());

  test('14-day cutoff constant', () => expect(readingsRetentionDays, 14));

  test('rolls old readings into 1-minute rows, deletes them, keeps recent ones', () async {
    final old = DateTime.utc(2026, 11, 10, 8, 30); // 20 days old
    await raw(old.add(const Duration(seconds: 1)), 60, '1000 1010');
    await raw(old.add(const Duration(seconds: 2)), 70, '990');
    await raw(old.add(const Duration(seconds: 3)), 80, null);
    await raw(old.add(const Duration(minutes: 1, seconds: 5)), 90, '700');
    final recent = DateTime.utc(2026, 11, 25, 9); // 5 days old
    await raw(recent, 75, '800');
    await raw(now.subtract(const Duration(days: 14)).add(const Duration(minutes: 5)), 66, null); // just inside

    final (minutes, deleted) = await db.rollupOldReadings(now);
    expect(minutes, 2);
    expect(deleted, 4);
    expect((await db.counts())['readings'], 2);

    final rows = await db.db.query('readings_1min', orderBy: 'minute_start_utc');
    expect(rows.length, 2);
    final a = rows[0];
    expect(a['minute_start_utc'], '2026-11-10T08:30:00.000Z');
    expect(a['minute_start_local'], '2026-11-10T15:30:00.000+07:00');
    expect([a['bpm_mean'], a['bpm_min'], a['bpm_max'], a['sample_count'], a['rr_count']], [70.0, 60, 80, 3, 3]);
    expect(a['rr_ms_mean'], closeTo((1000 + 1010 + 990) / 3, 1e-9));
    final b = rows[1];
    expect([b['bpm_mean'], b['sample_count'], b['rr_count'], b['rr_ms_mean']], [90.0, 1, 1, 700.0]);
  });

  test('idempotent: a second run changes nothing', () async {
    await raw(DateTime.utc(2026, 11, 1, 1, 0, 5), 61, '900');
    await raw(DateTime.utc(2026, 11, 1, 1, 0, 6), 63, '910');
    expect(await db.rollupOldReadings(now), (1, 2));
    expect(await db.rollupOldReadings(now), (0, 0));
    expect(await db.rollupOldReadings(now.add(const Duration(hours: 1))), (0, 0));
    expect(await db.readings1minCount(), 1);
  });

  test('minutes larger than a chunk are not split into duplicates', () async {
    final base = DateTime.utc(2026, 11, 2, 3, 0);
    for (var i = 0; i < 50; i++) {
      await raw(base.add(Duration(seconds: i)), 60 + i % 5, null); // one minute, 50 rows
    }
    await raw(base.add(const Duration(minutes: 1)), 70, null);
    final (m, d) = await db.rollupOldReadings(now, chunk: 20); // forces several rounds
    expect(d, 51);
    expect(m, 2);
    final first = (await db.db.query('readings_1min', orderBy: 'minute_start_utc')).first;
    expect(first['sample_count'], 50);
  });

  test('hrv / hrv_hourly are never pruned', () async {
    final calc = DateTime.utc(2026, 10, 1, 5);
    await db.addHrv(
        sess,
        HrvResult(
            rmssd: 40, sdnn: 50, meanHr: 70, count: 100, artifacts: 0, windowSeconds: 300, source: HrvSource.watch,
            calculatedAt: calc, windowStart: calc.subtract(const Duration(minutes: 5)), windowEnd: calc));
    await db.seedDemoHourly(dev, DateTime.utc(2026, 10, 1, 12));
    await db.rollupOldReadings(now);
    expect(await db.hrvCount(), 1);
    expect(await db.hrvHourlyCount(), 34);
  });

  test('export query + date bounds include roll-ups', () async {
    await raw(DateTime.utc(2026, 11, 3, 5, 0, 1), 64, '940');
    await db.rollupOldReadings(now);
    final day = DateTime(2026, 11, 3);
    final rows = await db.queryReadings1min(day, day);
    expect(rows.length, 1);
    expect(rows.first.length, readings1minColumns.length);
    final b = await db.dateBounds();
    expect(b!.$1, DateTime(2026, 11, 3));
    expect((await db.queryReadings1min(day, day, includeDemo: false)).length, 1);
  });
}
