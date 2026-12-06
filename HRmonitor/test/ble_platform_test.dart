import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:hr_monitor/ble_platform.dart';
import 'package:hr_monitor/devices.dart';
import 'package:hr_monitor/hr_backend.dart';
import 'package:hr_monitor/hr_parser.dart';

/// Behaves like the Windows backend: startScan returns as soon as scanning has started, a
/// startScan while one is running stops that one first (isScanning goes false, then true), the
/// timeout ends the scan on its own.
class FakePlatform implements BlePlatform {
  bool _scanning = false;
  Timer? _timer;
  final _flips = StreamController<bool>.broadcast();
  int starts = 0, stops = 0, replaced = 0;
  final startTimes = <Duration>[];
  final sw = Stopwatch()..start();

  @override
  Future<void> startScan(List<Guid> withServices, Duration timeout) async {
    if (_scanning) {
      replaced++;
      await stopScan();
    }
    starts++;
    startTimes.add(sw.elapsed);
    _scanning = true;
    _flips.add(true);
    _timer = Timer(timeout, () {
      if (_scanning) {
        _scanning = false;
        _flips.add(false);
      }
    });
  }

  @override
  Future<void> stopScan() async {
    _timer?.cancel();
    stops++;
    if (_scanning) {
      _scanning = false;
      _flips.add(false);
    }
  }

  @override
  bool get isScanningNow => _scanning;
  @override
  Stream<bool> get isScanning => _flips.stream;
  @override
  Stream<List<ScanResult>> get scanResults => const Stream.empty();
  @override
  Future<bool> get isSupported async => true;
  @override
  Stream<BluetoothAdapterState> get adapterState => Stream.value(BluetoothAdapterState.on);
  @override
  Future<bool> adapterUsable(Duration wait) async => true;
  @override
  Duration get restartSettle => const Duration(milliseconds: 100);
}

class _L implements BackendListener {
  @override
  void onStatus(String key, LinkState state, String text) {}
  @override
  void onConnected(String key, String name, String remoteId, double seconds, int? battery) {}
  @override
  void onHr(String key, HrMeasurement m, List<int> raw) {}
  @override
  void onPpgSamples(String key, List<double> samples, double sampleRateHz) {}
}

const _unresolved = DeviceInfo(
    key: 'fake', name: 'Fake', address: 'TEST-ADDR-0', nameHints: ['ZZZ_NO_SUCH_DEVICE'], color: Color(0xFF000000));

final _hrs = [Guid('180D')];

Future<Duration> _timedUserScan(Duration timeout) async {
  final sw = Stopwatch()..start();
  await Ble.userScan(withServices: _hrs, timeout: timeout);
  return sw.elapsed;
}

