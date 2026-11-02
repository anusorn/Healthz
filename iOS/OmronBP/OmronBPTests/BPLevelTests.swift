import XCTest
#if canImport(BPCore)
@testable import BPCore
#else
@testable import OmronBP
#endif

final class BPLevelTests: XCTestCase {
    func testThresholds() {
        let cases: [(Double?, Double?, BPLevel)] = [
            (85, 70, .low), (110, 55, .low), (110, 70, .normal), (119, 79, .normal),
            (120, 70, .elevated), (110, 80, .elevated), (139, 89, .elevated),
            (140, 70, .high), (110, 90, .high), (nil, nil, .normal)]
        for (s, d, lv) in cases { XCTAssertEqual(BPLevel(systolic: s, diastolic: d), lv, "\(String(describing: s))/\(String(describing: d))") }
    }
    func testColours() {
        XCTAssertEqual(BPLevel.allCases.map(\.hex), ["#3498db", "#2ecc71", "#f39c12", "#e74c3c"])
        XCTAssertEqual(BPLevel.pulseHex, "#95a5a6")
    }
    func testKPaReadingLevel() {
        let r = BPReading(unit: .kPa, systolic: 20, diastolic: 12)   // 150/90 mmHg
        XCTAssertEqual(r.level, .high)
    }
}
