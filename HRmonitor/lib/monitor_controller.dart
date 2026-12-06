/// App state: which devices are monitored, per-device live data, CSV + SQLite logging,
/// HIGH/LOW alerts, foreground service and the 1-second graph clock.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'alert_notifier.dart';
import 'bkk_time.dart';
import 'devices.dart';
import 'hr_alerts.dart';
import 'hr_backend.dart';
import 'hr_db.dart';
import 'hr_parser.dart';
import 'hrv.dart';
import 'hrv_hourly.dart';
import 'ppg_rr_estimator.dart';

const holdSeconds = 3; // hold last value this long, then leave a gap
const maxPoints = 24 * 3600;

/// DEMO ONLY: accelerated HRV window so the feature can be seen without waiting 5 minutes.
const demoHrvWindowSeconds = 30;
const demoHrvMinIntervals = 10;

class Sample {
  final int t; // epoch seconds
  final int? bpm; // null = gap
  const Sample(this.t, this.bpm);
}

class DeviceState {
  final DeviceInfo info;
  String name;
  String? remoteId;
  LinkState link = LinkState.searching;
  String status = 'Searching…';
  bool everConnected = false; // panel is shown only after first connection
  DateTime? disconnectedSince;
  int? battery;
  double? connectSeconds;
  int? bpm;
  DateTime? lastPacket;
  DateTime? lastUpdate;
  List<double> lastRr = const [];
  bool rrSeen = false;
  // HRV (5-min window) + hourly summary
  final bool demoHrv;
  final HrvTracker hrv;
  PpgRrEstimator? ppgEst;
  double? ppgFs;
  StreamSubscription<List<double>>? ppgSub;
  List<HourlyRow> hourly = const [];
  DateTime? hourlyCheckedHour;
  bool hourlyBusy = false;
  int n = 0, sum = 0;
  int? minBpm, maxBpm;
  final List<Sample> samples = [];
  // database
  int? dbDeviceId, dbSessionId;
  // alerts
  final AlertState alert = AlertState();
  DateTime? alertSince;

  DeviceState(this.info, {this.demoHrv = false})
      : name = info.name,
        hrv = demoHrv
            ? HrvTracker(windowSeconds: demoHrvWindowSeconds, minIntervals: demoHrvMinIntervals)
            : HrvTracker();

  String? get alertKind => alert.active;
  int get high => alert.high;
  int get low => alert.low;
  bool get limitsOn => alert.enabled;

  Color get color => info.color;
  double? get avg => n == 0 ? null : sum / n;
  bool get fresh =>
      lastPacket != null && DateTime.now().difference(lastPacket!).inSeconds <= holdSeconds;
}

class MonitorController extends ChangeNotifier implements BackendListener {
  late SharedPreferences _prefs;
  List<DeviceInfo> saved = [];
  List<DeviceInfo> registry = [];
  final Map<String, DeviceState> states = {}; // monitored devices, in order added
  bool demo = false;
  int windowSeconds = 600;
  HrBackend? _backend;
  Timer? _clock;
  IOSink? _csv;
  String? csvPath;
  bool _fgRunning = false;
  int _notifyTick = 0;
  int _retentionTick = 0;
  HrDatabase? db;
  final AlertNotifier _notifier = AlertNotifier();
  final Stopwatch _mono = Stopwatch()..start();
  // alert settings (shared_preferences)
  bool alertsEnabled = true, alertSound = true;
  int alertHigh = defaultHigh, alertLow = defaultLow;
  Map<String, (int, int)> perDevice = {};

