import Foundation

/// Full date + time everywhere. Stored as ISO 8601 with local offset (2026-11-02T22:51:00+07:00);
/// legacy rows 'YYYY-MM-DD HH:MM:SS' are still readable (treated as local time).
enum BPDate {
    static var timeZone: TimeZone = .current

    private static func fmt(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = pattern
        return f
    }

    static func store(_ d: Date) -> String { fmt("yyyy-MM-dd'T'HH:mm:ssxxx").string(from: d) }

    static func parse(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        for p in ["yyyy-MM-dd'T'HH:mm:ssxxx", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss"] {
            if let d = fmt(p).date(from: s) { return d }
        }
        return nil
    }

    /// History lists/tables: dd/MM/yyyy HH:mm
    static func display(_ d: Date) -> String { fmt("dd/MM/yyyy HH:mm").string(from: d) }
    /// Chart x labels: dd/MM/yy on line 1, HH:mm on line 2
    static func chartLabel(_ d: Date) -> String { fmt("dd/MM/yy'\n'HH:mm").string(from: d) }
    static func dayLabel(_ d: Date) -> String { fmt("dd/MM/yy").string(from: d) }
    static func dayKey(_ d: Date) -> String { fmt("yyyy-MM-dd").string(from: d) }
    /// Google Sheets USER_ENTERED date-time
    static func sheets(_ d: Date) -> String { fmt("dd/MM/yyyy HH:mm:ss").string(from: d) }
}
