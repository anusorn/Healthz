/// Heart-rate data sources: real BLE (flutter_blue_plus) and a demo simulator.
library;

import 'dart:async';
import 'dart:math';

import 'ble_platform.dart';

import 'devices.dart';
import 'hr_parser.dart';
import 'ppg_synth.dart';

enum LinkState { searching, connecting, connected, disconnected, error }

/// Callbacks from a backend to the controller.
abstract class BackendListener {
  void onStatus(String key, LinkState state, String text);
  void onConnected(String key, String name, String remoteId, double seconds, int? battery);
  void onHr(String key, HrMeasurement m, List<int> raw);

  /// Raw PPG samples (fallback RR source). BLE heart-rate devices never call this - the
  /// standard Heart Rate Service has no PPG. Only the demo simulator does.
  void onPpgSamples(String key, List<double> samples, double sampleRateHz);
}

abstract class HrBackend {
  void watch(DeviceInfo d);
  Future<void> unwatch(String key);
  Future<void> dispose();
}

const _hrsUuid = '0000180d-0000-1000-8000-00805f9b34fb';
const _hrmUuid = '00002a37-0000-1000-8000-00805f9b34fb';
const _batUuid = '00002a19-0000-1000-8000-00805f9b34fb';

/// BLE scan duration in seconds; shared by the scan page UI and the background scan.
const int kBleScanSeconds = 30;

bool _is(Guid g, String full) => g.str128.toLowerCase() == full;

class _Watched {
  final DeviceInfo info;
  BluetoothDevice? device;
  LinkState state = LinkState.searching;
  bool busy = false;
  DateTime? lastPacket;
  DateTime searchStarted = DateTime.now();
  int failures = 0;
  DateTime nextTry = DateTime.now();
  StreamSubscription? connSub, valueSub;
  _Watched(this.info);
}

/// Real BLE: one shared scanner finds wanted devices (by remoteId or advertised name),
/// then each is connected, subscribed to 0x2A37, and auto-reconnected.
class BleBackend implements HrBackend {
  final BackendListener l;
  final Map<String, _Watched> _w = {};
  Timer? _pump;
  StreamSubscription? _scanSub;
  bool _scanning = false;

  BleBackend(this.l) {
    _pump = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _scanSub = Ble.scanResults.listen(_onResults, onError: (_) {});
  }

  @override
  void watch(DeviceInfo d) {
    if (_w.containsKey(d.key)) return;
    _w[d.key] = _Watched(d);
    l.onStatus(d.key, LinkState.searching, 'Searching…');
  }

  @override
  Future<void> unwatch(String key) async {
    final w = _w.remove(key);
    if (w == null) return;
    await w.valueSub?.cancel();
    await w.connSub?.cancel();
    try {
      await w.device?.disconnect();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    _pump?.cancel();
    await _scanSub?.cancel();
    for (final k in _w.keys.toList()) {
      await unwatch(k);
    }
    try {
      await Ble.stopBackgroundScan();
    } catch (_) {}
  }

  Future<void> _tick() async {
    final now = DateTime.now();
    // silence watchdog
    for (final w in _w.values) {
      if (w.state == LinkState.connected && w.lastPacket != null &&
          now.difference(w.lastPacket!) > const Duration(seconds: 15)) {
        w.lastPacket = null;
        try {
          await w.device?.disconnect();
        } catch (_) {}
      }
    }
    // reconnect devices we already know (direct connect, no scan)
    for (final w in _w.values) {
      if (!w.busy && w.device != null &&
          (w.state == LinkState.disconnected || w.state == LinkState.error) &&
          now.isAfter(w.nextTry)) {
        _connect(w, w.device!);
      }
    }
    // scan while any device is still unresolved
    final need = _w.values.any((w) => w.device == null && !w.busy);
    // a user scan (Scan page) has the scanner: wait, and resume once it is over
    if (need && !_scanning && !Ble.userScanActive) {
      try {
        if (!await Ble.adapterUsable()) {
          for (final w in _w.values.where((w) => w.device == null)) {
            l.onStatus(w.info.key, LinkState.error, 'Bluetooth is off or unavailable');
          }
          return;
        }
        _scanning = true;
        await Ble.backgroundScan(
            withServices: [Guid('180D')], timeout: const Duration(seconds: kBleScanSeconds));
        _scanning = false;
      } catch (e) {
        _scanning = false;
        for (final w in _w.values.where((w) => w.device == null)) {
          l.onStatus(w.info.key, LinkState.error, 'Scan failed: $e');
        }
      }
    } else if (!need && Ble.backgroundScanActive) {
      // only our own scan; a user scan is never stopped from here
      try {
        await Ble.stopBackgroundScan();
      } catch (_) {}
    }
  }

  void _onResults(List<ScanResult> results) {
    for (final r in results) {
      final id = r.device.remoteId.str;
      final name = r.advertisementData.advName.isNotEmpty ? r.advertisementData.advName : r.device.platformName;
      for (final w in _w.values) {
        if (w.device != null || w.busy) continue;
        if (w.info.matches(id, name)) {
          w.device = r.device;
          _connect(w, r.device, foundName: name);
        }
      }
    }
  }

  Future<void> _connect(_Watched w, BluetoothDevice dev, {String? foundName}) async {
    w.busy = true;
    final key = w.info.key;
    final t0 = DateTime.now();
    l.onStatus(key, LinkState.connecting, 'Connecting…');
    try {
      if (Ble.backgroundScanActive && !_w.values.any((x) => x.device == null && x != w)) {
        await Ble.stopBackgroundScan();
      }
      await w.connSub?.cancel();
      await dev.connect(timeout: const Duration(seconds: 15), mtu: null, autoConnect: false);
      if (!_w.containsKey(key)) {
        await dev.disconnect();
        return;
      }
      final services = await dev.discoverServices();
      BluetoothCharacteristic? hrm, bat;
      for (final s in services) {
        for (final c in s.characteristics) {
          if (_is(s.uuid, _hrsUuid) && _is(c.uuid, _hrmUuid)) hrm = c;
          if (_is(c.uuid, _batUuid)) bat = c;
        }
      }
      if (hrm == null) throw Exception('no Heart Rate Measurement characteristic');
      int? battery;
      if (bat != null) {
        try {
          final v = await bat.read();
          if (v.isNotEmpty) battery = v[0];
        } catch (_) {}
      }
      await w.valueSub?.cancel();
      w.valueSub = hrm.onValueReceived.listen((data) {
        try {
          final m = parseHrMeasurement(data);
          w.lastPacket = DateTime.now();
          l.onHr(key, m, data);
        } catch (_) {}
      });
      dev.cancelWhenDisconnected(w.valueSub!);
      await hrm.setNotifyValue(true);
      w.state = LinkState.connected;
      w.failures = 0;
      w.connSub = dev.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected && w.state == LinkState.connected) {
          w.state = LinkState.disconnected;
          w.nextTry = DateTime.now().add(const Duration(seconds: 1));
          l.onStatus(key, LinkState.disconnected, 'Disconnected — reconnecting…');
        }
      });
      final secs = DateTime.now().difference(t0).inMilliseconds / 1000.0;
      final name = foundName ?? (dev.advName.isNotEmpty ? dev.advName : dev.platformName);
      l.onConnected(key, name.isEmpty ? w.info.name : name, dev.remoteId.str, secs, battery);
    } catch (e) {
      w.failures++;
      w.state = LinkState.error;
      final backoff = min(10, 1 << min(w.failures, 4));
      w.nextTry = DateTime.now().add(Duration(seconds: backoff));
      if (w.failures >= 3) w.device = null; // fall back to scanning (address may have changed)
      l.onStatus(key, LinkState.error, 'Connect failed — retry in ${backoff}s');
      try {
        await dev.disconnect();
      } catch (_) {}
    } finally {
      w.busy = false;
    }
  }
}

