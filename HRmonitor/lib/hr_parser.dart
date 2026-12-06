/// Bluetooth Heart Rate Measurement (0x2A37) parser, ported from hr_detector.py.
library;

class HrMeasurement {
  final int bpm;
  final bool sensorContactSupported;
  final bool? sensorContact; // null when not supported
  final int? energyExpended; // kJ
  final List<double> rrIntervalsMs;
  final bool hr16bit;

  const HrMeasurement({
    required this.bpm,
    required this.sensorContactSupported,
    required this.sensorContact,
    required this.energyExpended,
    required this.rrIntervalsMs,
    required this.hr16bit,
  });
}

class HrParseException implements Exception {
  final String message;
  HrParseException(this.message);
  @override
  String toString() => 'HrParseException: $message';
}

int _u16(List<int> d, int i) => d[i] | (d[i + 1] << 8);

double _round1(double v) => (v * 10).roundToDouble() / 10;

/// Parse per Bluetooth HRS spec: bit0 uint8/uint16 HR, bit1-2 sensor contact,
/// bit3 energy expended present, bit4 RR intervals present (1/1024 s units).
HrMeasurement parseHrMeasurement(List<int> data) {
  if (data.length < 2) throw HrParseException('packet too short');
  final flags = data[0];
  final hr16 = (flags & 0x01) != 0;
  final contactBits = (flags >> 1) & 0x03;
  final eePresent = (flags & 0x08) != 0;
  final rrPresent = (flags & 0x10) != 0;
  var i = 1;
  int bpm;
  if (hr16) {
    if (data.length < 3) throw HrParseException('packet too short for uint16 HR');
    bpm = _u16(data, i);
    i += 2;
  } else {
    bpm = data[i];
    i += 1;
  }
  final supported = contactBits == 2 || contactBits == 3;
  final bool? contact = supported ? contactBits == 3 : null;
  int? ee;
  if (eePresent) {
    if (data.length < i + 2) throw HrParseException('packet too short for energy expended');
    ee = _u16(data, i);
    i += 2;
  }
  final rr = <double>[];
  if (rrPresent) {
    while (i + 1 < data.length) {
      rr.add(_round1(_u16(data, i) * 1000.0 / 1024.0));
      i += 2;
    }
  }
  return HrMeasurement(
    bpm: bpm,
    sensorContactSupported: supported,
    sensorContact: contact,
    energyExpended: ee,
    rrIntervalsMs: rr,
    hr16bit: hr16,
  );
}

/// Build a 0x2A37 packet (used by demo mode and tests).
List<int> buildHrPacket(int bpm,
    {List<double> rrMs = const [], bool? contact = true, int? energy, bool force16 = false}) {
  var flags = 0;
  final body = <int>[];
  if (bpm > 255 || force16) {
    flags |= 0x01;
    body.addAll([bpm & 0xff, (bpm >> 8) & 0xff]);
  } else {
    body.add(bpm);
  }
  if (contact != null) flags |= 0x04 | (contact ? 0x02 : 0);
  if (energy != null) {
    flags |= 0x08;
    body.addAll([energy & 0xff, (energy >> 8) & 0xff]);
  }
  if (rrMs.isNotEmpty) {
    flags |= 0x10;
    for (final r in rrMs) {
      final raw = (r * 1024 / 1000).round();
      body.addAll([raw & 0xff, (raw >> 8) & 0xff]);
    }
  }
  return [flags, ...body];
}

String toHex(List<int> d) => d.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
