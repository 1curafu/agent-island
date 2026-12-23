// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "IslandCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IslandCore", targets: ["IslandCore"]),
    ],
    targets: [
        .target(name: "IslandCore", swiftSettings: settings),
        .testTarget(name: "IslandCoreTests", dependencies: ["IslandCore"], swiftSettings: settings),
    ]
)
