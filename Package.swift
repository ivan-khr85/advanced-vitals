// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AdvancedVitals",
    platforms: [.macOS(.v26)],
    targets: [
        .systemLibrary(name: "Hardware"),
        .executableTarget(name: "AdvancedVitals", dependencies: ["Hardware"]),
        .testTarget(name: "AdvancedVitalsTests", dependencies: ["AdvancedVitals"]),
    ]
)
