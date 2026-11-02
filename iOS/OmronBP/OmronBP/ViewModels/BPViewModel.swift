import Combine
import Foundation
import SwiftUI

@MainActor
final class BPViewModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable { case graph = "Graph", data = "Data", report = "Report"; var id: String { rawValue } }

    @Published var latest: BPReading?
    @Published var history: [StoredReading] = []
    @Published var tab: Tab = .graph
    @Published var zoom = ZoomState()
    @Published var lastSaveMessage = ""

    let ble = BLEManager()
    let sheets = SheetsSync()
    private var store: ReadingStore?
    private var bag: AnyCancellable?

    init() {
        store = try? ReadingStore(path: ReadingStore.defaultPath())
        ble.onReading = { [weak self] r in Task { @MainActor in self?.receive(r) } }
        bag = ble.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        reload()
    }

    var status: String { ble.status }
    var isScanning: Bool { ble.isScanning }

    func toggleScan() {
        ble.isScanning ? ble.stop() : ble.start()
        objectWillChange.send()
    }

    func receive(_ r: BPReading) {
        latest = r
        let saved = (try? store?.save(r)) ?? false
        lastSaveMessage = saved == true ? "บันทึกแล้ว" : "มีในฐานข้อมูลแล้ว"
        reload()
        if saved == true, let store { Task { await sheets.sync(store: store) } }
    }

    func reload() { history = (try? store?.recent(10)) ?? [] }
    var chronological: [StoredReading] { history.reversed() }
}
