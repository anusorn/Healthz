/// BLE access for the whole app, with a Windows backend.
///
/// flutter_blue_plus has NO Windows implementation (its platform channel is never
/// registered on Windows, so the first call throws MissingPluginException
/// "No implementation found for method flutterRestart"). On Windows we therefore go
/// through flutter_blue_plus_windows (a wrapper over win_ble / BLEServer.exe); on
/// Android/iOS/macOS/Linux the original flutter_blue_plus is called unchanged.
///
/// The platform scanner is ONE shared resource. [Ble] owns it and hands it out as sessions:
///  * a *user scan* ([userScan], the Scan page) always runs its full timeout (or until
///    [stopUserScan]); nothing else can stop, restart or replace it;
///  * a *background scan* ([backgroundScan], the monitor looking for watched devices) yields to a
///    user scan, can only be stopped by [stopBackgroundScan] (never touches a user scan) and is
///    simply started again by its owner once the user scan is over.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:flutter_blue_plus_windows/flutter_blue_plus_windows.dart' as win show FlutterBluePlus;

// Re-export all BLE types (Guid, ScanResult, BluetoothDevice, ...) but not the
// platform-specific FlutterBluePlus class: use [Ble] instead.
export 'package:flutter_blue_plus/flutter_blue_plus.dart' hide FlutterBluePlus;

/// True when the Windows BLE backend (win_ble) must be used.
bool get bleUsesWindowsBackend => Platform.isWindows;

/// The raw platform scanner (swappable in tests).
abstract class BlePlatform {
  Future<bool> get isSupported;
  Stream<fbp.BluetoothAdapterState> get adapterState;
  Stream<List<fbp.ScanResult>> get scanResults;
  bool get isScanningNow;
  Stream<bool> get isScanning;
  Future<bool> adapterUsable(Duration wait);

  /// Starts scanning. May resolve as soon as scanning has started (Windows) or only when it
  /// has ended; callers must not rely on either.
  Future<void> startScan(List<fbp.Guid> withServices, Duration timeout);
  Future<void> stopScan();

  /// Minimum pause between a scan stopping and the next one starting.
  Duration get restartSettle;
}

class RealBlePlatform implements BlePlatform {
  @override
  Future<bool> get isSupported =>
      bleUsesWindowsBackend ? win.FlutterBluePlus.isSupported : fbp.FlutterBluePlus.isSupported;

  @override
  Stream<fbp.BluetoothAdapterState> get adapterState =>
      bleUsesWindowsBackend ? win.FlutterBluePlus.adapterState : fbp.FlutterBluePlus.adapterState;

  /// Android et al: onScanResults. Windows: scanResults.
  @override
  Stream<List<fbp.ScanResult>> get scanResults =>
      bleUsesWindowsBackend ? win.FlutterBluePlus.scanResults : fbp.FlutterBluePlus.onScanResults;

  @override
  bool get isScanningNow =>
      bleUsesWindowsBackend ? win.FlutterBluePlus.isScanningNow : fbp.FlutterBluePlus.isScanningNow;

  @override
  Stream<bool> get isScanning =>
      bleUsesWindowsBackend ? win.FlutterBluePlus.isScanning : fbp.FlutterBluePlus.isScanning;

  /// On Windows the state can stay `unknown` while BLEServer.exe starts; that is treated as
  /// usable (a real failure is then reported by the scan itself).
  @override
  Future<bool> adapterUsable(Duration wait) async {
    if (!bleUsesWindowsBackend) {
      return fbp.FlutterBluePlus.adapterStateNow == fbp.BluetoothAdapterState.on;
    }
    final s = await adapterState
        .where((s) => s != fbp.BluetoothAdapterState.unknown)
        .first
        .timeout(wait, onTimeout: () => fbp.BluetoothAdapterState.unknown);
    return s == fbp.BluetoothAdapterState.on || s == fbp.BluetoothAdapterState.unknown;
  }

  @override
  Future<void> startScan(List<fbp.Guid> withServices, Duration timeout) => bleUsesWindowsBackend
      ? win.FlutterBluePlus.startScan(withServices: withServices, timeout: timeout)
      : fbp.FlutterBluePlus.startScan(withServices: withServices, timeout: timeout);

  @override
  Future<void> stopScan() =>
      bleUsesWindowsBackend ? win.FlutterBluePlus.stopScan() : fbp.FlutterBluePlus.stopScan();

  /// BLEServer.exe silently drops a scan that is started right after the previous one stopped
  /// (every other immediate restart returned 0 devices in testing).
  @override
  Duration get restartSettle => bleUsesWindowsBackend ? const Duration(milliseconds: 2000) : Duration.zero;
}

class _Scan {
  final bool user;
  final Completer<void> done = Completer<void>();
  Timer? safety;
  StreamSubscription<bool>? sub;
  bool started = false;
  _Scan(this.user);
  bool get cancelled => done.isCompleted;
}

