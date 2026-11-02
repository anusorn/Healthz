// NATIVE UI REQUIREMENT: Swift Charts, semantic colours for text/grid, dark mode aware.
import Charts
import SwiftUI

/// Grouped bars per reading (SY, DI lighter, HR grey) with value annotations, SY/DI/HR labels,
/// level colours, legend, dashed 120/80 rules and a DayLayout.dayGap gap between days.
struct BPChartView: View {
    let readings: [StoredReading]   // chronological

    private struct Bar: Identifiable {
        let id = UUID(); let x: Double; let value: Double; let kind: String; let color: Color; let opacity: Double
    }

    private var groups: [(day: String, items: [StoredReading])] { DayLayout.group(readings, date: \.date) }
    private var layout: DayLayout.Result { DayLayout.compute(groups.map(\.items.count)) }
    private var flat: [StoredReading] { groups.flatMap(\.items) }

    private var bars: [Bar] {
        let bw = 0.27
        return zip(layout.centers, flat).flatMap { (xc, r) -> [Bar] in
            let c = r.level.color
            var out: [Bar] = []
            if let s = r.systolic { out.append(Bar(x: xc - bw, value: s, kind: "SY", color: c, opacity: 1)) }
            if let d = r.diastolic { out.append(Bar(x: xc, value: d, kind: "DI", color: c, opacity: 0.55)) }
            if let p = r.pulse { out.append(Bar(x: xc + bw, value: p, kind: "HR", color: BPLevel.pulseColor, opacity: 1)) }
            return out
        }
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text("ความดันโลหิต Omron HEM-7600T").font(.headline)
            if readings.isEmpty {
                ContentUnavailableLabel()
            } else {
                Chart {
                    ForEach(Array(layout.blocks.enumerated()), id: \.offset) { i, b in
                        if i % 2 == 0 {
                            RectangleMark(xStart: .value("x0", b.lowerBound), xEnd: .value("x1", b.upperBound))
                                .foregroundStyle(Color.primary.opacity(0.04))
                        }
                    }
                    ForEach(bars) { b in
                        BarMark(x: .value("x", b.x), y: .value("mmHg", b.value), width: .ratio(0.25))
                            .foregroundStyle(b.color.opacity(b.opacity))
                            .annotation(position: .top) { Text("\(Int(b.value.rounded()))").font(.caption2.bold()) }
                            .annotation(position: .bottom) { Text(b.kind).font(.caption2).foregroundStyle(.secondary) }
                    }
                    RuleMark(y: .value("120", 120)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(.orange)
                    RuleMark(y: .value("80", 80)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(.blue)
                }
                .chartYScale(domain: 0...210)
                .chartXAxis {
                    AxisMarks(values: layout.centers) { v in
                        AxisValueLabel {
                            if let x = v.as(Double.self), let i = layout.centers.firstIndex(of: x) {
                                Text(BPDate.chartLabel(flat[i].date)).font(.caption2).multilineTextAlignment(.center)
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        ForEach(Array(zip(groups, layout.blocks).enumerated()), id: \.offset) { _, pair in
                            if let x0 = proxy.position(forX: pair.1.lowerBound), let x1 = proxy.position(forX: pair.1.upperBound) {
                                Text(BPDate.dayLabel(pair.0.items[0].date)).font(.caption.bold())
                                    .position(x: (x0 + x1) / 2, y: geo.size.height - 4)
                            }
                        }
                    }
                }
                legend
            }
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                ForEach(BPLevel.allCases, id: \.self) { lv in LegendItem(color: lv.color, text: lv.thaiName) }
                LegendItem(color: BPLevel.pulseColor, text: "ชีพจร (HR)")
            }
            Text("ต่ำ <90/60 · ปกติ <120/80 · ค่อนข้างสูง 120-139/80-89 · สูง ≥140/90 · SY=ตัวบน DI=ตัวล่าง(จาง) HR=ชีพจร")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private struct LegendItem: View {
    let color: Color; let text: String
    var body: some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10); Text(text).font(.caption) }
    }
}

private struct ContentUnavailableLabel: View {
    var body: some View {
        Label("ยังไม่มีข้อมูล", systemImage: "heart.text.square").foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
