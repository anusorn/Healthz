// Runs in the Xcode test target only (ReadingStore depends on GRDB, linked into the app). Uses an in-memory GRDB DatabaseQueue.
#if !canImport(BPCore)
import XCTest
@testable import OmronBP

final class ReadingStoreTests: XCTestCase {
    private func reading(_ s: Double, day: Int) -> BPReading {
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = day; c.hour = 8
        return BPReading(unit: .mmHg, systolic: s, diastolic: 80, meanArterialPressure: 93,
                         timestamp: Calendar(identifier: .gregorian).date(from: c), pulse: 70)
    }
    func testInsertOrIgnoreDuplicate() throws {
        let store = try ReadingStore()
        XCTAssertTrue(try store.save(reading(120, day: 1)))
        XCTAssertFalse(try store.save(reading(120, day: 1)))
        XCTAssertEqual(try store.recent().count, 1)
    }
    func testRecentOrderLimitAndKPa() throws {
        let store = try ReadingStore()
        for d in 1...12 { try store.save(reading(100 + Double(d), day: d)) }
        let rows = try store.recent()
        XCTAssertEqual(rows.count, 10); XCTAssertEqual(rows.first?.systolic, 112)
        try store.save(BPReading(unit: .kPa, systolic: 16, diastolic: 10.7))
        XCTAssertTrue(try store.recent(20).contains { $0.systolic == 120 })
    }
    func testUnsyncedAndMarkSynced() throws {
        let store = try ReadingStore()
        try store.save(reading(120, day: 2)); try store.save(reading(121, day: 1))
        let u = try store.unsynced()
        XCTAssertEqual(u.map(\.systolic), [121, 120])   // oldest first
        try store.markSynced(u.compactMap(\.id))
        XCTAssertTrue(try store.unsynced().isEmpty)
    }
    func testMeasuredAtIsISOWithFullDate() throws {
        let store = try ReadingStore()
        try store.save(reading(120, day: 2))
        let m = try XCTUnwrap(store.recent().first?.measured_at)
        XCTAssertTrue(m.hasPrefix("2026-11-02T08:00:00"))
    }
}
#endif
