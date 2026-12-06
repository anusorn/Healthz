import 'package:flutter/material.dart';

import '../monitor_controller.dart';

/// HIGH / LOW limits: global values + optional per-device overrides (shared_preferences).
class AlertSettingsPage extends StatefulWidget {
  final MonitorController controller;
  const AlertSettingsPage({super.key, required this.controller});
  @override
  State<AlertSettingsPage> createState() => _AlertSettingsPageState();
}

class _AlertSettingsPageState extends State<AlertSettingsPage> {
  MonitorController get c => widget.controller;
  late bool enabled = c.alertsEnabled, sound = c.alertSound;
  late int high = c.alertHigh, low = c.alertLow;
  late final Map<String, (int, int)> per = Map.of(c.perDevice);
  String? error;

  Widget _stepper(int value, ValueChanged<int> onChanged, {bool on = true, Color? color}) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove_circle_outline),
          onPressed: on && value > 20 ? () => onChanged(value - 1) : null),
      SizedBox(
          width: 40,
          child: Text('$value',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: on ? color : Colors.grey))),
      IconButton(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: on && value < 250 ? () => onChanged(value + 1) : null),
    ]);
  }

  Future<void> _save() async {
    final pairs = [(high, low), ...per.values];
    if (pairs.any((p) => p.$1 <= p.$2)) {
      setState(() => error = 'HIGH must be greater than LOW');
      return;
    }
    await c.saveAlertSettings(enabled: enabled, sound: sound, high: high, low: low, perDevice: per);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const hiC = Color(0xFFFF5252), loC = Color(0xFF448AFF);
    return Scaffold(
      appBar: AppBar(title: const Text('Alert limits'), actions: [
        TextButton.icon(onPressed: _save, icon: const Icon(Icons.check), label: const Text('Save')),
      ]),
      body: ListView(padding: const EdgeInsets.all(8), children: [
        SwitchListTile(title: const Text('Alerts enabled'), value: enabled, onChanged: (v) => setState(() => enabled = v)),
        SwitchListTile(
            title: const Text('Sound + vibration'),
            subtitle: const Text('Notification also works with the screen off'),
            value: sound,
            onChanged: (v) => setState(() => sound = v)),
        const Divider(),
        const ListTile(dense: true, title: Text('ALL DEVICES', style: TextStyle(fontWeight: FontWeight.bold))),
        ListTile(
            title: const Text('HIGH above (bpm)'),
            trailing: _stepper(high, (v) => setState(() => high = v), on: enabled, color: hiC)),
        ListTile(
            title: const Text('LOW below (bpm)'),
            trailing: _stepper(low, (v) => setState(() => low = v), on: enabled, color: loC)),
        const Divider(),
        const ListTile(
            dense: true,
            title: Text('PER-DEVICE LIMITS (optional)', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('Switch on to give a device its own limits')),
        for (final d in c.registry) ...[
          SwitchListTile(
            title: Text(d.name),
            subtitle: Text(per.containsKey(d.key) ? 'Own limits' : 'Uses the global limits'),
            value: per.containsKey(d.key),
            onChanged: enabled ? (v) => setState(() => v ? per[d.key] = (high, low) : per.remove(d.key)) : null,
          ),
          if (per.containsKey(d.key))
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [
                const Text('HIGH'),
                _stepper(per[d.key]!.$1, (v) => setState(() => per[d.key] = (v, per[d.key]!.$2)), on: enabled, color: hiC),
                const SizedBox(width: 8),
                const Text('LOW'),
                _stepper(per[d.key]!.$2, (v) => setState(() => per[d.key] = (per[d.key]!.$1, v)), on: enabled, color: loC),
              ]),
            ),
        ],
        if (error != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
              'An alert fires after 3 s beyond a limit, repeats at most once a minute while it lasts, '
              'and clears after 3 s back in range (2 bpm hysteresis). Alerts are saved in the database.',
              style: TextStyle(color: Colors.grey, fontSize: 12)),
        ),
      ]),
    );
  }
}
