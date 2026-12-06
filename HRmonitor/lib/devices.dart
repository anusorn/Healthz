/// Device registry: user-saved devices (shared_preferences).
library;

import 'dart:convert';
import 'dart:ui' show Color;

class DeviceInfo {
  final String key;
  final String name;
  final String? address; // MAC as seen on Windows / last seen remoteId
  final List<String> nameHints; // matched against advertised name (Android may randomize address)
  final String? image; // asset path
  final Color color;
  final bool builtIn;

  const DeviceInfo({
    required this.key,
    required this.name,
    this.address,
    this.nameHints = const [],
    this.image,
    required this.color,
    this.builtIn = false,
  });

  Map<String, dynamic> toJson() => {'name': name, 'address': address};

  /// True if a scanned device (remoteId + advertised name) is this device.
  bool matches(String remoteId, String advName) {
    if (address != null && remoteId.toUpperCase() == address!.toUpperCase()) return true;
    final n = advName.toLowerCase();
    if (n.isEmpty) return false;
    for (final h in nameHints) {
      if (n.contains(h.toLowerCase())) return true;
    }
    return false;
  }
}

/// No device is preloaded: the user picks a device from the Scan page.
const builtInDevices = <DeviceInfo>[];

/// Simulated devices, used only in Demo mode (no real address).
const demoDevices = <DeviceInfo>[
  DeviceInfo(key: 'demo1', name: 'Demo Strap A', color: Color(0xFFFF5252), builtIn: true),
  DeviceInfo(key: 'demo2', name: 'Demo Strap B', color: Color(0xFF40C4FF), builtIn: true),
];

const extraColors = <Color>[
  Color(0xFF69F0AE), Color(0xFFFFD740), Color(0xFFE040FB), Color(0xFFFF9100), Color(0xFF18FFFF),
];

/// Saved devices are stored as a JSON list of {name, address}.
List<DeviceInfo> decodeSaved(String? json) {
  if (json == null || json.isEmpty) return [];
  final list = (jsonDecode(json) as List).cast<Map<String, dynamic>>();
  final out = <DeviceInfo>[];
  for (var i = 0; i < list.length; i++) {
    final m = list[i];
    final addr = (m['address'] as String).toUpperCase();
    out.add(DeviceInfo(
      key: 'addr:$addr',
      name: (m['name'] as String?) ?? addr,
      address: addr,
      nameHints: [if ((m['name'] as String?)?.isNotEmpty ?? false) m['name'] as String],
      color: extraColors[i % extraColors.length],
    ));
  }
  return out;
}

String encodeSaved(List<DeviceInfo> saved) => jsonEncode(saved.map((d) => d.toJson()).toList());

/// Built-ins + saved (saved entries that match a built-in are dropped).
List<DeviceInfo> buildRegistry(List<DeviceInfo> saved) {
  final out = [...builtInDevices];
  for (final s in saved) {
    if (builtInDevices.any((b) => b.matches(s.address ?? '', s.name))) continue;
    out.add(s);
  }
  return out;
}
