// NATIVE UI REQUIREMENT: system List with sections per day (inset grouped on iOS), Dynamic Type.
import SwiftUI

struct HistoryListView: View {
    let readings: [StoredReading]   // newest first

    var body: some View {
        List {
            ForEach(DayLayout.group(readings, date: \.date), id: \.day) { g in
                Section(BPDate.dayLabel(g.items[0].date)) {
                    ForEach(g.items) { r in
                        HStack {
                            Circle().fill(r.level.color).frame(width: 10, height: 10)
                            VStack(alignment: .leading) {
                                Text("\(n(r.systolic))/\(n(r.diastolic)) mmHg · HR \(n(r.pulse))").font(.body)
                                Text(BPDate.display(r.date)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if (r.status ?? 0) != 0 { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .modifier(SectionSpacing())
        #endif
        .overlay { if readings.isEmpty { Text("ยังไม่มีข้อมูล").foregroundStyle(.secondary) } }
    }

    private func n(_ v: Double?) -> String { v.map { String(format: "%g", $0) } ?? "-" }
}

#if os(iOS)
private struct SectionSpacing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) { content.listSectionSpacing(16) } else { content }
    }
}
#endif
