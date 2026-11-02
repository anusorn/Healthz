import Foundation

/// One Blood Pressure Measurement (0x2A35). Values are stored as received; use the mmHg helpers for display/storage.
struct BPReading: Equatable, Hashable {
    enum Unit: String { case mmHg, kPa }

    struct Status: OptionSet, Hashable {
        let rawValue: UInt16
        static let bodyMovement   = Status(rawValue: 0x01)
        static let cuffLoose      = Status(rawValue: 0x02)
        static let irregularPulse = Status(rawValue: 0x04)
        static let badPosition    = Status(rawValue: 0x20)
        var pulseRange: Int { Int((rawValue >> 3) & 0x3) }
    }

    var unit: Unit
    var systolic: Double?
    var diastolic: Double?
    var meanArterialPressure: Double?
    var timestamp: Date?
    var pulse: Double?
    var userID: UInt8?
    var status: Status?

    static let kPaToMmHg = 7.50062

    func mmHg(_ v: Double?) -> Double? {
        guard let v else { return nil }
        return unit == .kPa ? v * Self.kPaToMmHg : v
    }
    var systolicMmHg: Double? { mmHg(systolic) }
    var diastolicMmHg: Double? { mmHg(diastolic) }
    var mapMmHg: Double? { mmHg(meanArterialPressure) }

    /// Thai warning texts, same wording as the Python versions.
    var warnings: [String] {
        guard let s = status else { return [] }
        var w: [String] = []
        if s.contains(.bodyMovement) { w.append("ขยับตัว") }
        if s.contains(.cuffLoose) { w.append("ผ้าพันแขนหลวม") }
        if s.contains(.irregularPulse) { w.append("ชีพจรผิดจังหวะ") }
        if s.contains(.badPosition) { w.append("ตำแหน่งวัดไม่ถูก") }
        return w
    }

    var level: BPLevel { BPLevel(systolic: systolicMmHg, diastolic: diastolicMmHg) }
}
