import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/bkk_time.dart';
import 'package:hr_monitor/devices.dart';
import 'package:hr_monitor/hr_parser.dart';

void main() {
  group('parseHrMeasurement (0x2A37)', () {
    test('uint8 basic', () {
      final m = parseHrMeasurement([0x00, 72]);
      expect(m.bpm, 72);
      expect(m.hr16bit, isFalse);
      expect(m.sensorContact, isNull);
      expect(m.sensorContactSupported, isFalse);
      expect(m.energyExpended, isNull);
      expect(m.rrIntervalsMs, isEmpty);
    });
    test('uint16 HR', () {
      final m = parseHrMeasurement([0x01, 0x2C, 0x01]);
      expect(m.bpm, 300);
      expect(m.hr16bit, isTrue);
    });
    test('sensor contact', () {
      expect(parseHrMeasurement([0x06, 60]).sensorContact, isTrue);
      expect(parseHrMeasurement([0x04, 60]).sensorContact, isFalse);
      expect(parseHrMeasurement([0x02, 60]).sensorContact, isNull);
    });
    test('energy + RR', () {
      final m = parseHrMeasurement([0x18, 80, 0x02, 0x01, 0x00, 0x04, 0x00, 0x02]);
      expect(m.bpm, 80);
      expect(m.energyExpended, 258);
      expect(m.rrIntervalsMs, [1000.0, 500.0]);
    });
    test('RR only (Polar style)', () {
      final m = parseHrMeasurement([0x16, 0x3E, 0x2C, 0x03]);
      expect(m.bpm, 62);
      expect(m.sensorContact, isTrue);
      expect(m.rrIntervalsMs, [(0x032C * 1000 / 1024 * 10).round() / 10]);
    });
    test('real packets from two wearables (0051, 0053)', () {
      expect(parseHrMeasurement([0x00, 0x51]).bpm, 81);
      expect(parseHrMeasurement([0x00, 0x53]).bpm, 83);
    });
    test('builder round trip', () {
      final m = parseHrMeasurement(buildHrPacket(150, rrMs: [400, 401.5], contact: true, energy: 12, force16: true));
      expect(m.bpm, 150);
      expect(m.hr16bit, isTrue);
      expect(m.energyExpended, 12);
      expect(m.rrIntervalsMs.map((r) => r.round()), [400, 401]);
    });
    test('too short', () {
      expect(() => parseHrMeasurement([0x00]), throwsA(isA<HrParseException>()));
      expect(() => parseHrMeasurement([0x01, 0x50]), throwsA(isA<HrParseException>()));
    });
  });

  group('device matching', () {
    const dev = DeviceInfo(
        key: 'test', name: 'Test Device A', address: 'TEST-ADDR-A', nameHints: ['DevA'], color: Color(0xFF000000));
    test('no preloaded devices', () {
      expect(builtInDevices, isEmpty);
    });
    test('matches by address (case-insensitive)', () {
      expect(dev.matches('test-addr-a', ''), isTrue);
    });
    test('matches by advertised name when Android shows another address', () {
      expect(dev.matches('TEST-OTHER', 'DevA Pro'), isTrue);
    });
    test('no false match', () {
      expect(dev.matches('TEST-OTHER', 'Polar H10'), isFalse);
    });
    test('saved devices encode/decode', () {
      final saved = decodeSaved('[{"name":"Polar H10 123","address":"test-addr-x"},{"name":"DevA","address":"TEST-ADDR-A"}]');
      expect(saved.first.key, 'addr:TEST-ADDR-X');
      final reg = buildRegistry(saved);
      expect(reg.length, 2);
      expect(decodeSaved(encodeSaved(saved)).length, 2);
    });
  });

  group('Bangkok time', () {
    test('formats in UTC+7', () {
      final t = DateTime.utc(2026, 11, 12, 6, 30, 5, 123);
      expect(fmtTime(t), '13:30:05');
      expect(fmtDate(t), '12 Nov 2026');
      expect(isoBkk(t), '2026-11-12T13:30:05.123+07:00');
      expect(fileStamp(t), '20261112_133005');
    });
  });
}
