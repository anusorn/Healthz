import 'package:flutter/material.dart';

import '../bkk_time.dart';
import '../hrv.dart';
import '../hrv_hourly.dart';
import '../monitor_controller.dart';

const _green = Color(0xFF69F0AE);
const _orange = Color(0xFFFFB74D);
const _red = Color(0xFFFF6B6B);
const _slate = Color(0xFF78909C);
const _grey = Color(0xFF555B66);

Color statusColor(HrvHourStatus s) => switch (s) {
      HrvHourStatus.balanced => _green,
      HrvHourStatus.unbalanced => _orange,
      HrvHourStatus.low => _red,
      HrvHourStatus.buildingBaseline => _slate,
      HrvHourStatus.insufficient => _grey,
    };

String _hm(DateTime t) => fmtTime(t, seconds: false);
String _f1(double v) => v.toStringAsFixed(1);

String windowLabel(HrvTracker t, double sec) {
  if (t.windowSeconds == hrvWindowSeconds) return '${_f1(sec / 60)}/5 นาที';
  return '${sec.toStringAsFixed(0)}/${t.windowSeconds} วินาที (DEMO เร่ง)';
}

/// One-line HRV readout shown in the card header area.
class HrvCompactLine extends StatelessWidget {
  final DeviceState s;
  const HrvCompactLine({super.key, required this.s});

  @override
  Widget build(BuildContext context) {
    final t = s.hrv;
    final r = t.last;
    String text;
    Color c = Colors.grey;
    if (r != null) {
      text = 'HRV ${t.windowSeconds == hrvWindowSeconds ? '5 นาที' : 'DEMO'}: RMSSD ${_f1(r.rmssd)} · SDNN ${_f1(r.sdnn)} ms';
      c = r.source == HrvSource.watch ? _green : _orange;
    } else if (t.activeSource != null) {
      text = 'HRV: กำลังเก็บข้อมูล ${windowLabel(t, t.progressSeconds(DateTime.now()))}';
    } else {
      text = 'HRV: ไม่มีข้อมูล RR/PPG';
    }
    return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontSize: 11));
  }
}

/// Full HRV block under the heart-rate graph: 5-minute RMSSD/SDNN + hourly status strip.
class HrvSection extends StatelessWidget {
  final DeviceState s;
  const HrvSection({super.key, required this.s});

  Widget _chip(String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12), border: Border.all(color: c)),
        child: Text(text, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
      );

  Widget _tile(String label, double? v) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFF232830), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Text(v == null ? '--' : _f1(v),
                  style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: v == null ? Colors.grey.shade700 : Colors.white)),
              const SizedBox(width: 4),
              Text('ms', style: TextStyle(color: Colors.grey.shade500, fontSize: 14)),
            ]),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = s.hrv;
    final now = DateTime.now();
    final r = t.last;
    final small = TextStyle(color: Colors.grey.shade300, fontSize: 12, height: 1.5);
    final src = r?.source ?? t.activeSource;
    final prog = t.progressSeconds(now);
    final collecting = r == null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(t.windowSeconds == hrvWindowSeconds ? 'HRV (หน้าต่าง 5 นาที)' : 'HRV (DEMO: หน้าต่างเร่ง ${t.windowSeconds} วินาที)',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          const Spacer(),
          if (src != null) _chip(src.label, src == HrvSource.watch ? _green : _orange) else _chip('ไม่มีข้อมูล RR/PPG', _grey),
        ]),
        const SizedBox(height: 8),
        Row(children: [_tile('RMSSD', r?.rmssd), const SizedBox(width: 8), _tile('SDNN', r?.sdnn)]),
        const SizedBox(height: 8),
        if (collecting) ...[
          if (src == null)
            Text(
                t.hasAnyData
                    ? 'ไม่มี RR ใน ${t.windowSeconds == hrvWindowSeconds ? '5 นาที' : '${t.windowSeconds} วินาที'}ล่าสุด'
                    : 'ไม่มีข้อมูล RR/PPG — อุปกรณ์ยังไม่ส่งค่า RR และแอปยังไม่ได้รับสัญญาณ PPG ดิบ (ไม่ประมาณ HRV จาก BPM)',
                style: small)
          else ...[
            Text('⏳ กำลังเก็บข้อมูล ${windowLabel(t, prog)}', style: small.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: prog / t.windowSeconds, minHeight: 8, borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 4),
            Text('เก็บ RR แล้ว ${t.collected} ช่วง · ได้ค่าแรกประมาณ ${t.nextCalculation == null ? '-' : _hm(t.nextCalculation!)}', style: small),
          ],
          if (t.lastAttemptFailed)
            Text('รอบล่าสุดข้อมูลไม่พอ (ต้องมี RR ที่ใช้ได้ ≥ ${t.minIntervals} ช่วง)', style: small.copyWith(color: _orange)),
        ] else ...[
          Text('คำนวณล่าสุด: ${_hm(r.calculatedAt)} (ช่วง ${_hm(r.windowStart)}–${_hm(r.windowEnd)})', style: small),
          Text('จำนวน RR ที่ใช้: ${r.count} ช่วง · ตัดสัญญาณรบกวน ${r.artifacts}', style: small),
          Text('คำนวณครั้งถัดไป: ${t.nextCalculation == null ? '-' : _hm(t.nextCalculation!)}', style: small),
          const SizedBox(height: 4),
          Text('ข้อมูลรอบถัดไป ${windowLabel(t, prog)}', style: small.copyWith(color: Colors.grey)),
          LinearProgressIndicator(value: prog / t.windowSeconds, minHeight: 8, borderRadius: BorderRadius.circular(4)),
          if (t.lastAttemptFailed)
            Text('รอบล่าสุดข้อมูลไม่พอ จึงแสดงค่าจากรอบก่อนหน้า', style: small.copyWith(color: _orange)),
        ],
        const Divider(height: 22),
        HourlyHrvBlock(s: s),
      ]),
    );
  }
}