class Ble {
  Ble._();

  /// Replaced in tests.
  static BlePlatform platform = RealBlePlatform();

  static _Scan? _user;
  static _Scan? _bg;
  static DateTime _lastStop = DateTime.fromMillisecondsSinceEpoch(0);
  // Serialises every start/stop on the platform so sessions can never interleave.
  static Future<void> _lock = Future.value();

  static Future<T> _serial<T>(Future<T> Function() f) {
    final r = _lock.then((_) => f());
    _lock = r.then((_) {}, onError: (_) {});
    return r;
  }

  static Future<bool> get isSupported => platform.isSupported;
  static Stream<fbp.BluetoothAdapterState> get adapterState => platform.adapterState;
  static Stream<List<fbp.ScanResult>> get scanResults => platform.scanResults;
  static bool get isScanningNow => platform.isScanningNow;
  static Stream<bool> get isScanning => platform.isScanning;

  /// Test helper: drops all sessions and restores a pristine state.
  @visibleForTesting
  static void resetForTesting([BlePlatform? p]) {
    for (final s in [_user, _bg]) {
      if (s != null) _finish(s);
    }
    _user = _bg = null;
    _lastStop = DateTime.fromMillisecondsSinceEpoch(0);
    _lock = Future.value();
    platform = p ?? RealBlePlatform();
  }

  static bool get userScanActive => _user != null;
  static bool get backgroundScanActive => _bg != null;

  /// true = usable, false = definitely off/unavailable.
  static Future<bool> adapterUsable({Duration wait = const Duration(seconds: 3)}) =>
      platform.adapterUsable(wait);

  static void _finish(_Scan s) {
    s.safety?.cancel();
    s.sub?.cancel();
    if (identical(_user, s)) _user = null;
    if (identical(_bg, s)) _bg = null;
    if (!s.done.isCompleted) {
      _lastStop = DateTime.now();
      s.done.complete();
    }
  }

  /// Stops the platform scan (if running) and finishes [s]. Safe to call repeatedly.
  static Future<void> _end(_Scan s) async {
    _finish(s);
    await _serial(() async {
      if (s.started && platform.isScanningNow && !_otherActive(s)) {
        await platform.stopScan();
        _lastStop = DateTime.now();
      }
    });
  }

  static bool _otherActive(_Scan s) => (_user != null && !identical(_user, s)) || (_bg != null && !identical(_bg, s));

  static Future<void> _run(_Scan s, List<fbp.Guid> withServices, Duration timeout) async {
    // Never let a hung platform call keep a session alive for ever.
    s.safety = Timer(timeout + const Duration(seconds: 15), () => _end(s));
    await _serial(() async {
      if (s.cancelled) return;
      final since = DateTime.now().difference(_lastStop);
      if (since < platform.restartSettle) await Future.delayed(platform.restartSettle - since);
      if (s.cancelled) return;
      await platform.startScan(withServices, timeout);
      s.started = true;
    });
    if (!s.cancelled) {
      if (!platform.isScanningNow) {
        _finish(s); // already over
      } else {
        // Nobody else can stop the platform scan (sessions are exclusive), so `false` here is
        // the scan reaching its own timeout (or the OS ending it).
        s.sub = platform.isScanning.listen((on) {
          if (!on && s.started) _finish(s);
        });
      }
    }
    await s.done.future;
  }

  /// A scan started by the user. Resolves after the full [timeout] (or [stopUserScan]).
  /// Preempts a background scan; no other caller can end it early.
  static Future<void> userScan({required List<fbp.Guid> withServices, required Duration timeout}) async {
    final prev = _user;
    if (prev != null) await _end(prev);
    final s = _Scan(true);
    _user = s;
    final bg = _bg;
    if (bg != null) {
      _finish(bg);
    }
    // the platform scan of the preempted background session is stopped here, inside the lock
    await _serial(() async {
      if (bg != null && platform.isScanningNow) {
        await platform.stopScan();
        _lastStop = DateTime.now();
      }
    });
    await _run(s, withServices, timeout);
  }

  static Future<void> stopUserScan() async {
    final s = _user;
    if (s != null) await _end(s);
  }

  /// The monitor's scan for watched devices. Does nothing while a user scan is active (call it
  /// again later); never replaces any running scan.
  static Future<void> backgroundScan({required List<fbp.Guid> withServices, required Duration timeout}) async {
    if (_user != null || _bg != null) return;
    final s = _Scan(false);
    _bg = s;
    await _run(s, withServices, timeout);
  }

  /// Stops only the background scan. A user scan is never touched.
  static Future<void> stopBackgroundScan() async {
    final s = _bg;
    if (s != null) await _end(s);
  }
}