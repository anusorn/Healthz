import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt64(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

extension BPLevel {
    var color: Color { Color(hex: hex) }
    static var pulseColor: Color { Color(hex: pulseHex) }
}
