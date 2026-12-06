import 'dart:async';

import 'package:flutter/material.dart';
import '../ble_platform.dart';

import '../hr_backend.dart' show kBleScanSeconds;
import '../monitor_controller.dart';

/// Scan ~10 s for HR broadcasters (0x180D); add/save the one you pick.
class ScanPage extends StatefulWidget {
  final MonitorController controller;
  const ScanPage({super.key, required this.controller});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _Found {
  final String id;
  String name;
  int rssi;
  _Found(this.id, this.name, this.rssi);
}

class _ScanPageState extends State<ScanPage> {
  static const scanSeconds = kBleScanSeconds;
  final Map<String, _Found> _found = {};
  StreamSubscription? _sub;
  Timer? _progressTimer;
  double _progress = 0;
  bool _scanning = false;
  String? _error;

  MonitorController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _found.clear();
      _error = null;
      _progress = 0;
    });
    if (c.demo) {
      setState(() => _error = 'Demo mode is on — turn Demo off to scan real Bluetooth devices.');
      return;
    }
    try {
      if (!await Ble.isSupported) {
        setState(() => _error = 'Bluetooth LE is not available on this device (the Android emulator has no real Bluetooth).');
        return;
      }
      final state = await Ble.adapterState
          .where((s) => s != BluetoothAdapterState.unknown)
          .first
          .timeout(const Duration(seconds: 3), onTimeout: () => BluetoothAdapterState.unknown);
      // On Windows the state may stay unknown while the BLE helper starts: try scanning anyway.
      final okState = state == BluetoothAdapterState.on || (bleUsesWindowsBackend && state == BluetoothAdapterState.unknown);
      if (!okState) {
        setState(() => _error = 'Bluetooth is ${state.name}. Turn Bluetooth on and try again.');
        return;
      }
      await _sub?.cancel();
      _sub = Ble.scanResults.listen((results) {
        for (final r in results) {
          final id = r.device.remoteId.str;
          final name = r.advertisementData.advName.isNotEmpty ? r.advertisementData.advName : r.device.platformName;
          final f = _found.putIfAbsent(id, () => _Found(id, name.isEmpty ? '(no name)' : name, r.rssi));
          if (name.isNotEmpty) f.name = name;
          f.rssi = r.rssi;
        }
        if (mounted) setState(() {});
      });
      setState(() => _scanning = true);
      final t0 = DateTime.now();
      _progressTimer?.cancel();
      _progressTimer = Timer.periodic(const Duration(milliseconds: 100), (t) {
        final p = DateTime.now().difference(t0).inMilliseconds / (scanSeconds * 1000);
        if (mounted) setState(() => _progress = p.clamp(0, 1).toDouble());
        if (p >= 1) t.cancel();
      });
      // Runs the full scanSeconds (or until Back / dispose); the background monitor can't end it.
      await Ble.userScan(withServices: [Guid('180D')], timeout: const Duration(seconds: scanSeconds));
    } catch (e) {
      _error = 'Scan failed: $e';
    }
    _progressTimer?.cancel();
    if (mounted) {
      setState(() {
        _scanning = false;
        _progress = 1;
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _progressTimer?.cancel();
    Ble.stopUserScan().catchError((_) {});
    super.dispose();
  }

  Future<void> _add(_Found f, {bool monitor = false}) async {
    final key = await c.addSaved(f.name, f.id);
    if (monitor) await c.monitor(key);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved ${f.name}${monitor ? ' — monitoring' : ''}')));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final list = _found.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
    return Scaffold(
      appBar: AppBar(title: const Text('Scan for HR devices'), backgroundColor: const Color(0xFF1A1E24)),
      body: Column(children: [
        LinearProgressIndicator(value: _scanning ? _progress : (_progress == 0 ? 0 : 1)),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            _error ??
                (_scanning
                    ? 'Scanning… ${(scanSeconds * (1 - _progress)).ceil()} s left — ${list.length} HR broadcaster(s)'
                    : 'Done: ${list.length} HR broadcaster(s) (Heart Rate Service 0x180D).'),
            style: TextStyle(color: _error != null ? const Color(0xFFFF6B6B) : null),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(_error != null ? Icons.bluetooth_disabled : Icons.bluetooth_searching, size: 64, color: Colors.grey),
                      const SizedBox(height: 8),
                      const Text('Only devices advertising the standard Heart Rate Service are listed.\n'
                          'Enable "Broadcast Heart Rate" / HR data broadcast on your wearable',
                          textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
                    ]),
                  ),
                )
              : ListView(children: [
                  for (final f in list)
                    ListTile(
                      leading: const Icon(Icons.favorite, color: Color(0xFFFF5252)),
                      title: Row(children: [
                        Flexible(child: Text(f.name, overflow: TextOverflow.ellipsis)),
                        const SizedBox(width: 8),
                        _Tag(known: c.isKnown(f.id, f.name)),
                      ]),
                      subtitle: Text('${f.id}   RSSI ${f.rssi} dBm'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(onPressed: () => _add(f), child: const Text('Add')),
                        FilledButton(onPressed: () => _add(f, monitor: true), child: const Text('Monitor')),
                      ]),
                    ),
                ]),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              onPressed: _scanning ? null : _scan,
              icon: const Icon(Icons.refresh),
              label: const Text('Scan again'),
            ),
          ),
        ),
      ]),
    );
  }
}

class _Tag extends StatelessWidget {
  final bool known;
  const _Tag({required this.known});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: known ? Colors.grey.shade800 : const Color(0xFF1B5E20),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(known ? 'saved' : 'NEW', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
      );
}
