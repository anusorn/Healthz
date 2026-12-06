import Foundation

/// Pure parser for the Bluetooth Blood Pressure Measurement characteristic (0x2A35).
enum BPParser {
    /// IEEE-11073 16-bit SFLOAT. Returns nil for NaN / NRes / ±INF / reserved.
    static func sfloat(_ raw: UInt16) -> Double? {
        var m = Int(raw & 0x0FFF)
        var e = Int(raw >> 12)
        if [0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801].contains(m) { return nil }
        if m >= 0x0800 { m -= 0x1000 }
        if e >= 0x8 { e -= 0x10 }
        return Double(m) * pow(10.0, Double(e))
    }

    static func parse(_ data: Data) -> BPReading? {
        let b = [UInt8](data)
        guard b.count >= 7 else { return nil }
        func u16(_ i: Int) -> UInt16? { i + 1 < b.count ? UInt16(b[i]) | UInt16(b[i + 1]) << 8 : nil }
        let f = b[0]
        var i = 1
        var r = BPReading(unit: f & 0x01 != 0 ? .kPa : .mmHg,
                          systolic: sfloat(u16(1)!), diastolic: sfloat(u16(3)!),
                          meanArterialPressure: sfloat(u16(5)!))
        i = 7
        if f & 0x02 != 0 {
            guard i + 7 <= b.count, let y = u16(i) else { return nil }
            var c = DateComponents()
            c.year = Int(y); c.month = Int(b[i + 2]); c.day = Int(b[i + 3])
            c.hour = Int(b[i + 4]); c.minute = Int(b[i + 5]); c.second = Int(b[i + 6])
            r.timestamp = validDate(c)
            i += 7
        }
        if f & 0x04 != 0 {
            guard let p = u16(i) else { return nil }
            r.pulse = sfloat(p); i += 2
        }
        if f & 0x08 != 0 {
            guard i < b.count else { return nil }
            r.userID = b[i]; i += 1
        }
        if f & 0x10 != 0 {
            guard let s = u16(i) else { return nil }
            r.status = BPReading.Status(rawValue: s); i += 2
        }
        return r
    }

    static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c
    }()

    private static func validDate(_ c: DateComponents) -> Date? {
        guard let y = c.year, y > 0, let mo = c.month, (1...12).contains(mo),
              let d = c.day, (1...31).contains(d), let h = c.hour, (0...23).contains(h),
              let mi = c.minute, (0...59).contains(mi), let s = c.second, (0...59).contains(s),
              let date = calendar.date(from: c) else { return nil }
        // reject rolled-over dates such as 31 Feb
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == y && back.month == mo && back.day == d ? date : nil
    }

    /// Encode a reading (used by tests and the emulators): flags 0x1E style packet, mmHg, exponent 0.
    static func encode(systolic: Int, diastolic: Int, map: Int, date: DateComponents?, pulse: Int?,
                       userID: UInt8?, status: UInt16?) -> Data {
        var f: UInt8 = 0
        var out: [UInt8] = []
        func put16(_ v: UInt16) { out.append(UInt8(v & 0xFF)); out.append(UInt8(v >> 8)) }
        func sf(_ v: Int) -> UInt16 { UInt16(truncatingIfNeeded: v) & 0x0FFF }
        put16(sf(systolic)); put16(sf(diastolic)); put16(sf(map))
        if let c = date {
            f |= 0x02; put16(UInt16(c.year ?? 0))
            out += [c.month, c.day, c.hour, c.minute, c.second].map { UInt8($0 ?? 0) }
        }
        if let p = pulse { f |= 0x04; put16(sf(p)) }
        if let u = userID { f |= 0x08; out.append(u) }
        if let s = status { f |= 0x10; put16(s) }
        return Data([f] + out)
    }
}
