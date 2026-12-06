/// HIGH/LOW alert logic with debounce + hysteresis (port of hr_alerts.py).
///
/// * zone = high if bpm > high, low if bpm < low
/// * alert becomes ACTIVE after [holdS] s in the zone -> one event
/// * while active: a reminder event at most every [cooldownS] s
/// * clears after [holdS] s back inside [low + hyst, high - hyst]
library;

const defaultHigh = 120;
const defaultLow = 50;

class AlertEvent {
  final String kind; // 'high' | 'low'
  final int bpm;
  final int threshold;
  final bool reminder;
  const AlertEvent(this.kind, this.bpm, this.threshold, {this.reminder = false});
}

class AlertState {
  int high, low;
  final double holdS, cooldownS;
  final int hyst;
  bool enabled;
  String? active;
  String? _cand;
  double? _candSince, _normalSince, _lastFire;

  AlertState({this.high = defaultHigh, this.low = defaultLow, this.holdS = 3, this.cooldownS = 60, this.hyst = 2, this.enabled = true});

  void setLimits(int high, int low, bool enabled) {
    this.high = high;
    this.low = low;
    this.enabled = enabled;
    if (!enabled) reset();
  }

  void reset() {
    active = _cand = null;
    _candSince = _normalSince = _lastFire = null;
  }

  String? zone(int bpm) => bpm > high ? 'high' : (bpm < low ? 'low' : null);

  /// [now] in seconds (monotonic). Returns an event to announce, or null.
  AlertEvent? update(int bpm, double now) {
    if (!enabled) return null;
    final z = zone(bpm);
    if (z != _cand) {
      _cand = z;
      _candSince = now;
    }
    if (active != null) {
      final inside = bpm >= low + hyst && bpm <= high - hyst;
      if (inside) {
        _normalSince ??= now;
        if (now - _normalSince! >= holdS) {
          active = null;
          _normalSince = null;
        }
      } else {
        _normalSince = null;
      }
    }
    if (z != null && now - _candSince! >= holdS) {
      final thr = z == 'high' ? high : low;
      if (active != z) {
        active = z;
        _lastFire = now;
        _normalSince = null;
        return AlertEvent(z, bpm, thr);
      }
      if (now - _lastFire! >= cooldownS) {
        _lastFire = now;
        return AlertEvent(z, bpm, thr, reminder: true);
      }
    }
    return null;
  }
}
