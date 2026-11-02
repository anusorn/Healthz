import XCTest
#if canImport(BPCore)
@testable import BPCore
#else
@testable import OmronBP
#endif

final class CoreFeatureTests: XCTestCase {
    override func setUp() { BPDate.timeZone = TimeZone(secondsFromGMT: 7 * 3600)! }

    func testStoreISOWithOffsetAndFullDate() {
        let d = BPDate.parse("2026-11-02 22:51:00")!
        XCTAssertEqual(BPDate.store(d), "2026-11-02T22:51:00+07:00")
        XCTAssertEqual(BPDate.display(d), "02/11/2026 22:51")
        XCTAssertEqual(BPDate.chartLabel(d), "02/11/26\n22:51")
        XCTAssertEqual(BPDate.sheets(d), "02/11/2026 22:51:00")
        XCTAssertTrue(BPDate.display(d).contains("2026"))
    }
    func testLegacyAndISORoundTrip() {
        let a = BPDate.parse("2026-11-02T22:51:00+07:00"), b = BPDate.parse("2026-11-02 22:51:00")
        XCTAssertNotNil(a); XCTAssertEqual(a, b)
        XCTAssertEqual(BPDate.parse(BPDate.store(a!)), a)
        XCTAssertNil(BPDate.parse("garbage")); XCTAssertNil(BPDate.parse(nil))
    }
    func testDayGap() {
        for days in [[1], [2, 1, 3], [4, 4]] {
            let r = DayLayout.compute(days)
            XCTAssertEqual(r.centers.count, days.reduce(0, +))
            for (a, b) in zip(r.blocks, r.blocks.dropFirst()) { XCTAssertEqual(b.lowerBound - a.upperBound, DayLayout.dayGap, accuracy: 1e-9) }
            var i = 0
            for n in days {
                let cs = Array(r.centers[i..<i + n]); i += n
                for (p, q) in zip(cs, cs.dropFirst()) { XCTAssertEqual(q - p, DayLayout.cluster, accuracy: 1e-9) }
            }
        }
    }
    func testGroupByDay() {
        let ds = ["2026-11-01 08:00:00", "2026-11-01T20:00:00+07:00", "2026-11-02T08:00:00+07:00"].compactMap(BPDate.parse)
        XCTAssertEqual(DayLayout.group(ds, date: { $0 }).map(\.items.count), [2, 1])
    }
    func testZoom() {
        var z = ZoomState()
        z.zoomIn(); XCTAssertEqual(z.zoom, 1.25); z.zoomOut(); XCTAssertEqual(z.zoom, 1.0)
        for _ in 0..<30 { z.zoomIn() }; XCTAssertEqual(z.zoom, 4.0)
        for _ in 0..<60 { z.zoomOut() }; XCTAssertEqual(z.zoom, 0.25); XCTAssertEqual(z.percent, 25)
        z.fitWidth(content: 1169, viewport: 1000, margin: 10); XCTAssertEqual(z.zoom, 980.0 / 1169.0, accuracy: 1e-9)
        z.reset(); XCTAssertEqual(z.zoom, 1); XCTAssertEqual(ZoomState(10).zoom, 4)
    }
    func testSheetsDuplicateRuleAndRow() {
        XCTAssertEqual(SheetsConfig.pickOldest([.init(id: "b", createdTime: "2026-02-01T00:00:00Z"),
                                                .init(id: "a", createdTime: "2025-01-01T00:00:00Z")]), "a")
        XCTAssertNil(SheetsConfig.pickOldest([]))
        XCTAssertTrue(SheetsConfig.driveQuery().contains("name = 'Omron HEM-7600T BP Readings'"))
        let r = BPReading(unit: .mmHg, systolic: 120, diastolic: 80, meanArterialPressure: 93, pulse: 72, userID: 1, status: .init(rawValue: 5))
        let row = SheetsConfig.row(measuredAt: BPDate.parse("2026-11-02 22:51:00"), receivedAt: BPDate.parse("2026-11-02 22:51:05")!, reading: r)
        XCTAssertEqual(row, ["02/11/2026 22:51:00", "02/11/2026 22:51:05", "120", "80", "93", "72", "mmHg", "1", "5", "ขยับตัว, ชีพจรผิดจังหวะ"])
        XCTAssertEqual(row.count, SheetsConfig.header.count)
    }
}
