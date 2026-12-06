/// Summary report for an export (port of hr_summary.py): per device and per Thai day,
/// mean / min / max / sample std (n-1), alert counts and approximate time above HIGH /
/// below LOW. Rows are HrDatabase.queryRange() rows, alerts are queryAlerts() rows.
library;

import 'dart:math';

import 'hr_db.dart' show buildCsvBytes;

const maxGapSeconds = 3.0;

const deviceColumns = [
  'device_name', 'address', 'first_ts', 'last_ts', 'readings_count', 'mean_bpm', 'min_bpm', 'min_bpm_time',
  'max_bpm', 'max_bpm_time', 'std_bpm', 'high_limit', 'low_limit', 'alerts_high', 'alerts_low',
  'seconds_above_high', 'seconds_below_low',
];
const dayColumns = ['date', 'device_name', 'address', 'readings_count', 'mean_bpm', 'min_bpm', 'max_bpm', 'std_bpm'];

typedef LimitsFn = (int, int) Function(String name, String? address);

class Stats {
  final int n;
  final double? mean, std;
  final int? min, max;
  const Stats(this.n, this.mean, this.min, this.max, this.std);

  factory Stats.of(List<int> v) {
    final n = v.length;
    if (n == 0) return const Stats(0, null, null, null, null);
    final mean = v.fold<int>(0, (a, b) => a + b) / n;
    double? std;
    if (n >= 2) {
      var ss = 0.0;
      for (final x in v) {
        ss += (x - mean) * (x - mean);
      }
      std = sqrt(ss / (n - 1)); // sample standard deviation
    }
    return Stats(n, mean, v.reduce((a, b) => a < b ? a : b), v.reduce((a, b) => a > b ? a : b), std);
  }
}

double? round2(double? v) => v == null ? null : (v * 100).round() / 100;

String localTs(Object? tsLocal) {
  final s = tsLocal as String;
  return s.substring(0, 19).replaceFirst('T', ' ');
}

class Summary {
  final List<Map<String, Object?>> devices;
  final Map<String, Object?>? total;
  final List<Map<String, Object?>> days;
  const Summary(this.devices, this.total, this.days);

  String text() {
    final rows = [...devices, ?total];
    if (rows.isEmpty) return 'No readings in range';
    return rows.map((d) {
      final sd = d['std_bpm'] == null ? '-' : (d['std_bpm'] as double).toStringAsFixed(1);
      return '${d['device_name']}: n ${d['readings_count']} · mean ${(d['mean_bpm'] as double).toStringAsFixed(1)} · '
          'min ${d['min_bpm']} · max ${d['max_bpm']} · SD $sd';
    }).join('\n');
  }
}

/// Seconds each reading represents: gap to the next reading of the same session (capped).
List<double> _durations(List<List<Object?>> rows) {
  final out = List<double>.filled(rows.length, 0);
  final last = <Object?, int>{};
  for (var i = 0; i < rows.length; i++) {
    final sid = rows[i][10];
    final j = last[sid];
    if (j != null) {
      final dt = DateTime.parse(rows[i][1] as String).difference(DateTime.parse(rows[j][1] as String));
      out[j] = min(max(dt.inMilliseconds / 1000.0, 0.0), maxGapSeconds);
    }
    last[sid] = i;
  }
  for (final j in last.values) {
    out[j] = 1.0;
  }
  return out;
}

