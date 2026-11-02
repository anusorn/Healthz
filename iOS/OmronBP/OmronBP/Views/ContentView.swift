// NATIVE UI REQUIREMENT: system SwiftUI components only, SF Symbols, Dynamic Type, semantic colours,
// dark mode. NavigationSplitView (sidebar) on macOS/iPad, NavigationStack on iPhone.
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: BPViewModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        #if os(macOS)
        split
        #else
        if sizeClass == .regular { split } else { stack }
        #endif
    }

    private var split: some View {
        NavigationSplitView {
            List(selection: Binding<BPViewModel.Tab?>(get: { model.tab }, set: { model.tab = $0 ?? .graph })) {
                Section { ReadingCard() }
                Section("มุมมอง") {
                    Label("กราฟ", systemImage: "chart.bar.xaxis").tag(BPViewModel.Tab.graph)
                    Label("ประวัติ", systemImage: "list.bullet").tag(BPViewModel.Tab.data)
                    Label("รายงาน", systemImage: "doc.richtext").tag(BPViewModel.Tab.report)
                }
            }
            .navigationTitle("Omron BP")
            .toolbar { scanButton }
        } detail: {
            detail.navigationTitle("HEM-7600T")
        }
    }

    private var stack: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ReadingCard().padding(.horizontal)
                Picker("มุมมอง", selection: $model.tab) {
                    ForEach(BPViewModel.Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).padding(.horizontal)
                detail
            }
            .navigationTitle("Omron BP")
            .toolbar { scanButton }
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.tab {
        case .graph: BPChartView(readings: model.chronological).padding()
        case .data: HistoryListView(readings: model.history)
        case .report: ReportView()
        }
    }

    private var scanButton: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { model.toggleScan() } label: {
                Label(model.isScanning ? "Stop" : "Scan",
                      systemImage: model.isScanning ? "stop.circle" : "antenna.radiowaves.left.and.right")
            }
        }
    }
}