  Iterable<DeviceState> get panels => states.values.where((s) => s.everConnected);
  Iterable<DeviceState> get waiting => states.values.where((s) => !s.everConnected);

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    saved = decodeSaved(_prefs.getString('saved_devices'));
    demo = _prefs.getBool('demo') ?? false;
    registry = _registry();
    windowSeconds = _prefs.getInt('window_s') ?? 600;
    _loadAlertPrefs();
    await _notifier.init();
    await _openDb();
    _retention();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tickSecond());
    notifyListeners();
  }

  List<DeviceInfo> _registry() => [...buildRegistry(saved), if (demo) ...demoDevices];

  DeviceInfo? byKey(String key) {
    for (final d in registry) {
      if (d.key == key) return d;
    }
    return null;
  }

  HrBackend _ensureBackend() => _backend ??= demo ? DemoBackend(this) : BleBackend(this);

  // ---------------------------------------------------------------- monitoring
  Future<void> monitor(String key) async {
    final info = byKey(key);
    if (info == null || states.containsKey(key)) return;
    await _ensureCsv();
    final st = states[key] = DeviceState(info, demoHrv: demo);
    final (h, lo, en) = limitsFor(key);
    st.alert.setLimits(h, lo, en);
    _ensureBackend().watch(info);
    await _saveMonitored();
    await _updateForeground();
    notifyListeners();
  }

  Future<void> stopMonitoring(String key) async {
    final st = states.remove(key);
    await st?.ppgSub?.cancel();
    if (st != null) await _dbEnd(st);
    await _backend?.unwatch(key);
    await _saveMonitored();
    if (states.isEmpty) await _endSession();
    await _updateForeground();
    notifyListeners();
  }

  Future<void> stopAll() async {
    for (final k in states.keys.toList()) {
      await states[k]?.ppgSub?.cancel();
      await _backend?.unwatch(k);
      await _dbEnd(states[k]!);
    }
    states.clear();
    await _saveMonitored();
    await _endSession();
    await _updateForeground();
    notifyListeners();
  }

  /// Restore the devices that were being monitored last time.
  Future<void> resume() async {
    for (final k in _prefs.getStringList('monitored') ?? const <String>[]) {
      await monitor(k);
    }
  }

  Future<void> setDemo(bool on) async {
    if (on == demo) return;
    await stopAll();
    await _backend?.dispose();
    _backend = null;
    demo = on;
    registry = _registry();
    await _prefs.setBool('demo', on);
    if (on) {
      // demo: monitor both simulated devices
      for (final d in demoDevices) {
        await monitor(d.key);
      }
    }
    notifyListeners();
  }

  Future<void> setWindow(int s) async {
    windowSeconds = s;
    await _prefs.setInt('window_s', s);
    notifyListeners();
  }

  Future<void> _saveMonitored() => _prefs.setStringList('monitored', states.keys.toList());

  // ---------------------------------------------------------------- saved devices
  Future<String> addSaved(String name, String remoteId) async {
    final id = remoteId.toUpperCase();
    for (final b in builtInDevices) {
      if (b.matches(id, name)) return b.key;
    }
    if (!saved.any((d) => d.address == id)) {
      saved = [...saved, DeviceInfo(key: 'addr:$id', name: name, address: id, color: extraColors[0])];
      await _prefs.setString('saved_devices', encodeSaved(saved));
      saved = decodeSaved(_prefs.getString('saved_devices'));
      registry = _registry();
      notifyListeners();
    }
    return 'addr:$id';
  }

  Future<void> removeSaved(String key) async {
    await stopMonitoring(key);
    saved = saved.where((d) => d.key != key).toList();
    await _prefs.setString('saved_devices', encodeSaved(saved));
    saved = decodeSaved(_prefs.getString('saved_devices'));
    registry = _registry();
    notifyListeners();
  }

  bool isKnown(String remoteId, String name) => registry.any((d) => d.matches(remoteId, name));

  // ---------------------------------------------------------------- backend events
  @override
  void onStatus(String key, LinkState state, String text) {
    final s = states[key];
    if (s == null) return;
    s.link = state;
    if (state == LinkState.disconnected || state == LinkState.error) {
      _dbEnd(s);
      s.alert.reset();
    }
    if ((state == LinkState.disconnected || state == LinkState.error) && s.everConnected) {
      s.disconnectedSince ??= DateTime.now();
      s.status = 'Disconnected since ${fmtTime(s.disconnectedSince!)} — $text';
    } else if (s.disconnectedSince != null && state != LinkState.connected) {
      s.status = 'Disconnected since ${fmtTime(s.disconnectedSince!)} — $text';
    } else {
      s.status = text;
    }
    notifyListeners();
  }

  @override
  void onConnected(String key, String name, String remoteId, double seconds, int? battery) {
    final s = states[key];
    if (s == null) return;
    s
      ..link = LinkState.connected
      ..everConnected = true
      ..disconnectedSince = null
      ..name = name
      ..remoteId = remoteId
      ..connectSeconds = seconds
      ..battery = battery
      ..status = 'Connected (${seconds.toStringAsFixed(1)} s)${battery != null ? ' · battery $battery%' : ''}';
    _dbStart(s);
    notifyListeners();
  }

  @override
  void onHr(String key, HrMeasurement m, List<int> raw) {
    final s = states[key];
    if (s == null) return;
    final now = DateTime.now();
    s
      ..everConnected = true
      ..bpm = m.bpm
      ..lastPacket = now
      ..lastUpdate = now
      ..lastRr = m.rrIntervalsMs
      ..n += 1
      ..sum += m.bpm
      ..minBpm = s.minBpm == null ? m.bpm : min(s.minBpm!, m.bpm)
      ..maxBpm = s.maxBpm == null ? m.bpm : max(s.maxBpm!, m.bpm);
    if (m.rrIntervalsMs.isNotEmpty) {
      s.rrSeen = true;
      s.hrv.add(now, m.rrIntervalsMs, HrvSource.watch);
    }
    _csv?.writeln([
      isoBkk(now), _csvEscape(s.name), s.remoteId ?? '', m.bpm,
      m.sensorContact?.toString() ?? '', m.energyExpended?.toString() ?? '',
      m.rrIntervalsMs.join(' '), toHex(raw), demo ? 'demo' : 'ble',
    ].join(','));
    final sid = s.dbSessionId;
    if (sid != null) db?.addReading(sid, m, battery: s.battery, raw: raw, at: now);
    _checkAlert(s, m.bpm);
    notifyListeners();
  }

  /// Raw PPG samples for [key] (fallback RR source). Nothing in the BLE path calls this today;
  /// the demo simulator and [attachPpgSource] do.
  @override
  void onPpgSamples(String key, List<double> samples, double sampleRateHz) {
    final s = states[key];
    if (s == null || samples.isEmpty) return;
    if (s.ppgEst == null || s.ppgFs != sampleRateHz) {
      s.ppgEst = PpgRrEstimator(fs: sampleRateHz);
      s.ppgFs = sampleRateHz;
    }
    final rr = s.ppgEst!.addSamples(samples);
    if (rr.isNotEmpty) s.hrv.add(DateTime.now(), rr, HrvSource.ppg);
  }

  /// Wire a real PPG source (vendor SDK, Health Connect, custom GATT...) to a monitored device.
  Future<void> attachPpgSource(String key, PpgSource src) async {
    final s = states[key];
    if (s == null) return;
    await s.ppgSub?.cancel();
    s.ppgSub = src.samples.listen((x) => onPpgSamples(key, x, src.sampleRateHz));
  }

  String _csvEscape(String v) => v.contains(',') ? '"${v.replaceAll('"', '""')}"' : v;

  // ---------------------------------------------------------------- 1 s clock
  void _tickSecond() {
    final t = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var changed = false;
    for (final s in panels) {
      s.samples.add(Sample(t, s.fresh ? s.bpm : null));
      if (s.samples.length > maxPoints) s.samples.removeAt(0);
      changed = true;
    }
    final nowDt = DateTime.now();
    if (++_retentionTick % 3600 == 0) _retention();
    for (final s in states.values) {
      final r = s.hrv.tick(nowDt);
      if (r != null) {
        changed = true;
        final sid = s.dbSessionId;
        if (sid != null) {
          db?.addHrv(sid, r).catchError((Object e) {
            debugPrint('db hrv: $e');
            return 0;
          });
        }
      }
      _hourlyCheck(s, nowDt);
    }
    db?.maybeFlush().catchError((Object e) {
      debugPrint('db flush: $e');
      return 0;
    });
    if (_fgRunning && ++_notifyTick % 5 == 0) {
      final txt = panels.map((s) => '${s.name.split(' ').last}: ${s.fresh ? '${s.bpm} bpm' : '--'}').join('  ·  ');
      FlutterForegroundTask.updateService(notificationText: txt.isEmpty ? 'Searching…' : txt);
    }
    if (changed) notifyListeners();
  }

  /// Data retention: raw readings older than 14 days -> readings_1min (app start + hourly).
  Future<void> _retention() async {
    try {
      final (m, n) = await db?.rollupOldReadings(DateTime.now()) ?? (0, 0);
      if (n > 0) debugPrint('retention: $n raw readings -> $m one-minute rows');
    } catch (e) {
      debugPrint('retention: $e');
    }
  }

  // ---------------------------------------------------------------- hourly HRV summary
  /// On each new clock hour (and at session start): summarise completed hours and reload the strip.
  Future<void> _hourlyCheck(DeviceState s, DateTime now, {bool force = false}) async {
    final d = db, did = s.dbDeviceId;
    if (d == null || did == null || s.hourlyBusy) return;
    final hour = DateTime.utc(now.toUtc().year, now.toUtc().month, now.toUtc().day, now.toUtc().hour);
    if (!force && s.hourlyCheckedHour == hour) return;
    s.hourlyBusy = true;
    try {
      final src = s.demoHrv ? 'demo' : 'ble';
      if (s.demoHrv) await d.seedDemoHourly(did, now);
      await d.finalizeHours(did, now, dataSource: src);
      s.hourly = await d.recentHourly(did, src, limit: 24);
      s.hourlyCheckedHour = hour;
      notifyListeners();
    } catch (e) {
      debugPrint('hourly hrv: $e');
    } finally {
      s.hourlyBusy = false;
    }
  }

  // ---------------------------------------------------------------- SQLite
  Future<String> dbPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return '${dir.path}${Platform.pathSeparator}hr_monitor.db';
  }

  Future<void> _openDb() async {
    try {
      db = await HrDatabase.open(await dbPath());
    } catch (e) {
      debugPrint('database open failed: $e');
    }
  }

  Future<void> _dbStart(DeviceState s) async {
    final d = db;
    if (d == null) return;
    await _dbEnd(s);
    try {
      s.dbDeviceId = await d.deviceId(s.name, s.remoteId ?? s.info.address, s.info.builtIn ? s.info.name : null);
      s.dbSessionId = await d.startSession(s.dbDeviceId!, source: demo ? 'demo' : 'ble');
      s.hourlyCheckedHour = null; // load the hourly strip (and catch up finished hours) now
      _hourlyCheck(s, DateTime.now(), force: true);
    } catch (e) {
      debugPrint('db session: $e');
    }
  }

  Future<void> _dbEnd(DeviceState s) async {
    final sid = s.dbSessionId;
    s.dbSessionId = null;
    if (sid != null) {
      try {
        await db?.endSession(sid);
      } catch (e) {
        debugPrint('db end session: $e');
      }
    }
  }

  /// Called when the app goes to the background / is being closed.
  Future<void> flushDb() async {
    try {
      await db?.flush();
    } catch (e) {
      debugPrint('db flush: $e');
    }
  }

  // ---------------------------------------------------------------- alerts
  void _loadAlertPrefs() {
    alertsEnabled = _prefs.getBool('alerts_enabled') ?? true;
    alertSound = _prefs.getBool('alerts_sound') ?? true;
    alertHigh = _prefs.getInt('alert_high') ?? defaultHigh;
    alertLow = _prefs.getInt('alert_low') ?? defaultLow;
    perDevice = {};
    try {
      final m = jsonDecode(_prefs.getString('alert_per_device') ?? '{}') as Map<String, dynamic>;
      m.forEach((k, v) => perDevice[k] = ((v as List)[0] as int, v[1] as int));
    } catch (_) {}
  }

  (int, int, bool) limitsFor(String key) {
    final p = perDevice[key];
    return (p?.$1 ?? alertHigh, p?.$2 ?? alertLow, alertsEnabled);
  }

  Future<void> saveAlertSettings({required bool enabled, required bool sound, required int high, required int low,
      required Map<String, (int, int)> perDevice}) async {
    alertsEnabled = enabled;
    alertSound = sound;
    alertHigh = high;
    alertLow = low;
    this.perDevice = Map.of(perDevice);
    await _prefs.setBool('alerts_enabled', enabled);
    await _prefs.setBool('alerts_sound', sound);
    await _prefs.setInt('alert_high', high);
    await _prefs.setInt('alert_low', low);
    await _prefs.setString('alert_per_device',
        jsonEncode({for (final e in perDevice.entries) e.key: [e.value.$1, e.value.$2]}));
    for (final s in states.values) {
      final (h, lo, en) = limitsFor(s.info.key);
      s.alert.setLimits(h, lo, en);
    }
    notifyListeners();
  }

  void _checkAlert(DeviceState s, int bpm) {
    final ev = s.alert.update(bpm, _mono.elapsedMilliseconds / 1000.0);
    if (ev == null) return;
    if (!ev.reminder) s.alertSince = DateTime.now();
    debugPrint('ALERT ${s.name} ${ev.kind} bpm=${ev.bpm} thr=${ev.threshold} reminder=${ev.reminder}');
    _notifier.show(
        id: 100 + states.keys.toList().indexOf(s.info.key),
        kind: ev.kind, device: s.name, bpm: ev.bpm, threshold: ev.threshold, sound: alertSound);
    final did = s.dbDeviceId;
    if (did != null) {
      db?.addAlert(did, ev.kind, ev.bpm, ev.threshold, sessionId: s.dbSessionId).catchError((Object e) {
        debugPrint('db alert: $e');
        return 0;
      });
    }
  }

  // ---------------------------------------------------------------- CSV
  Future<void> _ensureCsv() async {
    if (_csv != null) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final logs = Directory('${dir.path}${Platform.pathSeparator}logs');
      await logs.create(recursive: true);
      final f = File('${logs.path}${Platform.pathSeparator}hr_${fileStamp(DateTime.now())}${demo ? '_demo' : ''}.csv');
      _csv = f.openWrite();
      _csv!.writeln('timestamp_bkk,device_name,device_id,bpm,sensor_contact,energy_kj,rr_ms,raw_hex,source');
      csvPath = f.path;
    } catch (e) {
      debugPrint('CSV open failed: $e');
    }
  }

  Future<void> _endSession() async {
    await _csv?.flush();
    await _csv?.close();
    _csv = null;
  }

  Future<String?> flushCsv() async {
    await _csv?.flush();
    return csvPath;
  }

  Future<List<File>> csvFiles() async {
    final dir = await getApplicationDocumentsDirectory();
    final logs = Directory('${dir.path}${Platform.pathSeparator}logs');
    if (!await logs.exists()) return [];
    final files = (await logs.list().toList()).whereType<File>().where((f) => f.path.endsWith('.csv')).toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  // ---------------------------------------------------------------- foreground service
  Future<void> _updateForeground() async {
    if (!Platform.isAndroid) return;
    try {
      if (states.isNotEmpty && !_fgRunning) {
        final r = await FlutterForegroundTask.startService(
          serviceId: 1803,
          serviceTypes: [demo ? ForegroundServiceTypes.dataSync : ForegroundServiceTypes.connectedDevice],
          notificationTitle: 'HR Monitor is running',
          notificationText: 'Monitoring heart rate…',
          callback: startForegroundCallback,
        );
        _fgRunning = r is ServiceRequestSuccess;
      } else if (states.isEmpty && _fgRunning) {
        await FlutterForegroundTask.stopService();
        _fgRunning = false;
      }
    } catch (e) {
      debugPrint('foreground service: $e');
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _backend?.dispose();
    _csv?.close();
    db?.close();
    super.dispose();
  }
}

// The foreground service only keeps the process (and the BLE connection in the main
// isolate) alive while the screen is off; the work itself stays in the main isolate.
@pragma('vm:entry-point')
void startForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_KeepAliveHandler());
}

class _KeepAliveHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}
  @override
  void onRepeatEvent(DateTime timestamp) {}
  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
