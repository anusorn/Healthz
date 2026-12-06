/// HRV (RMSSD / SDNN) from RR intervals.
///
/// * RR comes from the watch (BLE Heart Rate Measurement) or - fallback - from
///   [PpgRrEstimator] (peak-to-peak intervals of a raw PPG stream).
/// * Values are computed over a rolling window (default 5 min) and recomputed
///   once per window (default every 5 min), not continuously.
/// * Never derived from BPM averages.
library;

import 'dart:math';

const hrvWindowSeconds = 300; // 5 minutes
const hrvMinIntervals = 60; // valid RR needed in a window before a value is shown
const rrMinMs = 300.0;
const rrMaxMs = 2000.0;
const rrMaxJump = 0.25; // >25 % away from the local median of the neighbours = artifact

enum HrvSource { watch, ppg }

extension HrvSourceText on HrvSource {
  String get db => this == HrvSource.watch ? 'watch' : 'ppg';
  String get label => this == HrvSource.watch ? 'RR จากนาฬิกา' : 'ประมาณจาก PPG';
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// true = usable interval. Rejects RR outside [rrMinMs, rrMaxMs] and values that differ by
/// more than [maxJump] from the median of up to 4 in-range neighbours (2 each side).
List<bool> rrValidity(List<double> rr, {double maxJump = rrMaxJump}) {
  final inRange = [for (final r in rr) r >= rrMinMs && r <= rrMaxMs];
  final ok = List<bool>.from(inRange);
  for (var i = 0; i < rr.length; i++) {
    if (!inRange[i]) continue;
    final nb = <double>[];
    for (var j = i - 2; j <= i + 2; j++) {
      if (j != i && j >= 0 && j < rr.length && inRange[j]) nb.add(rr[j]);
    }
    if (nb.length >= 2 && (rr[i] - _median(nb)).abs() > maxJump * _median(nb)) ok[i] = false;
  }
  return ok;
}

class HrvStats {
  final double rmssd, sdnn, meanRr;
  final int count, artifacts;
  const HrvStats(this.rmssd, this.sdnn, this.meanRr, this.count, this.artifacts);
  double get meanHr => 60000 / meanRr;
}

/// RMSSD over successive pairs where BOTH intervals are valid (a rejected beat is never
/// bridged), SDNN = sample standard deviation (n-1) of the valid intervals.
/// Returns null when fewer than [minCount] valid intervals (or < 3) are available.
HrvStats? computeHrv(List<double> rr, {int minCount = 3, double maxJump = rrMaxJump}) {
  final ok = rrValidity(rr, maxJump: maxJump);
  final valid = [for (var i = 0; i < rr.length; i++) if (ok[i]) rr[i]];
  if (valid.length < max(3, minCount)) return null;
  final mean = valid.reduce((a, b) => a + b) / valid.length;
  final sdnn = sqrt(valid.fold<double>(0, (a, v) => a + (v - mean) * (v - mean)) / (valid.length - 1));
  var sq = 0.0;
  var pairs = 0;
  for (var i = 1; i < rr.length; i++) {
    if (ok[i] && ok[i - 1]) {
      final d = rr[i] - rr[i - 1];
      sq += d * d;
      pairs++;
    }
  }
  if (pairs == 0) return null;
  return HrvStats(sqrt(sq / pairs), sdnn, mean, valid.length, rr.length - valid.length);
}

class HrvResult {
  final double rmssd, sdnn, meanHr;
  final int count, artifacts, windowSeconds;
  final HrvSource source;
  final DateTime calculatedAt, windowStart, windowEnd;
  const HrvResult({
    required this.rmssd, required this.sdnn, required this.meanHr, required this.count,
    required this.artifacts, required this.windowSeconds, required this.source,
    required this.calculatedAt, required this.windowStart, required this.windowEnd,
  });
}

class _Beat {
  final DateTime at;
  final double rr;
  _Beat(this.at, this.rr);
}

/// Per-device rolling window. Time is passed in (no clock inside) so it is testable.
class HrvTracker {
  final int windowSeconds;
  final int minIntervals;
  final List<_Beat> _watch = [], _ppg = [];
  final List<HrvResult> history = []; // newest last, capped
  DateTime? _due; // next calculation time; null until the first interval arrives
  DateTime? _startedAt;
  DateTime? get startedAt => _startedAt;
  HrvResult? last;
  DateTime? lastAttemptAt;
  bool lastAttemptFailed = false; // computed on schedule but too few valid intervals
  bool everWatch = false, everPpg = false;

