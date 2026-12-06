import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../bkk_time.dart';
import '../monitor_controller.dart';

/// Live line chart; x = epoch seconds shown as Asia/Bangkok date/time.
class HrChart extends StatelessWidget {
  final List<Sample> samples;
  final Color color;
  final int windowSeconds; // 0 = all
  final int? high, low; // threshold lines (null = hidden)
  const HrChart({super.key, required this.samples, required this.color, required this.windowSeconds, this.high, this.low});

  static const highColor = Color(0xFFFF1744);
  static const lowColor = Color(0xFF2979FF);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final first = samples.isEmpty ? now - 60 : samples.first.t;
    final span = windowSeconds == 0 ? max(60, now - first) : windowSeconds;
    final minX = (now - span).toDouble();
    final maxX = now.toDouble() + 1;
    var vis = samples.where((s) => s.t >= minX).toList();
    // downsample long windows to keep drawing cheap (~1500 points max)
    final step = max(1, vis.length ~/ 1500);
    if (step > 1) vis = [for (var i = 0; i < vis.length; i += step) vis[i]];
    final spots = <FlSpot>[
      for (final s in vis) s.bpm == null ? FlSpot.nullSpot : FlSpot(s.t.toDouble(), s.bpm!.toDouble()),
    ];
    // y range covers the data and both limit lines, so the lines are always visible
    final ys = [...vis.where((s) => s.bpm != null).map((s) => s.bpm!), ?high, ?low];
    final rawLo = ys.isEmpty ? 50.0 : (ys.reduce(min) - 2).toDouble();
    final rawHi = ys.isEmpty ? 120.0 : (ys.reduce(max) + 2).toDouble();
    final yStep = _niceY((rawHi - rawLo) / 4);
    final lo = (rawLo / yStep).floorToDouble() * yStep;
    final hi = (rawHi / yStep).ceilToDouble() * yStep;
    final interval = _niceInterval(span / 3.0);
    final dateLabel = fmtDate(DateTime.now());
    final style = TextStyle(color: Colors.grey.shade400, fontSize: 10);

    return Column(children: [
      Expanded(
        child: LineChart(
          duration: Duration.zero,
          LineChartData(
            minX: minX,
            maxX: maxX,
            minY: lo,
            maxY: hi,
            clipData: const FlClipData.all(),
            lineTouchData: const LineTouchData(enabled: false),
            extraLinesData: ExtraLinesData(horizontalLines: [
              if (high != null) _limit(high!.toDouble(), highColor, 'HIGH $high', Alignment.topLeft),
              if (low != null) _limit(low!.toDouble(), lowColor, 'LOW $low', Alignment.bottomLeft),
            ]),
            gridData: FlGridData(
              show: true,
              verticalInterval: interval,
              horizontalInterval: yStep,
              getDrawingHorizontalLine: (_) => FlLine(color: Colors.white10, strokeWidth: 1),
              getDrawingVerticalLine: (_) => FlLine(color: Colors.white10, strokeWidth: 1),
            ),
            borderData: FlBorderData(show: true, border: Border.all(color: Colors.white24)),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 34,
                  interval: yStep,
                  getTitlesWidget: (v, meta) => SideTitleWidget(meta: meta, child: Text(v.toStringAsFixed(0), style: style)),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 22,
                  interval: interval,
                  getTitlesWidget: (v, meta) {
                    // skip labels too close to the edges (they would be clipped)
                    if (v - meta.min < interval * 0.35 || meta.max - v < interval * 0.35) {
                      return const SizedBox.shrink();
                    }
                    final t = DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000);
                    return SideTitleWidget(meta: meta, child: Text(fmtTime(t, seconds: interval < 60), style: style));
                  },
                ),
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: spots.isEmpty ? [FlSpot.nullSpot] : spots,
                isCurved: false,
                color: color,
                barWidth: 2.2,
                dotData: const FlDotData(show: false),
                belowBarData: BarAreaData(show: true, color: color.withValues(alpha: 0.12)),
              ),
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text('Date / time (Asia/Bangkok, UTC+7) — $dateLabel', style: style),
      ),
    ]);
  }

  static HorizontalLine _limit(double y, Color c, String text, Alignment a) => HorizontalLine(
        y: y,
        color: c.withValues(alpha: 0.9),
        strokeWidth: 1.5,
        dashArray: const [6, 4],
        label: HorizontalLineLabel(
          show: true,
          alignment: a,
          padding: const EdgeInsets.only(left: 6, bottom: 1, top: 1),
          style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.bold),
          labelResolver: (_) => text,
        ),
      );

  static double _niceY(double raw) {
    for (final s in const [1, 2, 5, 10, 20, 25, 50]) {
      if (s >= raw) return s.toDouble();
    }
    return 100;
  }

  static double _niceInterval(double raw) {
    const steps = [5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600];
    for (final s in steps) {
      if (s >= raw) return s.toDouble();
    }
    return 43200;
  }
}
