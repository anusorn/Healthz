// NATIVE UI REQUIREMENT: system fonts (Dynamic Type), semantic colours, SF Symbols.
import SwiftUI

struct ReadingCard: View {
    @EnvironmentObject var model: BPViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(model.status, systemImage: model.isScanning ? "dot.radiowaves.left.and.right" : "pause.circle")
                .font(.subheadline).foregroundStyle(.secondary)
            if let r = model.latest {
                Text("\(fmt(r.systolicMmHg))/\(fmt(r.diastolicMmHg))")
                    .font(.system(.largeTitle, design: .rounded).bold())
                    .foregroundStyle(r.level.color)
                    .accessibilityLabel("ความดัน \(fmt(r.systolicMmHg)) ต่อ \(fmt(r.diastolicMmHg))")
                Text("mmHg · HR \(fmt(r.pulse)) · \(r.level.thaiName)").font(.body)
                if let t = r.timestamp { Text(BPDate.display(t)).font(.caption).foregroundStyle(.secondary) }
                if !r.warnings.isEmpty {
                    Label(r.warnings.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                }
                Text(model.lastSaveMessage).font(.caption2).foregroundStyle(.tertiary)
            } else {
                Text("---/---").font(.system(.largeTitle, design: .rounded).bold()).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fmt(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "-" }
}
