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
        .executable(name: "island-hook", targets: ["island-hook"]),
    ],
    targets: [
        .target(name: "IslandCore", swiftSettings: settings),
        .executableTarget(name: "island-hook", dependencies: ["IslandCore"], swiftSettings: settings),
        // The tests start the real bridge program, so it has to be built with them.
        .testTarget(name: "IslandCoreTests", dependencies: ["IslandCore", "island-hook"], swiftSettings: settings),
    ]
)
