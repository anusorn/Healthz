/// Synthetic PPG-like pulse train (tests + demo mode only - never real data).
library;

import 'dart:math';

class SyntheticPpg {
  final double fs;
  final double Function(int beat) rrMs; // interval after beat k
  final double noise;
  final Random _rnd;
  final List<double> beatTimesMs = [];
  int _i = 0;
  int _beatNo = 0; // index of the last generated beat

  SyntheticPpg({required this.fs, required this.rrMs, this.noise = 0, int seed = 1, double firstBeatMs = 400})
      : _rnd = Random(seed) {
    beatTimesMs.add(firstBeatMs);
  }

  double _g(double t, double c, double s) => exp(-0.5 * pow((t - c) / s, 2));

  List<double> next(int n) {
    final out = <double>[];
    for (var k = 0; k < n; k++) {
      final tMs = _i * 1000.0 / fs;
      while (beatTimesMs.last < tMs + 1500) {
        beatTimesMs.add(beatTimesMs.last + rrMs(_beatNo++));
      }
      while (beatTimesMs.length > 8 && beatTimesMs[1] < tMs - 1500) {
        beatTimesMs.removeAt(0);
      }
      var v = 0.0;
      for (final b in beatTimesMs) {
        final d = tMs - b;
        if (d < -300 || d > 1000) continue;
        v += _g(d, 0, 70) + 0.3 * _g(d, 300, 90); // systolic peak + dicrotic bump
      }
      v += 0.4 * sin(2 * pi * 0.2 * tMs / 1000) + (noise == 0 ? 0 : noise * (_rnd.nextDouble() * 2 - 1));
      out.add(v);
      _i++;
    }
    return out;
  }
}
