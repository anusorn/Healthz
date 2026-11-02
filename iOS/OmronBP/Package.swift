// swift-tools-version:5.9
// Parser-only package so the platform-independent core (BPParser, BPReading, BPLevel)
// can be built and tested with `swift test` on Linux/CI. The full app is OmronBP.xcodeproj.
import PackageDescription

let package = Package(
    name: "BPCore",
    targets: [
        .target(name: "BPCore", path: "OmronBP/Core"),
        .testTarget(name: "BPCoreTests", dependencies: ["BPCore"], path: "OmronBPTests",
                    sources: ["BPParserTests.swift", "BPLevelTests.swift", "CoreFeatureTests.swift"])
    ]
)