/// Latest hourly status + strip of the last hours.
class HourlyHrvBlock extends StatelessWidget {
  final DeviceState s;
  const HourlyHrvBlock({super.key, required this.s});

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(color: Colors.grey.shade300, fontSize: 12, height: 1.5);
    final rows = s.hourly;
    final latest = rows.isEmpty ? null : rows.last;
    final maxV = rows.fold<double>(1, (a, r) => (r.rmssdMean ?? 0) > a ? r.rmssdMean! : a);
    String statusText(HourlyRow l) => l.status == HrvHourStatus.buildingBaseline
        ? 'กำลังสร้าง baseline ${(l.baselineHours + 1).clamp(0, baselineMinHours)}/$baselineMinHours ชม.'
        : (l.status == HrvHourStatus.insufficient
            ? 'ข้อมูลไม่พอ (${l.windowCount}/$hourlyMinWindows หน้าต่าง)'
            : l.status.thai);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('สรุป HRV รายชั่วโมง', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        const Spacer(),
        if (latest != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
                color: statusColor(latest.status).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: statusColor(latest.status))),
            child: Text(statusText(latest),
                style: TextStyle(color: statusColor(latest.status), fontSize: 12, fontWeight: FontWeight.w600)),
          ),
      ]),
      const SizedBox(height: 6),
      if (latest == null)
        Text('ยังไม่มีสรุปรายชั่วโมง (ต้องมีอย่างน้อย $hourlyMinWindows หน้าต่าง 5 นาทีในหนึ่งชั่วโมง)', style: small)
      else ...[
        Text(
            'ชั่วโมง ${_hm(latest.hourStart)}–${_hm(latest.hourStart.add(const Duration(hours: 1)))} · '
            'RMSSD เฉลี่ย ${latest.rmssdMean == null ? '--' : _f1(latest.rmssdMean!)} · '
            'SDNN เฉลี่ย ${latest.sdnnMean == null ? '--' : _f1(latest.sdnnMean!)} ms · ${latest.windowCount} หน้าต่าง',
            style: small),
        const SizedBox(height: 6),
        SizedBox(
          height: 44,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final r in rows)
              Expanded(
                child: Tooltip(
                  message: '${_hm(r.hourStart)} ${r.status.thai}${r.rmssdMean == null ? '' : ' · RMSSD ${_f1(r.rmssdMean!)}'}',
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    height: 8 + 36 * ((r.rmssdMean ?? 0) / maxV).clamp(0, 1),
                    decoration: BoxDecoration(color: statusColor(r.status), borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              ),
          ]),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(_hm(rows.first.hourStart), style: small.copyWith(fontSize: 10, color: Colors.grey)),
          Text('${rows.length} ชม. ล่าสุด', style: small.copyWith(fontSize: 10, color: Colors.grey)),
          Text(_hm(latest.hourStart), style: small.copyWith(fontSize: 10, color: Colors.grey)),
        ]),
        const SizedBox(height: 4),
        Wrap(spacing: 10, children: [
          for (final st in [HrvHourStatus.balanced, HrvHourStatus.unbalanced, HrvHourStatus.low, HrvHourStatus.buildingBaseline, HrvHourStatus.insufficient])
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 8, height: 8, color: statusColor(st)),
              const SizedBox(width: 3),
              Text(st == HrvHourStatus.buildingBaseline ? 'สร้าง baseline' : st.thai, style: small.copyWith(fontSize: 10)),
            ]),
        ]),
      ],
      const SizedBox(height: 6),
      Text('จัดสถานะจาก RMSSD เทียบ baseline ส่วนตัว 21 วัน (SDNN แสดงเป็นข้อมูลประกอบ) '
          'ค่านี้เป็นดัชนีสุขภาพเบื้องต้น ไม่ใช่การวินิจฉัยทางการแพทย์',
          style: small.copyWith(fontSize: 10, color: Colors.grey)),
    ]);
  }
}
