/// SQLite logging (sqflite) - same schema as the Windows app's hr_db.py.
///
///   devices (id, name, address UNIQUE, model, first_seen_utc)
///   sessions(id, device_id, started_at_utc, started_at_local, ended_at_utc, ended_at_local, source)
///   readings(id, session_id, ts_utc, ts_local, bpm, sensor_contact, energy_kj, rr_ms, battery, raw_hex)
///   alerts  (id, device_id, session_id, ts_utc, ts_local, kind 'high'|'low', bpm, threshold)
///   hrv     (id, session_id, window_start/end_utc|local, calculated_at_utc|local, rmssd_ms, sdnn_ms,
///            rr_count, artifacts_removed, source 'watch'|'ppg', mean_hr, window_s)      -- schema v2
///   readings_1min(id, session_id, minute_start_utc|local, bpm_mean, bpm_min, bpm_max, sample_count,
///            rr_count, rr_ms_mean)  -- roll-up of readings older than 14 days    -- schema v2
///   hrv_hourly(id, device_id, hour_start/end_utc|local, calculated_at_utc|local, rmssd_mean_ms,
///            sdnn_mean_ms, window_count, baseline_ln_rmssd, baseline_sd, baseline_hours, z_score,
///            status, data_source)                                                         -- schema v2
///
/// ts_utc = 'YYYY-MM-DDTHH:MM:SS.mmmZ' (fixed width -> sorts as text), ts_local = ISO +07:00.
/// Readings are buffered and written in one batch every few seconds (WAL mode).
library;

import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import 'bkk_time.dart';
import 'hr_parser.dart';
import 'hrv.dart';
import 'hrv_hourly.dart';

const schemaVersion = 2;

/// Raw `readings` older than this are rolled up into `readings_1min` and deleted.
/// `hrv` and `hrv_hourly` are never pruned.
const readingsRetentionDays = 14;

const exportColumns = [
  'timestamp_local', 'timestamp_utc', 'device_name', 'address', 'model', 'bpm',
  'sensor_contact', 'energy_kj', 'rr_ms', 'battery', 'session_id', 'source',
];
const hrvColumns = [
  'calculated_at_local', 'calculated_at_utc', 'window_start_local', 'window_end_local', 'window_start_utc',
  'window_end_utc', 'device_name', 'address', 'session_id', 'rmssd_ms', 'sdnn_ms', 'rr_count',
  'artifacts_removed', 'mean_hr', 'source', 'window_s', 'session_source',
];
const hrvHourlyColumns = [
  'calculated_at_local', 'calculated_at_utc', 'hour_start_local', 'hour_end_local', 'hour_start_utc',
  'hour_end_utc', 'device_name', 'address', 'rmssd_mean_ms', 'sdnn_mean_ms', 'window_count',
  'baseline_ln_rmssd', 'baseline_sd', 'baseline_hours', 'z_score', 'status', 'data_source',
];
const readings1minColumns = [
  'minute_start_local', 'minute_start_utc', 'device_name', 'address', 'bpm_mean', 'bpm_min', 'bpm_max',
  'sample_count', 'rr_count', 'rr_ms_mean', 'session_id', 'session_source',
];
const alertColumns = [
  'timestamp_local', 'timestamp_utc', 'device_name', 'address', 'kind', 'bpm', 'threshold', 'session_id',
];

String _p2(int v) => v.toString().padLeft(2, '0');
String _p3(int v) => v.toString().padLeft(3, '0');

String utcIso(DateTime t) {
  final u = t.toUtc();
  return '${u.year}-${_p2(u.month)}-${_p2(u.day)}T${_p2(u.hour)}:${_p2(u.minute)}:${_p2(u.second)}.${_p3(u.millisecond)}Z';
}

/// [start 00:00 BKK, (end+1) 00:00 BKK) as UTC text bounds. Only y/m/d of the args are used;
/// both days are inclusive.
(String, String) bkkDayRangeUtc(DateTime start, DateTime end) {
  final s = DateTime.utc(start.year, start.month, start.day);
  final e = DateTime.utc(end.year, end.month, end.day);
  if (e.isBefore(s)) throw ArgumentError('end date is before start date');
  return (utcIso(s.subtract(bkkOffset)), utcIso(e.add(const Duration(days: 1)).subtract(bkkOffset)));
}

