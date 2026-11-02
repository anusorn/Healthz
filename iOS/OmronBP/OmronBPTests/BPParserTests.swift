import XCTest
#if canImport(BPCore)
@testable import BPCore
#else
@testable import OmronBP
#endif

final class BPParserTests: XCTestCase {
    private func sf(_ m: Int, _ e: Int = 0) -> UInt16 { UInt16((e & 0xF) << 12) | (UInt16(truncatingIfNeeded: m) & 0x0FFF) }
    private func packet(_ flags: UInt8, _ s: UInt16, _ d: UInt16, _ m: UInt16, rest: [UInt8] = []) -> Data {
        Data([flags, UInt8(s & 0xFF), UInt8(s >> 8), UInt8(d & 0xFF), UInt8(d >> 8), UInt8(m & 0xFF), UInt8(m >> 8)] + rest)
    }

    func testSfloatNaNCodes() {
        for c: UInt16 in [0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801] { XCTAssertNil(BPParser.sfloat(c)) }
    }
    func testSfloatValues() {
        XCTAssertEqual(BPParser.sfloat(sf(120)), 120)
        XCTAssertEqual(BPParser.sfloat(0x0FFF), -1)
        XCTAssertEqual(BPParser.sfloat(sf(160, -1))!, 16.0, accuracy: 1e-9)
        XCTAssertEqual(BPParser.sfloat(sf(12, 1)), 120)
    }
    func testFullPacket() {
        // flags 0x1E: timestamp + pulse + user + status (same as test_parser.py)
        let rest: [UInt8] = [0xEA, 0x07, 11, 1, 21, 5, 30, 72, 0, 1, 0x04, 0x00]
        let r = BPParser.parse(packet(0x1E, sf(120), sf(80), sf(93), rest: rest))!
        XCTAssertEqual(r.unit, .mmHg)
        XCTAssertEqual(r.systolic, 120); XCTAssertEqual(r.diastolic, 80); XCTAssertEqual(r.meanArterialPressure, 93)
        XCTAssertEqual(r.pulse, 72); XCTAssertEqual(r.userID, 1)
        XCTAssertTrue(r.status!.contains(.irregularPulse))
        XCTAssertEqual(r.warnings, ["ชีพจรผิดจังหวะ"])
        let c = BPParser.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: r.timestamp!)
        XCTAssertEqual([c.year, c.month, c.day, c.hour, c.minute, c.second], [2026, 11, 1, 21, 5, 30])
    }
    func testMinimalKPa() {
        let r = BPParser.parse(packet(0x01, 0xF000 | 160, 0xF000 | 107, 0x07FF))!
        XCTAssertEqual(r.unit, .kPa)
        XCTAssertEqual(r.systolic!, 16.0, accuracy: 1e-9)
        XCTAssertEqual(r.systolicMmHg!, 120.0, accuracy: 0.1)
        XCTAssertNil(r.meanArterialPressure); XCTAssertNil(r.pulse); XCTAssertNil(r.timestamp)
    }
    func testPulseOnly() {
        XCTAssertEqual(BPParser.parse(packet(0x04, sf(135), sf(88), sf(103), rest: [65, 0]))?.pulse, 65)
    }
    func testAllFlagCombinations() {
        for f in 0..<32 {
            let data = BPParser.encode(systolic: 120, diastolic: 80, map: 93,
                                       date: f & 2 != 0 ? DateComponents(year: 2026, month: 11, day: 1, hour: 8, minute: 0, second: 0) : nil,
                                       pulse: f & 4 != 0 ? 72 : nil, userID: f & 8 != 0 ? 2 : nil, status: f & 16 != 0 ? 5 : nil)
            var d = [UInt8](data); if f & 1 != 0 { d[0] |= 1 }
            let r = BPParser.parse(Data(d))!
            XCTAssertEqual(r.unit, f & 1 != 0 ? .kPa : .mmHg)
            XCTAssertEqual(r.timestamp != nil, f & 2 != 0)
            XCTAssertEqual(r.pulse, f & 4 != 0 ? 72 : nil)
            XCTAssertEqual(r.userID, f & 8 != 0 ? 2 : nil)
            XCTAssertEqual(r.status?.rawValue, f & 16 != 0 ? 5 : nil)
        }
    }
    func testStatusBits() {
        let s = BPReading.Status(rawValue: 0x01 | 0x02 | 0x10 | 0x20)
        XCTAssertTrue(s.contains(.bodyMovement)); XCTAssertTrue(s.contains(.cuffLoose))
        XCTAssertTrue(s.contains(.badPosition)); XCTAssertFalse(s.contains(.irregularPulse))
        XCTAssertEqual(s.pulseRange, 2)
    }
    func testInvalidTimestampIsNil() {
        let r = BPParser.parse(packet(0x02, sf(1), sf(1), sf(1), rest: [0, 0, 0, 0, 0, 0, 0]))!
        XCTAssertNil(r.timestamp)
        let feb = BPParser.parse(packet(0x02, sf(1), sf(1), sf(1), rest: [0xEA, 0x07, 2, 31, 0, 0, 0]))!
        XCTAssertNil(feb.timestamp)
    }
    func testTruncatedPacketReturnsNil() {
        XCTAssertNil(BPParser.parse(Data([0x00, 1, 2])))
        XCTAssertNil(BPParser.parse(packet(0x04, sf(1), sf(1), sf(1))))
    }
}