/// Demo: simulated devices (emulator has no Bluetooth). The first device connects after
/// ~1.5 s, the second after ~10 s, to show the dynamic single -> dual layout.
/// Simulated devices (emulator has no real HR sensors). The 120 s profile deliberately
/// goes above 120 and below 50 bpm so threshold lines and alerts can be tested.
class DemoBackend implements HrBackend {
  final BackendListener l;
  final Map<String, Timer> _timers = {};
  final Map<String, Timer> _ppgTimers = {};
  final _rnd = Random();
  int _order = 0;

  DemoBackend(this.l);

  /// Base profile: 0-25 s normal, 25-45 s HIGH, 45-65 normal, 65-85 LOW, 85-120 normal.
  static int profile(double t, [double noise = 0]) {
    final c = t % 120;
    final base = (c >= 25 && c < 45) ? 128.0 : ((c >= 65 && c < 85) ? 46.0 : 76.0);
    return (base + 3 * sin(t / 4.0) + noise).round().clamp(30, 220);
  }

  @override
  void watch(DeviceInfo d) {
    if (_timers.containsKey(d.key)) return;
    final idx = _order;
    final delay = Duration(milliseconds: idx == 0 ? 1500 : 10000);
    _order++;
    l.onStatus(d.key, LinkState.searching, 'Demo: searching…');
    _timers[d.key] = Timer(delay, () {
      l.onConnected(d.key, d.name, d.address ?? 'DEMO', delay.inMilliseconds / 1000.0, 90 + _rnd.nextInt(10));
      final t0 = DateTime.now();
      final phase = 40.0 * idx;
      _timers[d.key] = Timer.periodic(const Duration(seconds: 1), (_) {
        final t = DateTime.now().difference(t0).inMilliseconds / 1000.0 + phase;
        final bpm = profile(t, _rnd.nextDouble() * 2 - 1);
        final withRr = d.key != 'demo1'; // exercise both packet shapes
        // demo RR: 60000/bpm + slow respiratory-like wave + jitter (clearly simulated)
        final rr = withRr ? [60000 / bpm + 30 * sin(t * 1.3) + _rnd.nextDouble() * 24 - 12] : <double>[];
        final pkt = buildHrPacket(bpm, rrMs: rr, contact: withRr ? true : null);
        l.onHr(d.key, parseHrMeasurement(pkt), pkt);
      });
      if (d.key == 'demo1') {
        // DEMO ONLY: this simulated watch sends no RR, so it streams synthetic raw PPG (50 Hz)
        // to exercise the PPG -> peak detection -> RR fallback path.
        final ppg = SyntheticPpg(
            fs: 50, noise: 0.05, seed: 7,
            rrMs: (k) => 60000 / profile(DateTime.now().difference(t0).inMilliseconds / 1000.0 + phase) +
                35 * sin(k * 0.9));
        _ppgTimers[d.key] = Timer.periodic(const Duration(milliseconds: 200), (_) {
          l.onPpgSamples(d.key, ppg.next(10), 50);
        });
      }
    });
  }

  @override
  Future<void> unwatch(String key) async {
    _timers.remove(key)?.cancel();
    _ppgTimers.remove(key)?.cancel();
    if (_timers.isEmpty) _order = 0;
  }

  @override
  Future<void> dispose() async {
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    for (final t in _ppgTimers.values) {
      t.cancel();
    }
    _ppgTimers.clear();
  }
}
