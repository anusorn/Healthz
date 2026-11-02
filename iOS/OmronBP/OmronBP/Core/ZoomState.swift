import Foundation

/// Pure zoom model for the report viewer: 25%–400%, step ×1.25, fit-width, reset 100%.
struct ZoomState: Equatable {
    static let minZoom = 0.25, maxZoom = 4.0, step = 1.25
    private(set) var zoom: Double

    init(_ zoom: Double = 1.0) { self.zoom = Self.clamp(zoom) }
    static func clamp(_ z: Double) -> Double { min(maxZoom, max(minZoom, z)) }
    private static func r6(_ z: Double) -> Double { (z * 1_000_000).rounded() / 1_000_000 }

    mutating func zoomIn() { zoom = Self.clamp(Self.r6(zoom * Self.step)) }
    mutating func zoomOut() { zoom = Self.clamp(Self.r6(zoom / Self.step)) }
    mutating func reset() { zoom = 1.0 }
    mutating func fitWidth(content: Double, viewport: Double, margin: Double = 0) {
        guard content > 0 else { return }
        zoom = Self.clamp((viewport - 2 * margin) / content)
    }
    var percent: Int { Int((zoom * 100).rounded()) }
}
