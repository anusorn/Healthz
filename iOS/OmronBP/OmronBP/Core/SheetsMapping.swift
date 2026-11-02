import Foundation

/// Fixed Google Sheet shared by every platform (find-or-create by name, oldest createdTime wins).
enum SheetsConfig {
    static let sheetName = "Omron HEM-7600T BP Readings"
    static let tab = "readings"
    static let header = ["วันที่และเวลาที่วัด", "received_at", "systolic", "diastolic", "map", "pulse",
                         "unit", "user_id", "status", "status_text"]

    struct DriveFile: Equatable { var id: String; var createdTime: String }
    /// Deterministic duplicate rule: oldest createdTime, then id.
    static func pickOldest(_ files: [DriveFile]) -> String? {
        files.sorted { ($0.createdTime, $0.id) < ($1.createdTime, $1.id) }.first?.id
    }

    static func driveQuery() -> String {
        "name = '\(sheetName)' and mimeType = 'application/vnd.google-apps.spreadsheet' and trashed = false"
    }

    /// One flat row per measurement (never blank rows).
    static func row(measuredAt: Date?, receivedAt: Date, reading r: BPReading) -> [String] {
        func n(_ v: Double?) -> String { v.map { String(format: "%g", ($0 * 10).rounded() / 10) } ?? "" }
        return [BPDate.sheets(measuredAt ?? receivedAt), BPDate.sheets(receivedAt),
                n(r.systolicMmHg), n(r.diastolicMmHg), n(r.mapMmHg), n(r.pulse), "mmHg",
                r.userID.map(String.init) ?? "", r.status.map { String($0.rawValue) } ?? "",
                r.warnings.joined(separator: ", ")]
    }
}