void main() {
  late FakePlatform fake;
  setUp(() {
    fake = FakePlatform();
    Ble.resetForTesting(fake);
  });
  tearDown(() => Ble.resetForTesting());

  test('Windows uses the win_ble backend, other platforms use flutter_blue_plus', () {
    expect(bleUsesWindowsBackend, Platform.isWindows);
  });

  // Regression: flutter_blue_plus has no Windows plugin, so any direct FlutterBluePlus call on
  // Windows throws MissingPluginException (flutterRestart). All BLE access must go through Ble.
  test('only ble_platform.dart may touch FlutterBluePlus directly', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = f.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart') || path.endsWith('lib/ble_platform.dart')) continue;
      final src = f.readAsStringSync();
      if (src.contains("package:flutter_blue_plus/") || RegExp(r'\bFlutterBluePlus\.').hasMatch(src)) {
        offenders.add(path);
      }
    }
    expect(offenders, isEmpty);
  });

  test('windows scan backend package is a dependency', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('flutter_blue_plus_windows'));
  });

  test('user scan alone lasts the full timeout', () async {
    final d = await _timedUserScan(const Duration(seconds: 2));
    expect(d, greaterThanOrEqualTo(const Duration(milliseconds: 1900)));
    expect(d, lessThan(const Duration(milliseconds: 2600)));
    expect(Ble.userScanActive, isFalse);
    expect(fake.isScanningNow, isFalse);
  });

  test('user scan lasts the full timeout while BleBackend has nothing unresolved', () async {
    // the old bug: the backend tick saw !need && isScanningNow and stopped the page's scan
    final b = BleBackend(_L());
    addTearDown(b.dispose);
    final d = await _timedUserScan(const Duration(seconds: 4));
    expect(d, greaterThanOrEqualTo(const Duration(milliseconds: 3900)));
    expect(d, lessThan(const Duration(milliseconds: 4700)));
    expect(fake.starts, 1, reason: 'backend must not start/replace anything');
    expect(fake.replaced, 0);
    expect(fake.stops, 0, reason: 'only the natural timeout ends the scan');
  });

  test('user scan lasts the full timeout while BleBackend has an unresolved device; backend resumes after', () async {
    final b = BleBackend(_L());
    addTearDown(b.dispose);
    b.watch(_unresolved);
    await Future.delayed(const Duration(milliseconds: 2500));
    expect(Ble.backgroundScanActive, isTrue, reason: 'backend scans for its unresolved device');
    final startsBefore = fake.starts;

    final d = await _timedUserScan(const Duration(seconds: 4));
    expect(d, greaterThanOrEqualTo(const Duration(milliseconds: 3900)));
    expect(d, lessThan(const Duration(milliseconds: 5000))); // + settle after preempting the bg scan
    expect(fake.replaced, 0, reason: 'nobody may replace a running scan');
    expect(fake.starts, startsBefore + 1, reason: 'only the user scan started during the user scan');
    expect(Ble.backgroundScanActive, isFalse);

    // backend notices, and scans again after the user scan is over
    await Future.delayed(const Duration(milliseconds: 2500));
    expect(Ble.backgroundScanActive, isTrue);
    expect(fake.isScanningNow, isTrue);
    expect(fake.starts, startsBefore + 2);
  });

  test('overlapping startScan calls: one scan, user scan wins, stopBackgroundScan never touches it', () async {
    // two background scans at once -> second is a no-op
    final bg1 = Ble.backgroundScan(withServices: _hrs, timeout: const Duration(seconds: 30));
    final bg2 = Ble.backgroundScan(withServices: _hrs, timeout: const Duration(seconds: 30));
    await bg2; // returns immediately
    await Future.delayed(const Duration(milliseconds: 300));
    expect(fake.starts, 1);

    // user scan preempts the background scan (no replace), then runs alone
    final user = Ble.userScan(withServices: _hrs, timeout: const Duration(seconds: 3));
    await bg1; // background session is over
    await Future.delayed(const Duration(milliseconds: 400));
    expect(Ble.userScanActive, isTrue);
    expect(fake.replaced, 0);
    expect(fake.starts, 2);

    // a background scan request during a user scan is ignored; stopping it is a no-op
    await Ble.backgroundScan(withServices: _hrs, timeout: const Duration(seconds: 30));
    await Ble.stopBackgroundScan();
    expect(fake.starts, 2);
    expect(fake.isScanningNow, isTrue);

    // a second user scan replaces the first cleanly (first one resolves)
    final sw = Stopwatch()..start();
    final user2 = Ble.userScan(withServices: _hrs, timeout: const Duration(seconds: 2));
    await user;
    await user2;
    expect(sw.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 1900)));
    expect(fake.replaced, 0);
    expect(fake.isScanningNow, isFalse);
    expect(Ble.userScanActive, isFalse);
  });

  test('stopUserScan ends a user scan early and does not touch later sessions', () async {
    final sw = Stopwatch()..start();
    final u = Ble.userScan(withServices: _hrs, timeout: const Duration(seconds: 30));
    await Future.delayed(const Duration(milliseconds: 500));
    await Ble.stopUserScan();
    await u;
    expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
    expect(fake.isScanningNow, isFalse);
  });
}