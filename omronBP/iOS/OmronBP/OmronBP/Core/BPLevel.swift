import Foundation

/// Same thresholds as bp_level() in the Python versions.
enum BPLevel: Int, CaseIterable, Comparable {
    case low = 0, normal, elevated, high

    init(systolic: Double?, diastolic: Double?) {
        let s = systolic ?? 0, d = diastolic ?? 0
        if s >= 140 || d >= 90 { self = .high }
        else if s >= 120 || d >= 80 { self = .elevated }
        else if (s > 0 && s < 90) || (d > 0 && d < 60) { self = .low }
        else { self = .normal }
    }

    var thaiName: String {
        switch self {
        case .low: return "ต่ำ"
        case .normal: return "ปกติ"
        case .elevated: return "ค่อนข้างสูง"
        case .high: return "สูง"
        }
    }
    /// Hex colours shared with the Python charts.
    var hex: String {
        switch self {
        case .low: return "#3498db"
        case .normal: return "#2ecc71"
        case .elevated: return "#f39c12"
        case .high: return "#e74c3c"
        }
    }
    static let pulseHex = "#95a5a6"
    static func < (a: BPLevel, b: BPLevel) -> Bool { a.rawValue < b.rawValue }
}
