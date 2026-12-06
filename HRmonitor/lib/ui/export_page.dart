import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../bkk_time.dart';
import '../hr_db.dart';
import '../hr_export.dart';
import '../hr_summary.dart';
import '../monitor_controller.dart';

/// Export readings (+ alerts) from SQLite for a Thai-time date range, then share.
class ExportPage extends StatefulWidget {
  final MonitorController controller;
  const ExportPage({super.key, required this.controller});
  @override
  State<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  HrDatabase? get db => widget.controller.db;
  DateTime? first, last;
  late DateTime start, end;
  int? deviceId;
  bool includeDemo = true;
  bool asZip = true;
  List<Map<String, Object?>> devices = [];
  Map<String, int> counts = {};
  int? nReadings, nAlerts, nHrv, nHourly, nMin;
  String? result;
  bool busy = false;

  static DateTime _today() {
    final b = DateTime.now().toUtc().add(const Duration(hours: 7));
    return DateTime(b.year, b.month, b.day);
  }

  static String _d(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    start = end = _today();
    _load();
  }

  Future<void> _load() async {
    final d = db;
    if (d == null) return;
    await d.flush();
    final b = await d.dateBounds();
    devices = await d.devices();
    counts = await d.counts();
    if (b != null) {
      first = b.$1;
      last = b.$2;
      start = b.$1;
      end = b.$2;
    }
    await _preview();
  }

  Future<void> _preview() async {
    final d = db;
    if (d == null || end.isBefore(start)) {
      setState(() => nReadings = nAlerts = nHrv = nHourly = nMin = null);
      return;
    }
    final r = await d.queryRange(start, end, deviceId: deviceId, includeDemo: includeDemo);
    final a = await d.queryAlerts(start, end, deviceId: deviceId, includeDemo: includeDemo);
    final h = await d.queryHrv(start, end, deviceId: deviceId, includeDemo: includeDemo);
    final hh = await d.queryHrvHourly(start, end, deviceId: deviceId, includeDemo: includeDemo);
    final mm = await d.queryReadings1min(start, end, deviceId: deviceId, includeDemo: includeDemo);
    if (mounted) {
      setState(() {
        nReadings = r.length;
        nAlerts = a.length;
        nHrv = h.length;
        nHourly = hh.length;
        nMin = mm.length;
      });
    }
  }