class HrDatabase {
  final Database db;
  final String path;
  final Duration flushInterval;
  final int maxBuffer;
  final List<List<Object?>> _buf = [];
  final Set<int> _openSessions = {};
  DateTime _lastFlush = DateTime.now();
  Future<void>? _flushing;

  HrDatabase._(this.db, this.path, this.flushInterval, this.maxBuffer);

  static Future<HrDatabase> open(String path,
      {DatabaseFactory? factory, Duration flushInterval = const Duration(seconds: 3), int maxBuffer = 500}) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(path,
        options: OpenDatabaseOptions(
          version: schemaVersion,
          onConfigure: (db) async {
            await db.rawQuery('PRAGMA journal_mode=WAL');
            await db.execute('PRAGMA foreign_keys=ON');
          },
          onCreate: (db, v) async {
            final b = db.batch();
            for (final sql in [..._schemaV1, ..._schemaV2]) {
              b.execute(sql);
            }
            await b.commit(noResult: true);
          },
          // v1 -> v2: only ADDS the hrv tables; existing data is untouched.
          onUpgrade: (db, from, to) async {
            if (from < 2) {
              final b = db.batch();
              for (final sql in _schemaV2) {
                b.execute(sql);
              }
              await b.commit(noResult: true);
            }
          },
        ));
    final h = HrDatabase._(db, path, flushInterval, maxBuffer);
    await h._recoverUnclosed();
    return h;
  }

  /// Schema version 1 (kept verbatim so the migration can be tested).
  static const schemaV1 = _schemaV1;
  static const _schemaV1 = [
    '''CREATE TABLE devices (id INTEGER PRIMARY KEY, name TEXT NOT NULL, address TEXT UNIQUE,
       model TEXT, first_seen_utc TEXT NOT NULL)''',
    '''CREATE TABLE sessions (id INTEGER PRIMARY KEY, device_id INTEGER NOT NULL REFERENCES devices(id),
       started_at_utc TEXT NOT NULL, started_at_local TEXT NOT NULL, ended_at_utc TEXT,
       ended_at_local TEXT, source TEXT NOT NULL DEFAULT 'ble')''',
    '''CREATE TABLE readings (id INTEGER PRIMARY KEY, session_id INTEGER NOT NULL REFERENCES sessions(id),
       ts_utc TEXT NOT NULL, ts_local TEXT NOT NULL, bpm INTEGER NOT NULL, sensor_contact INTEGER,
       energy_kj INTEGER, rr_ms TEXT, battery INTEGER, raw_hex TEXT)''',
    '''CREATE TABLE alerts (id INTEGER PRIMARY KEY, device_id INTEGER NOT NULL REFERENCES devices(id),
       session_id INTEGER REFERENCES sessions(id), ts_utc TEXT NOT NULL, ts_local TEXT NOT NULL,
       kind TEXT NOT NULL CHECK (kind IN ('high', 'low')), bpm INTEGER NOT NULL, threshold INTEGER NOT NULL)''',
    'CREATE INDEX idx_readings_session_ts ON readings(session_id, ts_utc)',
    'CREATE INDEX idx_readings_ts ON readings(ts_utc)',
    'CREATE INDEX idx_alerts_ts ON alerts(ts_utc)',
    'CREATE INDEX idx_sessions_device ON sessions(device_id)',
  ];

  static const _schemaV2 = [
    '''CREATE TABLE hrv (id INTEGER PRIMARY KEY, session_id INTEGER NOT NULL REFERENCES sessions(id),
       window_start_utc TEXT NOT NULL, window_end_utc TEXT NOT NULL,
       window_start_local TEXT NOT NULL, window_end_local TEXT NOT NULL,
       calculated_at_utc TEXT NOT NULL, calculated_at_local TEXT NOT NULL,
       rmssd_ms REAL NOT NULL, sdnn_ms REAL NOT NULL, rr_count INTEGER NOT NULL,
       artifacts_removed INTEGER NOT NULL, source TEXT NOT NULL CHECK (source IN ('watch', 'ppg')),
       mean_hr REAL, window_s INTEGER NOT NULL DEFAULT 300)''',
    'CREATE INDEX idx_hrv_session_end ON hrv(session_id, window_end_utc)',
    'CREATE INDEX idx_hrv_calc ON hrv(calculated_at_utc)',
    '''CREATE TABLE hrv_hourly (id INTEGER PRIMARY KEY, device_id INTEGER NOT NULL REFERENCES devices(id),
       hour_start_utc TEXT NOT NULL, hour_end_utc TEXT NOT NULL,
       hour_start_local TEXT NOT NULL, hour_end_local TEXT NOT NULL,
       calculated_at_utc TEXT NOT NULL, calculated_at_local TEXT NOT NULL,
       rmssd_mean_ms REAL, sdnn_mean_ms REAL, window_count INTEGER NOT NULL,
       baseline_ln_rmssd REAL, baseline_sd REAL, baseline_hours INTEGER NOT NULL DEFAULT 0, z_score REAL,
       status TEXT NOT NULL CHECK (status IN ('insufficient', 'building_baseline', 'balanced', 'unbalanced', 'low')),
       data_source TEXT NOT NULL DEFAULT 'ble', UNIQUE (device_id, data_source, hour_start_utc))''',
    'CREATE INDEX idx_hrv_hourly_dev ON hrv_hourly(device_id, hour_start_utc)',
    'CREATE INDEX idx_hrv_hourly_calc ON hrv_hourly(calculated_at_utc)',
    '''CREATE TABLE readings_1min (id INTEGER PRIMARY KEY, session_id INTEGER NOT NULL REFERENCES sessions(id),
       minute_start_utc TEXT NOT NULL, minute_start_local TEXT NOT NULL, bpm_mean REAL NOT NULL,
       bpm_min INTEGER NOT NULL, bpm_max INTEGER NOT NULL, sample_count INTEGER NOT NULL,
       rr_count INTEGER NOT NULL DEFAULT 0, rr_ms_mean REAL, UNIQUE (session_id, minute_start_utc))''',
    'CREATE INDEX idx_readings_1min_ts ON readings_1min(minute_start_utc)',
  ];

  /// Sessions left open by a crash / killed process: end them at their last reading.
  Future<void> _recoverUnclosed() async {
    await db.execute('''UPDATE sessions SET
        ended_at_utc = COALESCE((SELECT MAX(ts_utc) FROM readings r WHERE r.session_id = sessions.id), started_at_utc),
        ended_at_local = COALESCE((SELECT MAX(ts_local) FROM readings r WHERE r.session_id = sessions.id), started_at_local)
        WHERE ended_at_utc IS NULL''');
  }

  // ------------------------------------------------------------------ writes
  Future<int> deviceId(String name, String? address, [String? model]) async {
    final addr = address?.toUpperCase();
    final rows = addr != null
        ? await db.query('devices', columns: ['id'], where: 'address = ?', whereArgs: [addr])
        : await db.query('devices', columns: ['id'], where: 'address IS NULL AND name = ?', whereArgs: [name]);
    if (rows.isNotEmpty) {
      final id = rows.first['id'] as int;
      await db.rawUpdate('UPDATE devices SET name = ?, model = COALESCE(?, model) WHERE id = ?', [name, model, id]);
      return id;
    }
    return db.insert('devices', {'name': name, 'address': addr, 'model': model, 'first_seen_utc': utcIso(DateTime.now())});
  }

  Future<int> startSession(int deviceId, {String source = 'ble', DateTime? at}) async {
    final t = at ?? DateTime.now();
    final id = await db.insert('sessions', {
      'device_id': deviceId, 'started_at_utc': utcIso(t), 'started_at_local': isoBkk(t), 'source': source,
    });
    _openSessions.add(id);
    return id;
  }

  Future<void> endSession(int sessionId, {DateTime? at}) async {
    await flush();
    final t = at ?? DateTime.now();
    await db.rawUpdate('UPDATE sessions SET ended_at_utc = ?, ended_at_local = ? WHERE id = ? AND ended_at_utc IS NULL',
        [utcIso(t), isoBkk(t), sessionId]);
    _openSessions.remove(sessionId);
  }

  /// Buffered; written by [flush] / [maybeFlush].
  void addReading(int sessionId, HrMeasurement m, {int? battery, List<int>? raw, DateTime? at}) {
    final t = at ?? DateTime.now();
    _buf.add([
      sessionId, utcIso(t), isoBkk(t), m.bpm,
      m.sensorContact == null ? null : (m.sensorContact! ? 1 : 0),
      m.energyExpended,
      m.rrIntervalsMs.isEmpty ? null : m.rrIntervalsMs.map((r) => r.round()).join(' '),
      battery, raw == null ? null : toHex(raw),
    ]);
    if (_buf.length >= maxBuffer) flush();
  }

  int get pending => _buf.length;

  Future<int> maybeFlush() async {
    if (_buf.isNotEmpty && DateTime.now().difference(_lastFlush) >= flushInterval) return flush();
    return 0;
  }

  /// Writes all buffered readings in one transaction (serialised: never two at once).
  Future<int> flush() async {
    while (_flushing != null) {
      await _flushing;
    }
    if (_buf.isEmpty) {
      _lastFlush = DateTime.now();
      return 0;
    }
    final rows = List<List<Object?>>.from(_buf);
    _buf.clear();
    final f = db.transaction((txn) async {
      final b = txn.batch();
      for (final r in rows) {
        b.rawInsert(
            'INSERT INTO readings(session_id, ts_utc, ts_local, bpm, sensor_contact, energy_kj, rr_ms, battery, raw_hex) '
            'VALUES (?,?,?,?,?,?,?,?,?)',
            r);
      }
      await b.commit(noResult: true);
    });
    _flushing = f;
    try {
      await f;
    } finally {
      _flushing = null;
    }
    _lastFlush = DateTime.now();
    return rows.length;
  }

  /// One row per 5-minute calculation (written immediately: rare).
  Future<int> addHrv(int sessionId, HrvResult r) => db.insert('hrv', {
        'session_id': sessionId,
        'window_start_utc': utcIso(r.windowStart), 'window_end_utc': utcIso(r.windowEnd),
        'window_start_local': isoBkk(r.windowStart), 'window_end_local': isoBkk(r.windowEnd),
        'calculated_at_utc': utcIso(r.calculatedAt), 'calculated_at_local': isoBkk(r.calculatedAt),
        'rmssd_ms': r.rmssd, 'sdnn_ms': r.sdnn, 'rr_count': r.count, 'artifacts_removed': r.artifacts,
        'source': r.source.db, 'mean_hr': r.meanHr, 'window_s': r.windowSeconds,
      });

  Future<int> hrvCount() async => Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM hrv')) ?? 0;
  Future<int> hrvHourlyCount() async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM hrv_hourly')) ?? 0;

  static DateTime _hourFloor(DateTime t) {
    final u = t.toUtc();
    return DateTime.utc(u.year, u.month, u.day, u.hour); // Thai clock hours = UTC hours (offset +7:00)
  }

  Future<void> insertHourly(int deviceId, DateTime hourStart, HourAggregate agg, HourVerdict v,
      {required String dataSource, DateTime? calculatedAt}) async {
    final end = hourStart.add(const Duration(hours: 1));
    final calc = calculatedAt ?? DateTime.now();
    await db.insert(
        'hrv_hourly',
        {
          'device_id': deviceId, 'hour_start_utc': utcIso(hourStart), 'hour_end_utc': utcIso(end),
          'hour_start_local': isoBkk(hourStart), 'hour_end_local': isoBkk(end),
          'calculated_at_utc': utcIso(calc), 'calculated_at_local': isoBkk(calc),
          'rmssd_mean_ms': agg.rmssdMean, 'sdnn_mean_ms': agg.sdnnMean, 'window_count': agg.windowCount,
          'baseline_ln_rmssd': v.baseline.hours == 0 ? null : v.baseline.meanLn,
          'baseline_sd': v.baseline.hours == 0 ? null : v.baseline.sd,
          'baseline_hours': v.baseline.hours, 'z_score': v.z, 'status': v.status.db, 'data_source': dataSource,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Retention: aggregate raw readings older than [readingsRetentionDays] days (cut at a whole
  /// minute) into `readings_1min`, then delete those raw rows - all in ONE transaction, so it is
  /// safe to call repeatedly (at app start and hourly). Returns (rolled-up minutes, deleted rows).
  Future<(int, int)> rollupOldReadings(DateTime now, {int retentionDays = readingsRetentionDays, int chunk = 5000}) async {
    await flush();
    final c = now.toUtc().subtract(Duration(days: retentionDays));
    final cutoff = utcIso(DateTime.utc(c.year, c.month, c.day, c.hour, c.minute));
    var minutes = 0, deleted = 0;
    await db.transaction((txn) async {
      while (true) {
        final rows = await txn.rawQuery(
            'SELECT id, session_id, ts_utc, bpm, rr_ms FROM readings WHERE ts_utc < ? ORDER BY session_id, ts_utc, id LIMIT ?',
            [cutoff, chunk]);
        if (rows.isEmpty) break;
        String key(Map<String, Object?> r) => '${r['session_id']}|${(r['ts_utc'] as String).substring(0, 16)}';
        var usable = rows;
        if (rows.length == chunk) {
          // the last minute may continue in the next chunk: leave it for the next round
          final lastKey = key(rows.last);
          usable = rows.where((r) => key(r) != lastKey).toList();
          if (usable.isEmpty) {
            // a single minute fills the whole chunk: load that whole minute explicitly
            final m = (rows.first['ts_utc'] as String).substring(0, 16);
            final start = DateTime.parse('$m:00.000Z');
            usable = await txn.rawQuery(
                'SELECT id, session_id, ts_utc, bpm, rr_ms FROM readings WHERE session_id = ? AND ts_utc >= ? AND ts_utc < ? '
                'ORDER BY ts_utc, id',
                [rows.first['session_id'], utcIso(start), utcIso(start.add(const Duration(minutes: 1)))]);
          }
        }
        final groups = <String, List<Map<String, Object?>>>{};
        for (final r in usable) {
          groups.putIfAbsent(key(r), () => []).add(r);
        }
        final b = txn.batch();
        for (final g in groups.values) {
          final bpms = [for (final r in g) r['bpm'] as int];
          var rrN = 0;
          var rrSum = 0.0;
          for (final r in g) {
            final t = (r['rr_ms'] as String?)?.trim();
            if (t == null || t.isEmpty) continue;
            for (final v in t.split(' ')) {
              final d = double.tryParse(v);
              if (d != null) {
                rrN++;
                rrSum += d;
              }
            }
          }
          final minute = DateTime.parse('${(g.first['ts_utc'] as String).substring(0, 16)}:00.000Z');
          b.rawInsert(
              'INSERT OR IGNORE INTO readings_1min(session_id, minute_start_utc, minute_start_local, bpm_mean, bpm_min, '
              'bpm_max, sample_count, rr_count, rr_ms_mean) VALUES (?,?,?,?,?,?,?,?,?)',
              [
                g.first['session_id'], utcIso(minute), isoBkk(minute),
                bpms.reduce((a, e) => a + e) / bpms.length,
                bpms.reduce(min), bpms.reduce(max), bpms.length, rrN, rrN == 0 ? null : rrSum / rrN,
              ]);
        }
        await b.commit(noResult: true);
        minutes += groups.length;
        final ids = [for (final r in usable) r['id'] as int];
        for (var i = 0; i < ids.length; i += 500) {
          final part = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
          await txn.rawDelete('DELETE FROM readings WHERE id IN (${List.filled(part.length, '?').join(',')})', part);
        }
        deleted += ids.length;
      }
    });
    return (minutes, deleted);
  }

  Future<int> readings1minCount() async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM readings_1min')) ?? 0;

  Future<List<List<Object?>>> queryReadings1min(DateTime start, DateTime end,
      {int? deviceId, bool includeDemo = true}) async {
    final (lo, hi) = bkkDayRangeUtc(start, end);
    final args = <Object?>[lo, hi];
    final rows = await db.rawQuery(
        'SELECT m.minute_start_local, m.minute_start_utc, d.name, d.address, m.bpm_mean, m.bpm_min, m.bpm_max, '
        'm.sample_count, m.rr_count, m.rr_ms_mean, m.session_id, s.source FROM readings_1min m '
        'JOIN sessions s ON s.id = m.session_id JOIN devices d ON d.id = s.device_id '
        'WHERE m.minute_start_utc >= ? AND m.minute_start_utc < ?${_filters(args, deviceId, includeDemo)} '
        'ORDER BY m.minute_start_utc, m.id',
        args);
    return [for (final r in rows) r.values.toList()];
  }

  /// Mean RMSSD of the valid past hours (last [baselineDays] days, before [hourStart]).
  Future<List<double>> pastHourlyRmssd(int deviceId, DateTime hourStart, String dataSource) async {
    final lo = utcIso(hourStart.subtract(const Duration(days: baselineDays)));
    final rows = await db.rawQuery(
        'SELECT rmssd_mean_ms FROM hrv_hourly WHERE device_id = ? AND data_source = ? AND hour_start_utc >= ? '
        'AND hour_start_utc < ? AND window_count >= ? AND rmssd_mean_ms IS NOT NULL ORDER BY hour_start_utc',
        [deviceId, dataSource, lo, utcIso(hourStart), hourlyMinWindows]);
    return [for (final r in rows) (r['rmssd_mean_ms'] as num).toDouble()];
  }

  /// Summarise every COMPLETED clock hour (before [now]'s hour) that has 5-min windows but no
  /// hourly row yet - also catches up hours that ended while the app was closed.
  /// [dataSource] = sessions.source ('ble' | 'demo'). Returns the number of hours written.
  Future<int> finalizeHours(int deviceId, DateTime now, {String dataSource = 'ble'}) async {
    final cur = _hourFloor(now);
    final rows = await db.rawQuery(
        'SELECT h.calculated_at_utc AS t, h.rmssd_ms AS r, h.sdnn_ms AS s FROM hrv h JOIN sessions s ON s.id = h.session_id '
        'WHERE s.device_id = ? AND s.source = ? AND h.calculated_at_utc < ? ORDER BY h.calculated_at_utc',
        [deviceId, dataSource, utcIso(cur)]);
    final byHour = <String, List<WindowValue>>{};
    for (final r in rows) {
      byHour.putIfAbsent((r['t'] as String).substring(0, 13), () => []).add(
          WindowValue((r['r'] as num).toDouble(), (r['s'] as num).toDouble()));
    }
    var written = 0;
    for (final e in byHour.entries) {
      final start = DateTime.parse('${e.key}:00:00Z');
      final exists = await db.query('hrv_hourly',
          columns: ['id'],
          where: 'device_id = ? AND data_source = ? AND hour_start_utc = ?',
          whereArgs: [deviceId, dataSource, utcIso(start)]);
      if (exists.isNotEmpty) continue;
      final agg = aggregateHour(e.value)!;
      final v = evaluateHour(agg, await pastHourlyRmssd(deviceId, start, dataSource));
      await insertHourly(deviceId, start, agg, v,
          dataSource: dataSource, calculatedAt: start.add(const Duration(hours: 1)).isAfter(now) ? now : start.add(const Duration(hours: 1)));
      written++;
    }
    return written;
  }

  /// Latest [limit] hourly summaries, oldest first.
  Future<List<HourlyRow>> recentHourly(int deviceId, String dataSource, {int limit = 24}) async {
    final rows = await db.query('hrv_hourly',
        where: 'device_id = ? AND data_source = ?', whereArgs: [deviceId, dataSource],
        orderBy: 'hour_start_utc DESC', limit: limit);
    return [
      for (final r in rows.reversed)
        HourlyRow(
          hourStart: DateTime.parse(r['hour_start_utc'] as String),
          rmssdMean: (r['rmssd_mean_ms'] as num?)?.toDouble(),
          sdnnMean: (r['sdnn_mean_ms'] as num?)?.toDouble(),
          windowCount: r['window_count'] as int,
          baselineHours: r['baseline_hours'] as int,
          z: (r['z_score'] as num?)?.toDouble(),
          status: HrvHourStatusText.parse(r['status'] as String),
        )
    ];
  }

  /// DEMO ONLY: seed 34 past hours of synthetic hourly history (data_source 'demo') so every
  /// status can be seen. Statuses are produced by the real baseline/classification code.
  Future<void> seedDemoHourly(int deviceId, DateTime now) async {
    final have = await db.query('hrv_hourly',
        columns: ['id'], where: "device_id = ? AND data_source = 'demo'", whereArgs: [deviceId], limit: 1);
    if (have.isNotEmpty) return;
    final cur = _hourFloor(now);
    const n = 34;
    const overrides = {29: 44.0, 30: 38.0, 31: 32.0, 32: 58.0, 33: 45.5};
    for (var i = 0; i < n; i++) {
      final start = cur.subtract(Duration(hours: n - i));
      var rmssd = i < 25
          ? 45 * exp(0.16 * sin(i * 1.7) + 0.09 * cos(i * 0.6))
          : 45 * exp(0.05 * sin(i * 1.3));
      rmssd = overrides[i] ?? rmssd;
      var windows = 10 + (i % 3);
      if (i == 22) windows = 3; // an 'insufficient' hour
      final agg = HourAggregate(rmssd, rmssd * 1.22, windows);
      final v = evaluateHour(agg, await pastHourlyRmssd(deviceId, start, 'demo'));
      await insertHourly(deviceId, start, agg, v,
          dataSource: 'demo', calculatedAt: start.add(const Duration(hours: 1)));
    }
  }

  Future<List<List<Object?>>> queryHrv(DateTime start, DateTime end, {int? deviceId, bool includeDemo = true}) async {
    final (lo, hi) = bkkDayRangeUtc(start, end);
    final args = <Object?>[lo, hi];
    final rows = await db.rawQuery(
        'SELECT h.calculated_at_local, h.calculated_at_utc, h.window_start_local, h.window_end_local, '
        'h.window_start_utc, h.window_end_utc, d.name, d.address, h.session_id, h.rmssd_ms, h.sdnn_ms, '
        'h.rr_count, h.artifacts_removed, h.mean_hr, h.source, h.window_s, s.source AS session_source '
        'FROM hrv h JOIN sessions s ON s.id = h.session_id JOIN devices d ON d.id = s.device_id '
        'WHERE h.calculated_at_utc >= ? AND h.calculated_at_utc < ?'
        '${_filters(args, deviceId, includeDemo)} ORDER BY h.calculated_at_utc, h.id',
        args);
    return [for (final r in rows) r.values.toList()];
  }

  Future<List<List<Object?>>> queryHrvHourly(DateTime start, DateTime end,
      {int? deviceId, bool includeDemo = true}) async {
    final (lo, hi) = bkkDayRangeUtc(start, end);
    final args = <Object?>[lo, hi];
    var w = '';
    if (deviceId != null) {
      w += ' AND d.id = ?';
      args.add(deviceId);
    }
    if (!includeDemo) w += " AND h.data_source <> 'demo'";
    final rows = await db.rawQuery(
        'SELECT h.calculated_at_local, h.calculated_at_utc, h.hour_start_local, h.hour_end_local, '
        'h.hour_start_utc, h.hour_end_utc, d.name, d.address, h.rmssd_mean_ms, h.sdnn_mean_ms, h.window_count, '
        'h.baseline_ln_rmssd, h.baseline_sd, h.baseline_hours, h.z_score, h.status, h.data_source '
        'FROM hrv_hourly h JOIN devices d ON d.id = h.device_id '
        'WHERE h.hour_start_utc >= ? AND h.hour_start_utc < ?$w ORDER BY h.hour_start_utc, h.id',
        args);
    return [for (final r in rows) r.values.toList()];
  }

  /// Alerts are rare: written immediately.
  Future<int> addAlert(int deviceId, String kind, int bpm, int threshold, {int? sessionId, DateTime? at}) async {
    final t = at ?? DateTime.now();
    return db.insert('alerts', {
      'device_id': deviceId, 'session_id': sessionId, 'ts_utc': utcIso(t), 'ts_local': isoBkk(t),
      'kind': kind, 'bpm': bpm, 'threshold': threshold,
    });
  }

  Future<void> close() async {
    await flush();
    for (final s in _openSessions.toList()) {
      await endSession(s);
    }
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await db.close();
  }

  // ------------------------------------------------------------------ reads
  Future<Map<String, int>> counts() async => {
        for (final t in const ['devices', 'sessions', 'readings', 'alerts'])
          t: Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $t')) ?? 0,
      };

  Future<List<Map<String, Object?>>> devices() => db.query('devices', orderBy: 'name');

  /// First / last reading day (Thai time) or null when empty.
  Future<(DateTime, DateTime)?> dateBounds() async {
    final r = (await db.rawQuery('SELECT MIN(a) AS a, MAX(b) AS b FROM ('
            'SELECT MIN(ts_local) AS a, MAX(ts_local) AS b FROM readings UNION ALL '
            'SELECT MIN(minute_start_local), MAX(minute_start_local) FROM readings_1min)'))
        .first;
    if (r['a'] == null) return null;
    DateTime d(String s) => DateTime.parse(s.substring(0, 10));
    return (d(r['a'] as String), d(r['b'] as String));
  }

  String _filters(List<Object?> args, int? deviceId, bool includeDemo, {String alias = 'd', bool sessions = true}) {
    var w = '';
    if (deviceId != null) {
      w += ' AND $alias.id = ?';
      args.add(deviceId);
    }
    if (!includeDemo && sessions) w += " AND s.source <> 'demo'";
    return w;
  }

  /// Readings from start 00:00 to end 23:59:59.999 Thai time (both inclusive), oldest first.
  Future<List<List<Object?>>> queryRange(DateTime start, DateTime end, {int? deviceId, bool includeDemo = true}) async {
    await flush();
    final (lo, hi) = bkkDayRangeUtc(start, end);
    final args = <Object?>[lo, hi];
    final rows = await db.rawQuery(
        'SELECT r.ts_local, r.ts_utc, d.name, d.address, d.model, r.bpm, r.sensor_contact, r.energy_kj, '
        'r.rr_ms, r.battery, r.session_id, s.source FROM readings r JOIN sessions s ON s.id = r.session_id '
        'JOIN devices d ON d.id = s.device_id WHERE r.ts_utc >= ? AND r.ts_utc < ?'
        '${_filters(args, deviceId, includeDemo)} ORDER BY r.ts_utc, r.id',
        args);
    return [for (final r in rows) r.values.toList()];
  }

  Future<List<List<Object?>>> queryAlerts(DateTime start, DateTime end, {int? deviceId, bool includeDemo = true}) async {
    final (lo, hi) = bkkDayRangeUtc(start, end);
    final args = <Object?>[lo, hi];
    final rows = await db.rawQuery(
        'SELECT a.ts_local, a.ts_utc, d.name, d.address, a.kind, a.bpm, a.threshold, a.session_id '
        'FROM alerts a JOIN devices d ON d.id = a.device_id LEFT JOIN sessions s ON s.id = a.session_id '
        "WHERE a.ts_utc >= ? AND a.ts_utc < ?${_filters(args, deviceId, true)}"
        "${includeDemo ? '' : " AND COALESCE(s.source, '') <> 'demo'"} ORDER BY a.ts_utc, a.id",
        args);
    return [for (final r in rows) r.values.toList()];
  }
}

/// CSV text with UTF-8 BOM (Excel then shows Thai correctly). RFC-4180 quoting.
List<int> buildCsvBytes(List<String> columns, List<List<Object?>> rows) {
  String cell(Object? v) {
    final s = v?.toString() ?? '';
    return (s.contains(',') || s.contains('"') || s.contains('\n')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final sb = StringBuffer()..write('${columns.join(',')}\r\n');
  for (final r in rows) {
    sb.write('${r.map(cell).join(',')}\r\n');
  }
  return [0xEF, 0xBB, 0xBF, ...utf8.encode(sb.toString())];
}