  HrvTracker({this.windowSeconds = hrvWindowSeconds, this.minIntervals = hrvMinIntervals});

  Duration get _win => Duration(seconds: windowSeconds);

  /// Add intervals that arrived at [at].
  void add(DateTime at, List<double> rr, HrvSource src) {
    if (rr.isEmpty) return;
    final buf = src == HrvSource.watch ? _watch : _ppg;
    for (final r in rr) {
      buf.add(_Beat(at, r));
    }
    if (src == HrvSource.watch) {
      everWatch = true;
    } else {
      everPpg = true;
    }
    _startedAt ??= at;
    _due ??= at.add(_win);
  }

  int get watchCount => _watch.length;
  int get ppgCount => _ppg.length;

  /// Source currently feeding the window (watch wins), null = nothing in the window.
  HrvSource? get activeSource =>
      _watch.isNotEmpty ? HrvSource.watch : (_ppg.isNotEmpty ? HrvSource.ppg : null);

  int get collected => activeSource == HrvSource.watch ? _watch.length : _ppg.length;
  DateTime? get nextCalculation => _due;
  bool get hasAnyData => everWatch || everPpg;

  /// Seconds collected towards the next calculation (0..windowSeconds).
  double progressSeconds(DateTime now) {
    final d = _due;
    if (d == null) return 0;
    return (windowSeconds - d.difference(now).inMilliseconds / 1000.0).clamp(0, windowSeconds).toDouble();
  }

  void _trim(DateTime now) {
    final cut = now.subtract(_win);
    _watch.removeWhere((b) => b.at.isBefore(cut));
    _ppg.removeWhere((b) => b.at.isBefore(cut));
  }

  /// Call about once a second. Returns a new [HrvResult] only when a scheduled
  /// calculation produced one; otherwise null.
  HrvResult? tick(DateTime now) {
    _trim(now);
    if (_watch.isEmpty && _ppg.isEmpty && _due != null) {
      // Nothing left in the window (no RR for a whole window): collect again from scratch.
      _due = null;
      _startedAt = null;
      return null;
    }
    final d = _due;
    if (d == null || now.isBefore(d)) return null;
    // advance on the fixed 5-minute cadence (skip missed slots after e.g. app suspend)
    var nd = d.add(_win);
    while (!nd.isAfter(now)) {
      nd = nd.add(_win);
    }
    _due = nd;
    lastAttemptAt = now;
    HrvStats? st;
    HrvSource? src;
    final candidates = [
      (HrvSource.watch, _watch),
      (HrvSource.ppg, _ppg),
    ];
    for (final (s, buf) in candidates) {
      final stats = computeHrv([for (final b in buf) b.rr], minCount: minIntervals);
      if (stats != null) {
        st = stats;
        src = s;
        break;
      }
    }
    if (st == null || src == null) {
      lastAttemptFailed = true;
      return null;
    }
    lastAttemptFailed = false;
    final r = HrvResult(
      rmssd: st.rmssd, sdnn: st.sdnn, meanHr: st.meanHr, count: st.count, artifacts: st.artifacts,
      windowSeconds: windowSeconds, source: src, calculatedAt: now,
      windowStart: now.subtract(_win), windowEnd: now,
    );
    last = r;
    history.add(r);
    if (history.length > 12) history.removeAt(0);
    return r;
  }
}
