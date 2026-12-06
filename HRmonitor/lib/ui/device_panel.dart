import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../bkk_time.dart';
import '../hr_backend.dart';
import '../monitor_controller.dart';
import 'hr_chart.dart';
import 'hrv_section.dart';

/// One monitored device: header (image + name left, auto-fitting BPM right) and its own graph.
class DevicePanel extends StatelessWidget {
  final DeviceState s;
  final int windowSeconds;
  final VoidCallback onRemove;
  const DevicePanel({super.key, required this.s, required this.windowSeconds, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final landscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final connected = s.link == LinkState.connected && s.disconnectedSince == null;
    final bpmText = s.fresh && s.bpm != null ? '${s.bpm}' : '--';
    final statusColor = connected ? const Color(0xFF69F0AE) : (s.disconnectedSince != null ? const Color(0xFFFF6B6B) : const Color(0xFFFFD166));
    final small = TextStyle(color: Colors.grey.shade300, fontSize: 12);
    final alert = s.alertKind;
    final alertColor = alert == 'high' ? HrChart.highColor : (alert == 'low' ? HrChart.lowColor : null);
    final bpmColor = bpmText == '--' ? Colors.grey.shade700 : (alertColor ?? s.color);
    return Card(
      color: alert == 'high' ? const Color(0xFF3A1016) : (alert == 'low' ? const Color(0xFF0F2240) : const Color(0xFF1A1E24)),
      margin: const EdgeInsets.all(6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: alertColor ?? const Color(0xFF333A44), width: alertColor == null ? 1 : 2)),
      child: Padding(
        padding: const EdgeInsets.all(8),
        // The classic layout keeps the full card height; the HRV section sits below it and is
        // reached by scrolling the card (no extra screen).
        child: LayoutBuilder(builder: (context, cons) => SingleChildScrollView(
          child: Column(children: [
            SizedBox(height: max(cons.maxHeight, 380.0), child: Column(children: [
          if (alert != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: alertColor, borderRadius: BorderRadius.circular(6)),
              child: Text(
                '⚠ ${alert == 'high' ? 'HIGH' : 'LOW'} heart rate: ${s.bpm ?? '-'} bpm ${alert == 'high' ? '>' : '<'} '
                '${alert == 'high' ? s.high : s.low}${s.alertSince != null ? '  (since ${fmtTime(s.alertSince!)})' : ''}',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
          Expanded(
            flex: landscape ? 6 : 5,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // left: picture + name
              Expanded(
                flex: 2,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.all(4),
                      child: s.info.image != null
                          ? Image.asset(s.info.image!, fit: BoxFit.contain)
                          : const FittedBox(child: Icon(Icons.favorite, color: Color(0xFFFF5252))),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(s.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  Text(s.remoteId ?? s.info.address ?? '', style: small.copyWith(fontSize: 10, color: Colors.grey)),
                ]),
              ),
              const SizedBox(width: 8),
              // right: BPM + status
              Expanded(
                flex: 3,
                child: Column(children: [
                  Expanded(
                    child: Stack(children: [
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 18),
                          child: FittedBox(
                            fit: BoxFit.contain,
                            child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                              Text(bpmText,
                                  style: TextStyle(fontSize: 120, fontWeight: FontWeight.bold, height: 1.0,
                                      color: bpmColor)),
                              const SizedBox(width: 6),
                              Text('♥ bpm', style: TextStyle(fontSize: 30, color: alertColor ?? s.color)),
                            ]),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        right: 0,
                        child: SizedBox(
                          height: 26,
                          child: TextButton.icon(
                            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
                            onPressed: onRemove,
                            icon: const Icon(Icons.close, size: 15),
                            label: const Text('Remove', style: TextStyle(fontSize: 11)),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  Text(s.status, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: statusColor, fontSize: 12)),
                  Text('Last update: ${s.lastUpdate == null ? '-' : '${fmtTime(s.lastUpdate!)} (UTC+7)'}', style: small),
                  Text('min ${s.minBpm ?? '-'} · max ${s.maxBpm ?? '-'} · avg ${s.avg?.toStringAsFixed(1) ?? '-'} · n ${s.n}',
                      style: small),
                  HrvCompactLine(s: s),
                  Text(s.lastRr.isNotEmpty ? 'RR: ${s.lastRr.map((r) => r.toStringAsFixed(0)).join(', ')} ms' : (s.rrSeen ? 'RR: -' : 'RR intervals: not sent'),
                      style: small.copyWith(color: Colors.grey, fontSize: 11)),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 6),
          Expanded(
            flex: landscape ? 5 : 6,
            child: HrChart(
              samples: s.samples,
              color: s.color,
              windowSeconds: windowSeconds,
              high: s.limitsOn ? s.high : null,
              low: s.limitsOn ? s.low : null,
            ),
          ),
        ])),
            HrvSection(s: s),
          ]),
        )),
      ),
    );
  }
}