  Future<void> _pick(bool isStart) async {
    final cur = isStart ? start : end;
    final picked = await showDatePicker(
      context: context,
      initialDate: cur,
      firstDate: DateTime(2020),
      lastDate: _today().add(const Duration(days: 1)),
      helpText: isStart ? 'Start date (Thai time)' : 'End date (inclusive)',
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        start = picked;
        if (end.isBefore(start)) end = start;
      } else {
        end = picked;
        if (end.isBefore(start)) start = end;
      }
      result = null;
    });
    await _preview();
  }

  Future<void> _export() async {
    final d = db;
    if (d == null) return;
    setState(() => busy = true);
    try {
      final rows = await d.queryRange(start, end, deviceId: deviceId, includeDemo: includeDemo);
      final alerts = await d.queryAlerts(start, end, deviceId: deviceId, includeDemo: includeDemo);
      final c = widget.controller;
      final summary = computeSummary(rows, alerts, limits: (name, addr) {
        for (final dev in c.registry) {
          if (dev.matches(addr ?? '', name)) {
            final (h, l, _) = c.limitsFor(dev.key);
            return (h, l);
          }
        }
        return (c.alertHigh, c.alertLow);
      });
      final filter = deviceId == null
          ? 'All devices'
          : devices.where((x) => x['id'] == deviceId).map((x) => '${x['name']} (${x['address'] ?? ''})').join();
      final sources = rows.map((r) => r[11] as String).toSet().toList()..sort();
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}exports');
      await dir.create(recursive: true);
      final base = 'hr_export_${_d(start).replaceAll('-', '')}_${_d(end).replaceAll('-', '')}';
      final files = buildExportFiles(base, rows, alerts, summary, start, end,
          filter: '$filter${includeDemo ? '' : ' (demo excluded)'}', source: sources.join(', '),
          generatedAt: isoBkk(DateTime.now()));
      // HRV (5-min windows), hourly HRV status and the 1-minute roll-up of readings older than 14 days
      final hrv = await d.queryHrv(start, end, deviceId: deviceId, includeDemo: includeDemo);
      final hourly = await d.queryHrvHourly(start, end, deviceId: deviceId, includeDemo: includeDemo);
      final minute = await d.queryReadings1min(start, end, deviceId: deviceId, includeDemo: includeDemo);
      files['${base}_hrv.csv'] = buildCsvBytes(hrvColumns, hrv);
      files['${base}_hrv_hourly.csv'] = buildCsvBytes(hrvHourlyColumns, hourly);
      files['${base}_readings_1min.csv'] = buildCsvBytes(readings1minColumns, minute);
      final List<XFile> share;
      String where;
      if (asZip) {
        final z = File('${dir.path}${Platform.pathSeparator}$base.zip');
        await z.writeAsBytes(buildExportZip(files));
        share = [XFile(z.path, mimeType: 'application/zip')];
        where = '${z.path}\n(${files.keys.join(', ')})';
      } else {
        share = [];
        for (final e in files.entries) {
          final f = File('${dir.path}${Platform.pathSeparator}${e.key}');
          await f.writeAsBytes(e.value);
          share.add(XFile(f.path, mimeType: 'text/csv'));
        }
        where = share.map((x) => x.path).join('\n');
      }
      setState(() => result = 'Saved ${rows.length} readings, ${minute.length} one-minute roll-ups, ${alerts.length} alerts, '
          '${hrv.length} HRV (5-min), ${hourly.length} HRV (hourly):\n$where\n\n${summary.text()}');
      await SharePlus.instance.share(ShareParams(
        files: share,
        text: 'Heart-rate export ${_d(start)} – ${_d(end)} (Thai time)',
      ));
    } catch (e) {
      setState(() => result = 'Export failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _shareDb() async {
    final d = db;
    if (d == null) return;
    await d.flush();
    await d.db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await SharePlus.instance.share(ShareParams(files: [XFile(d.path)], text: 'HR Monitor SQLite database'));
  }

  @override
  Widget build(BuildContext context) {
    final d = db;
    return Scaffold(
      appBar: AppBar(title: const Text('Export from database')),
      body: d == null
          ? const Center(child: Text('Database is not available'))
          : ListView(padding: const EdgeInsets.all(12), children: [
              Text(first == null ? 'No readings in the database yet.' : 'Data available: ${_d(first!)} – ${_d(last!)}',
                  style: const TextStyle(fontSize: 15)),
              Text('Readings ${counts['readings'] ?? 0} · alerts ${counts['alerts'] ?? 0} · sessions ${counts['sessions'] ?? 0}',
                  style: const TextStyle(color: Colors.grey, fontSize: 12)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event),
                    label: Text('From  ${_d(start)}'),
                    onPressed: () => _pick(true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event_available),
                    label: Text('To  ${_d(end)}'),
                    onPressed: () => _pick(false),
                  ),
                ),
              ]),
              const SizedBox(height: 4),
              const Text('Thai time (UTC+7): 00:00 of the start date to 23:59:59 of the end date.',
                  style: TextStyle(color: Colors.grey, fontSize: 12)),
              const SizedBox(height: 12),
              DropdownButtonFormField<int?>(
                initialValue: deviceId,
                decoration: const InputDecoration(labelText: 'Device', border: OutlineInputBorder()),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('All devices')),
                  for (final dev in devices)
                    DropdownMenuItem<int?>(value: dev['id'] as int, child: Text('${dev['name']}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) {
                  setState(() => deviceId = v);
                  _preview();
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include demo data'),
                value: includeDemo,
                onChanged: (v) {
                  setState(() => includeDemo = v);
                  _preview();
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Share as one ZIP'),
                subtitle: const Text('readings + summary + alerts + HRV + 1-min roll-up CSV'),
                value: asZip,
                onChanged: (v) => setState(() => asZip = v),
              ),
              const SizedBox(height: 4),
              Text(nReadings == null ? '' : '$nReadings readings, $nMin 1-min roll-ups, $nAlerts alerts, $nHrv HRV (5-min), $nHourly HRV (hourly) in range',
                  style: const TextStyle(color: Color(0xFF69F0AE), fontSize: 15)),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: busy || nReadings == null ? null : _export,
                icon: const Icon(Icons.ios_share),
                label: Text(asZip ? 'Export ZIP & share' : 'Export CSV & share'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _shareDb,
                icon: const Icon(Icons.storage),
                label: const Text('Share database file (.db)'),
              ),
              if (result != null) ...[
                const SizedBox(height: 12),
                SelectableText(result!, style: const TextStyle(fontSize: 12)),
              ],
              const SizedBox(height: 12),
              const Text(
                  'CSV is UTF-8 with BOM (opens in Excel with Thai text). Every row has device name and address. '
                  'The summary report (_summary.csv) has mean, min, max and SD (n-1) per device and per day; '
                  'alerts are in _alerts.csv. HRV: _hrv.csv (one row per 5-minute calculation, with calculated_at and window '
                  'times) and _hrv_hourly.csv (hourly mean RMSSD/SDNN + status). Raw readings are kept 14 days; older data '
                  'is exported per minute in _readings_1min.csv (mean/min/max bpm).',
                  style: TextStyle(color: Colors.grey, fontSize: 12)),
            ]),
    );
  }
}

