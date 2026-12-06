import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/hr_db.dart';
import 'package:hr_monitor/hr_parser.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

HrMeasurement m(int bpm, {bool rr = false}) =>
    parseHrMeasurement(buildHrPacket(bpm, rrMs: rr ? [1000] : const [], contact: true));

/// Thai wall-clock time -> instant.
DateTime bkk(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0, int ms = 0]) =>
    DateTime.utc(y, mo, d, h, mi, s, ms).subtract(const Duration(hours: 7));

void main() {
  sqfliteFfiInit();
  late HrDatabase db;

  setUp(() async {
    db = await HrDatabase.open(inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate, flushInterval: const Duration(hours: 1));
  });
  tearDown(() async => db.db.close());

  test('schema, indexes and empty counts', () async {
    expect(await db.counts(), {'devices': 0, 'sessions': 0, 'readings': 0, 'alerts': 0});
    final idx = (await db.db.rawQuery('PRAGMA index_list(readings)')).map((r) => r['name']).toSet();
    expect(idx, contains('idx_readings_session_ts'));
  });

  test('device upsert by address (case-insensitive)', () async {
    final a = await db.deviceId('DevA', 'test-addr-a', 'ModelX');
    final b = await db.deviceId('Test Device A', 'TEST-ADDR-A');
    expect(a, b);
    final row = (await db.db.query('devices')).single;
    expect(row['name'], 'Test Device A');
    expect(row['model'], 'ModelX');
  });

  test('readings are buffered then written in one batch', () async {
    final s = await db.startSession(await db.deviceId('DevB', 'TEST-ADDR-B'), source: 'demo');
    for (var i = 0; i < 5; i++) {
      db.addReading(s, m(70 + i, rr: true), battery: 90, raw: [0x16, 70]);
    }
    expect(db.pending, 5);
    expect((await db.counts())['readings'], 0);
    expect(await db.maybeFlush(), 0); // interval not reached
    expect(await db.flush(), 5);
    final r = (await db.db.query('readings', orderBy: 'id', limit: 1)).single;
    expect([r['bpm'], r['sensor_contact'], r['rr_ms'], r['battery'], r['raw_hex']], [70, 1, '1000', 90, '1646']);
  });

  test('timestamps and Thai-day bounds', () {
    expect(utcIso(DateTime.utc(2026, 11, 12, 2, 3, 4, 5)), '2026-11-12T02:03:04.005Z');
    final (lo, hi) = bkkDayRangeUtc(DateTime(2026, 11, 12), DateTime(2026, 11, 12));
    expect(lo, '2026-11-11T17:00:00.000Z');
    expect(hi, '2026-11-12T17:00:00.000Z');
    expect(() => bkkDayRangeUtc(DateTime(2026, 11, 12), DateTime(2026, 11, 11)), throwsArgumentError);
  });

  group('range query (inclusive Thai days)', () {
    late int d1, d2, s1, s2;
    setUp(() async {
      d1 = await db.deviceId('DevA', 'TEST-ADDR-A');
      d2 = await db.deviceId('DevB', 'TEST-ADDR-B');
      s1 = await db.startSession(d1);
      s2 = await db.startSession(d2, source: 'demo');
      db.addReading(s1, m(50), at: bkk(2026, 11, 11).subtract(const Duration(milliseconds: 1))); // 10 Nov 23:59:59.999
      db.addReading(s1, m(51), at: bkk(2026, 11, 11)); // first instant of 11 Nov
      db.addReading(s2, m(52), at: bkk(2026, 11, 12, 12));
      db.addReading(s1, m(53), at: bkk(2026, 11, 13, 23, 59, 59, 999)); // last instant of 13 Nov
      db.addReading(s2, m(54), at: bkk(2026, 11, 14)); // 14 Nov 00:00
      await db.flush();
      await db.addAlert(d1, 'high', 130, 120, sessionId: s1, at: bkk(2026, 11, 11));
      await db.addAlert(d2, 'low', 45, 50, sessionId: s2, at: bkk(2026, 11, 14));
    });

    test('boundaries', () async {
      final rows = await db.queryRange(DateTime(2026, 11, 11), DateTime(2026, 11, 13));
      expect(rows.map((r) => r[5]), [51, 52, 53]);
      expect(rows.first[0], '2026-11-11T00:00:00.000+07:00');
      expect(rows.first[1], '2026-11-10T17:00:00.000Z');
      expect((await db.queryRange(DateTime(2026, 11, 14), DateTime(2026, 11, 14))).map((r) => r[5]), [54]);
      expect((await db.queryRange(DateTime(2026, 11, 10), DateTime(2026, 11, 10))).map((r) => r[5]), [50]);
    });

    test('device + demo filters, alerts, bounds', () async {
      final devB = await db.queryRange(DateTime(2026, 11, 1), DateTime(2026, 11, 30), deviceId: d2);
      expect(devB.map((r) => r[5]), [52, 54]);
      final noDemo = await db.queryRange(DateTime(2026, 11, 1), DateTime(2026, 11, 30), includeDemo: false);
      expect(noDemo.map((r) => r[5]), [50, 51, 53]);
      final al = await db.queryAlerts(DateTime(2026, 11, 11), DateTime(2026, 11, 13));
      expect(al.single.sublist(2, 7), ['DevA', 'TEST-ADDR-A', 'high', 130, 120]);
      final b = (await db.dateBounds())!;
      expect([b.$1, b.$2], [DateTime(2026, 11, 10), DateTime(2026, 11, 14)]);
    });

    test('CSV: BOM, header, device name + address on every row', () async {
      final rows = await db.queryRange(DateTime(2026, 11, 11), DateTime(2026, 11, 13));
      final bytes = buildCsvBytes(exportColumns, rows);
      expect(bytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      final lines = utf8.decode(bytes.sublist(3)).trim().split('\r\n');
      expect(lines.first.split(',').sublist(0, 6), ['timestamp_local', 'timestamp_utc', 'device_name', 'address', 'model', 'bpm']);
      expect(lines.length, 4);
      for (final l in lines.skip(1)) {
        final c = l.split(',');
        expect(c[2], isNotEmpty);
        expect(c[3], isNotEmpty);
      }
    });
  });

  test('CSV quoting and Thai text', () {
    final b = buildCsvBytes(['a', 'b'], [
      ['นาฬิกา, ทดสอบ', 'x"y'],
    ]);
    expect(utf8.decode(b.sublist(3)), 'a,b\r\n"นาฬิกา, ทดสอบ","x""y"\r\n');
  });

  test('end session flushes; reopen recovers unclosed sessions', () async {
    final s = await db.startSession(await db.deviceId('X', 'TEST-ADDR-B'));
    db.addReading(s, m(66), at: bkk(2026, 11, 12, 10, 0, 5));
    await db.endSession(s);
    expect((await db.counts())['readings'], 1);
    expect((await db.db.query('sessions')).single['ended_at_utc'], isNotNull);
  });
}
