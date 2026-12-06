/// Fallback RR estimation from a raw PPG stream: band-pass (moving-average difference),
/// adaptive-threshold peak detection with a refractory period, peak-to-peak intervals.
///
/// NOTE: the Bluetooth Heart Rate Service (0x180D / 0x2A37) carries NO PPG, so the app
/// currently has no PPG source. This module is input-agnostic: feed it samples from any
/// [PpgSource] (vendor SDK, Health Connect, custom GATT ...) and it yields RR in ms.
library;

import 'dart:async';
import 'dart:collection';

/// Anything that can deliver raw PPG samples.
abstract class PpgSource {
  double get sampleRateHz;
  Stream<List<double>> get samples;
}

class PpgRrEstimator {
  final double fs;
  final double refractoryMs;
  final double maxGapMs;
  final double thresholdFraction;
  final double warmupSeconds;

  late final int _smoothN, _baseN, _ampN;
  final Queue<double> _smoothBuf = Queue(), _baseBuf = Queue(), _ampBuf = Queue();
  double _smoothSum = 0, _baseSum = 0;
  double _y0 = 0, _y1 = 0, _y2 = 0; // last three band-passed samples (y1 = candidate)
  int _n = 0; // samples consumed
  double? _lastPeakMs;
  double? _lastPeakAmp;
  final Queue<double> _recent = Queue(); // last accepted intervals (median -> adaptive refractory)

  PpgRrEstimator({
    required this.fs,
    this.refractoryMs = 300,
    this.maxGapMs = 2500,
    this.thresholdFraction = 0.4,
    this.warmupSeconds = 2.5,
  }) {
    if (fs < 20) throw ArgumentError('PPG sample rate must be >= 20 Hz');
    _smoothN = (0.12 * fs).round().clamp(1, 1 << 20);
    _baseN = (1.0 * fs).round().clamp(2, 1 << 20);
    _ampN = (3.0 * fs).round();
  }

  /// Feed samples; returns the RR intervals (ms) completed by them.
  List<double> addSamples(Iterable<double> xs) {
    final out = <double>[];
    for (final x in xs) {
      final rr = _push(x);
      if (rr != null) out.add(rr);
    }
    return out;
  }

  double? _push(double x) {
    // high-pass: raw - moving average(1 s); low-pass: moving average(0.12 s)
    _baseBuf.add(x);
    _baseSum += x;
    if (_baseBuf.length > _baseN) _baseSum -= _baseBuf.removeFirst();
    final hp = x - _baseSum / _baseBuf.length;
    _smoothBuf.add(hp);
    _smoothSum += hp;
    if (_smoothBuf.length > _smoothN) _smoothSum -= _smoothBuf.removeFirst();
    final y = _smoothSum / _smoothBuf.length;

    _ampBuf.add(y);
    if (_ampBuf.length > _ampN) _ampBuf.removeFirst();
    _y0 = _y1;
    _y1 = _y2;
    _y2 = y;
    _n++;
    if (_n < warmupSeconds * fs || _n < 3) return null;
    if (!(_y1 > _y0 && _y1 >= _y2)) return null;
    var amp = 0.0;
    for (final v in _ampBuf) {
      if (v > amp) amp = v;
    }
    if (_y1 <= 0 || _y1 < thresholdFraction * amp) return null;

    final denom = _y0 - 2 * _y1 + _y2;
    final off = denom == 0 ? 0.0 : 0.5 * (_y0 - _y2) / denom; // parabolic peak position
    final tMs = (_n - 2 + off) * 1000.0 / fs;

    final lp = _lastPeakMs;
    if (lp != null) {
      final gap = tMs - lp;
      final minGap = _recent.isEmpty ? refractoryMs : (0.5 * _medianRecent()).clamp(refractoryMs, 600.0).toDouble();
      if (gap < minGap) {
        // a bigger peak inside the refractory period replaces the previous one (wrong pick)
        if (_y1 > (_lastPeakAmp ?? 0) * 1.3 && gap < refractoryMs) {
          _lastPeakMs = tMs;
          _lastPeakAmp = _y1;
        }
        return null;
      }
      _lastPeakMs = tMs;
      _lastPeakAmp = _y1;
      if (gap > maxGapMs) {
        _recent.clear();
        return null; // signal dropout: do not report a bogus long interval
      }
      _recent.add(gap);
      if (_recent.length > 5) _recent.removeFirst();
      return gap;
    }
    _lastPeakMs = tMs;
    _lastPeakAmp = _y1;
    return null;
  }

  double _medianRecent() {
    final v = _recent.toList()..sort();
    return v[v.length ~/ 2];
  }

  void reset() {
    _smoothBuf.clear();
    _baseBuf.clear();
    _ampBuf.clear();
    _smoothSum = _baseSum = 0;
    _y0 = _y1 = _y2 = 0;
    _n = 0;
    _lastPeakMs = _lastPeakAmp = null;
    _recent.clear();
  }
}

/// Stream adapter: samples in, RR intervals (ms) out.
Stream<double> estimateRrStream(Stream<double> samples, double sampleRateHz) async* {
  final est = PpgRrEstimator(fs: sampleRateHz);
  await for (final x in samples) {
    for (final rr in est.addSamples([x])) {
      yield rr;
    }
  }
}
