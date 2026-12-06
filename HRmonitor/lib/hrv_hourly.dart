/// Hourly HRV summary + personal baseline + wearable-style status.
///
/// Classification is based on RMSSD only (ln of the hour's mean RMSSD vs the personal
/// baseline of past hours). SDNN is stored and shown but does not affect the status.
/// This is a wellness indicator, not a medical diagnosis.
library;

import 'dart:math';

// ---- tunable constants -------------------------------------------------------------
const hourlyMinWindows = 6; // valid 5-min windows needed in an hour
const baselineDays = 21; // look-back for the baseline
const baselineMinHours = 24; // valid past hours needed before classifying
const zBalancedAbs = 1.0; // |z| <= 1.0            -> balanced
const zLowBelow = -1.5; // z < -1.5               -> low
//                         everything else        -> unbalanced
const baselineMinSd = 0.05; // floor for SD of ln(RMSSD) (avoids division by ~0)

enum HrvHourStatus { insufficient, buildingBaseline, balanced, unbalanced, low }

extension HrvHourStatusText on HrvHourStatus {
  String get db => switch (this) {
        HrvHourStatus.insufficient => 'insufficient',
        HrvHourStatus.buildingBaseline => 'building_baseline',
        HrvHourStatus.balanced => 'balanced',
        HrvHourStatus.unbalanced => 'unbalanced',
        HrvHourStatus.low => 'low',
      };
  String get thai => switch (this) {
        HrvHourStatus.insufficient => 'ข้อมูลไม่พอ',
        HrvHourStatus.buildingBaseline => 'กำลังสร้าง baseline',
        HrvHourStatus.balanced => 'สมดุล',
        HrvHourStatus.unbalanced => 'ไม่สมดุล',
        HrvHourStatus.low => 'ต่ำ',
      };
  static HrvHourStatus parse(String s) =>
      HrvHourStatus.values.firstWhere((e) => e.db == s, orElse: () => HrvHourStatus.insufficient);
}

/// One 5-minute calculation (row of the `hrv` table) as input to the aggregation.
class WindowValue {
  final double rmssd, sdnn;
  const WindowValue(this.rmssd, this.sdnn);
}

class HourAggregate {
  final double rmssdMean, sdnnMean;
  final int windowCount;
  const HourAggregate(this.rmssdMean, this.sdnnMean, this.windowCount);
  bool get valid => windowCount >= hourlyMinWindows;
}

/// Mean RMSSD / SDNN of one hour's windows; null when there are none.
HourAggregate? aggregateHour(List<WindowValue> w) {
  if (w.isEmpty) return null;
  final r = w.fold<double>(0, (a, e) => a + e.rmssd) / w.length;
  final s = w.fold<double>(0, (a, e) => a + e.sdnn) / w.length;
  return HourAggregate(r, s, w.length);
}

class Baseline {
  final double meanLn, sd;
  final int hours;
  const Baseline(this.meanLn, this.sd, this.hours);
  bool get ready => hours >= baselineMinHours;
}

/// [pastMeanRmssd] = mean RMSSD (ms) of each valid past hour (last 21 days, current hour excluded).
Baseline baselineFrom(List<double> pastMeanRmssd) {
  final ln = [for (final v in pastMeanRmssd) if (v > 0) log(v)];
  if (ln.isEmpty) return const Baseline(0, 0, 0);
  final mean = ln.reduce((a, b) => a + b) / ln.length;
  final sd = ln.length < 2
      ? 0.0
      : sqrt(ln.fold<double>(0, (a, v) => a + (v - mean) * (v - mean)) / (ln.length - 1));
  return Baseline(mean, max(sd, baselineMinSd), ln.length);
}

double zScore(double hourMeanRmssd, Baseline b) => (log(hourMeanRmssd) - b.meanLn) / b.sd;

HrvHourStatus classifyZ(double z) {
  if (z.abs() <= zBalancedAbs) return HrvHourStatus.balanced;
  if (z < zLowBelow) return HrvHourStatus.low;
  return HrvHourStatus.unbalanced;
}

class HourVerdict {
  final HrvHourStatus status;
  final double? z;
  final Baseline baseline;
  const HourVerdict(this.status, this.z, this.baseline);
}

HourVerdict evaluateHour(HourAggregate h, List<double> pastMeanRmssd) {
  final b = baselineFrom(pastMeanRmssd);
  if (!h.valid) return HourVerdict(HrvHourStatus.insufficient, null, b);
  if (!b.ready) return HourVerdict(HrvHourStatus.buildingBaseline, null, b);
  final z = zScore(h.rmssdMean, b);
  return HourVerdict(classifyZ(z), z, b);
}

/// Row of `hrv_hourly` for the UI.
class HourlyRow {
  final DateTime hourStart; // instant
  final double? rmssdMean, sdnnMean, z;
  final int windowCount, baselineHours;
  final HrvHourStatus status;
  const HourlyRow({
    required this.hourStart, required this.rmssdMean, required this.sdnnMean, required this.windowCount,
    required this.baselineHours, required this.z, required this.status,
  });
}
