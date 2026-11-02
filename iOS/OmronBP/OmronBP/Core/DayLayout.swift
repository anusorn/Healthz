import Foundation

/// Day grouping for the chart: readings of one day are contiguous, days are separated by `dayGap`.
enum DayLayout {
    static let cluster: Double = 1.0
    static let dayGap: Double = 1.0

    struct Result: Equatable {
        var centers: [Double]
        var blocks: [ClosedRange<Double>]
    }

    static func compute(_ days: [Int]) -> Result {
        var centers: [Double] = [], blocks: [ClosedRange<Double>] = []
        var x = 0.0
        for (k, n) in days.enumerated() {
            if k > 0 { x += dayGap }
            let start = x
            for _ in 0..<n { centers.append(x + cluster / 2); x += cluster }
            blocks.append(start...x)
        }
        return Result(centers: centers, blocks: blocks)
    }

    /// Group chronologically sorted items by calendar day.
    static func group<T>(_ items: [T], date: (T) -> Date) -> [(day: String, items: [T])] {
        var out: [(day: String, items: [T])] = []
        for it in items {
            let k = BPDate.dayKey(date(it))
            if let last = out.last, last.day == k { out[out.count - 1].items.append(it) }
            else { out.append((k, [it])) }
        }
        return out
    }
}