Summary computeSummary(List<List<Object?>> rows, List<List<Object?>> alerts, {LimitsFn? limits}) {
  final lim = limits ?? (String n, String? a) => (120, 50);
  final dur = _durations(rows);
  final groups = <String, List<int>>{}; // insertion-ordered
  final keyName = <String, (String, String?)>{};
  String gk(String n, Object? a) => '$n\u0000${a ?? ''}';
  for (var i = 0; i < rows.length; i++) {
    final k = gk(rows[i][2] as String, rows[i][3]);
    groups.putIfAbsent(k, () => []).add(i);
    keyName[k] = (rows[i][2] as String, rows[i][3] as String?);
  }
  final hiOf = <int, int>{}, loOf = <int, int>{};

  Map<String, Object?> block(String name, String? addr, List<int> idx, Object hi, Object lo, List<List<Object?>> al) {
    final b = [for (final i in idx) rows[i][5] as int];
    final s = Stats.of(b);
    var imin = idx.first, imax = idx.first;
    for (final i in idx) {
      if ((rows[i][5] as int) < (rows[imin][5] as int)) imin = i;
      if ((rows[i][5] as int) > (rows[imax][5] as int)) imax = i;
    }
    double secs(bool Function(int i) cond) {
      var t = 0.0;
      for (final i in idx) {
        if (cond(i)) t += dur[i];
      }
      return (t * 10).round() / 10;
    }

    return {
      'device_name': name,
      'address': addr ?? '',
      'first_ts': localTs(rows[idx.first][0]),
      'last_ts': localTs(rows[idx.last][0]),
      'readings_count': s.n,
      'mean_bpm': round2(s.mean),
      'min_bpm': s.min,
      'min_bpm_time': localTs(rows[imin][0]),
      'max_bpm': s.max,
      'max_bpm_time': localTs(rows[imax][0]),
      'std_bpm': round2(s.std),
      'high_limit': hi,
      'low_limit': lo,
      'alerts_high': al.where((a) => a[4] == 'high').length,
      'alerts_low': al.where((a) => a[4] == 'low').length,
      'seconds_above_high': secs((i) => (rows[i][5] as int) > hiOf[i]!),
      'seconds_below_low': secs((i) => (rows[i][5] as int) < loOf[i]!),
    };
  }

  final devices = <Map<String, Object?>>[];
  for (final e in groups.entries) {
    final (name, addr) = keyName[e.key]!;
    final (hi, lo) = lim(name, addr);
    for (final i in e.value) {
      hiOf[i] = hi;
      loOf[i] = lo;
    }
    final al = alerts.where((a) => a[2] == name && a[3] == addr).toList();
    devices.add(block(name, addr, e.value, hi, lo, al));
  }
  Map<String, Object?>? total;
  if (groups.length > 1) {
    final idx = [for (var i = 0; i < rows.length; i++) i];
    final his = hiOf.values.toSet(), los = loOf.values.toSet();
    total = block('All devices', '', idx, his.length == 1 ? his.first : 'per device',
        los.length == 1 ? los.first : 'per device', alerts);
  }
  final order = groups.keys.toList();
  final byDay = <String, List<int>>{};
  final dayKey = <String, (String, String)>{};
  for (var i = 0; i < rows.length; i++) {
    final day = (rows[i][0] as String).substring(0, 10);
    final g = gk(rows[i][2] as String, rows[i][3]);
    final k = '$day\u0001$g';
    byDay.putIfAbsent(k, () => []).add(rows[i][5] as int);
    dayKey[k] = (day, g);
  }
  final dayKeys = byDay.keys.toList()
    ..sort((a, b) {
      final (da, ga) = dayKey[a]!;
      final (db, gb) = dayKey[b]!;
      final c = da.compareTo(db);
      return c != 0 ? c : order.indexOf(ga).compareTo(order.indexOf(gb));
    });
  final days = <Map<String, Object?>>[
    for (final k in dayKeys)
      () {
        final (day, g) = dayKey[k]!;
        final (name, addr) = keyName[g]!;
        final s = Stats.of(byDay[k]!);
        return <String, Object?>{
          'date': day, 'device_name': name, 'address': addr ?? '', 'readings_count': s.n,
          'mean_bpm': round2(s.mean), 'min_bpm': s.min, 'max_bpm': s.max, 'std_bpm': round2(s.std),
        };
      }(),
  ];
  return Summary(devices, total, days);
}

String _d(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Summary CSV (UTF-8 BOM): header block, [Per device] table, [Per day] table.
List<int> buildSummaryCsvBytes(Summary s, DateTime start, DateTime end,
    {String filter = 'All devices', String source = '', required String generatedAt}) {
  final rows = <List<Object?>>[
    ['export_range', '${_d(start)} 00:00:00 to ${_d(end)} 23:59:59', 'Thai time (Asia/Bangkok, UTC+7), both dates inclusive'],
    ['generated_at', generatedAt],
    ['filter_device', filter],
    if (source.isNotEmpty) ['filter_source', source],
    ['std_bpm', 'sample standard deviation (n-1); blank if fewer than 2 readings'],
    ['times', 'Thai time; min/max time = first occurrence'],
    ['seconds_above_high / below_low', 'approximate: each reading counts until the next one (max ${maxGapSeconds.toStringAsFixed(0)} s)'],
    [],
    ['[Per device]'],
    deviceColumns,
    for (final d in [...s.devices, ?s.total]) [for (final c in deviceColumns) d[c]],
    if (s.devices.isEmpty) ['(no readings in range)'],
    [],
    ['[Per day]'],
    dayColumns,
    for (final d in s.days) [for (final c in dayColumns) d[c]],
  ];
  return buildCsvBytes(const ['HR Monitor summary report'], rows);
}
