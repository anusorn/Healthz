import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../monitor_controller.dart';
import '../permissions.dart';
import 'alert_settings_page.dart';
import 'device_panel.dart';
import 'export_page.dart';
import 'scan_page.dart';

const windowChoices = <String, int>{
  '1 min': 60, '5 min': 300, '10 min': 600, '30 min': 1800, '1 h': 3600, 'All': 0,
};

class HomePage extends StatefulWidget {
  final MonitorController controller;
  const HomePage({super.key, required this.controller});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  MonitorController get c => widget.controller;
  bool _wake = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    await c.init();
    if (!c.demo) await requestBlePermissions();
    await c.resume();
  }

  void _changed() {
    final want = c.panels.isNotEmpty;
    if (want != _wake) {
      _wake = want;
      WakelockPlus.toggle(enable: want); // keep the screen on only while visible & monitoring
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // commit buffered readings when the app leaves the foreground
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) c.flushDb();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_changed);
    super.dispose();
  }

  Future<void> _shareCsv() async {
    final cur = await c.flushCsv();
    final files = await c.csvFiles();
    if (!mounted) return;
    if (files.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No CSV logs yet')));
      return;
    }
    final f = cur != null ? File(cur) : files.first;
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'Heart-rate log ${f.uri.pathSegments.last}'));
  }

  void _openDevices() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E2228),
      builder: (ctx) => AnimatedBuilder(
        animation: c,
        builder: (ctx, _) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            const ListTile(title: Text('Devices', style: TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('Tick to monitor. Scan to add new heart-rate devices.')),
            for (final d in c.registry)
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Colors.white,
                  backgroundImage: d.image != null ? AssetImage(d.image!) : null,
                  child: d.image == null ? const Icon(Icons.favorite, color: Color(0xFFFF5252)) : null,
                ),
                title: Text(d.name),
                subtitle: Text('${d.address ?? ''}${d.builtIn ? '' : '  (saved)'}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (!d.builtIn)
                    IconButton(
                      tooltip: 'Remove saved device',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => c.removeSaved(d.key),
                    ),
                  Switch(
                    value: c.states.containsKey(d.key),
                    onChanged: (v) => v ? c.monitor(d.key) : c.stopMonitoring(d.key),
                  ),
                ]),
              ),
            ListTile(
              leading: const Icon(Icons.bluetooth_searching),
              title: const Text('Scan for new devices…'),
              onTap: () {
                Navigator.pop(ctx);
                _openScan();
              },
            ),
          ]),
        ),
      ),
    );
  }

  void _openPage(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  Future<void> _openScan() async {
    if (!c.demo) await requestBlePermissions();
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ScanPage(controller: c)));
  }

  @override
  Widget build(BuildContext context) {
    final panels = c.panels.toList();
    final waiting = c.waiting.toList();
    final landscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final winLabel = windowChoices.entries.firstWhere((e) => e.value == c.windowSeconds,
        orElse: () => windowChoices.entries.elementAt(2)).key;

    Widget body;
    if (panels.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.monitor_heart_outlined, size: 72, color: Color(0xFFFF5252)),
            const SizedBox(height: 12),
            Text(c.states.isEmpty ? 'No device selected' : 'Waiting for a device to connect…',
                style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 8),
            const Text('Turn on "Broadcast Heart Rate" on the watch, then pick it under Devices.\n'
                'Use Demo to try the app without Bluetooth.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _openDevices, icon: const Icon(Icons.watch), label: const Text('Devices')),
          ]),
        ),
      );
    } else {
      final children = [
        for (final s in panels)
          Expanded(
            child: DevicePanel(
              key: ValueKey(s.info.key),
              s: s,
              windowSeconds: c.windowSeconds,
              onRemove: () => c.stopMonitoring(s.info.key),
            ),
          ),
      ];
      body = panels.length == 1
          ? children.first
          : (landscape ? Row(children: children) : Column(children: children));
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A1E24),
        toolbarHeight: landscape ? 44 : 52,
        titleSpacing: 12,
        title: const FittedBox(fit: BoxFit.scaleDown, child: Text('HR Monitor', style: TextStyle(fontSize: 17))),
        actions: [
          Row(children: [
            const Text('Demo', style: TextStyle(fontSize: 12)),
            Transform.scale(scale: 0.8, child: Switch(value: c.demo, onChanged: (v) => c.setDemo(v))),
          ]),
          PopupMenuButton<int>(
            tooltip: 'Graph window',
            initialValue: c.windowSeconds,
            onSelected: c.setWindow,
            itemBuilder: (_) => [for (final e in windowChoices.entries) PopupMenuItem(value: e.value, child: Text(e.key))],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(children: [const Icon(Icons.timelapse, size: 18), const SizedBox(width: 2), Text(winLabel)]),
            ),
          ),
          IconButton(tooltip: 'Devices', icon: const Icon(Icons.watch_outlined), onPressed: _openDevices),
          IconButton(tooltip: 'Scan for new devices', icon: const Icon(Icons.bluetooth_searching), onPressed: _openScan),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'devices') _openDevices();
              if (v == 'share') _shareCsv();
              if (v == 'alerts') _openPage(AlertSettingsPage(controller: c));
              if (v == 'export') _openPage(ExportPage(controller: c));
              if (v == 'stop') c.stopAll();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'devices', child: Text('Devices…')),
              PopupMenuItem(value: 'alerts', child: Text('Alert limits (HIGH / LOW)…')),
              PopupMenuItem(value: 'export', child: Text('Export from database (date range)…')),
              PopupMenuItem(value: 'share', child: Text('Share current session CSV')),
              PopupMenuItem(value: 'stop', child: Text('Stop all')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (waiting.isNotEmpty)
            Container(
              width: double.infinity,
              color: const Color(0xFF2A2410),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text('Waiting: ${waiting.map((s) => '${s.name} — ${s.status}').join('   |   ')}',
                  maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFFFFD166), fontSize: 12)),
            ),
          Expanded(child: body),
        ]),
      ),
    );
  }
}
