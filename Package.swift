// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Winnow",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Winnow", targets: ["Winnow"]),
        .library(name: "WinnowKit", targets: ["WinnowKit"]),
    ],
    dependencies: [
        // In-app updates, the same framework the sibling apps use.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0"),
    ],
    targets: [
        // Everything that finds, checks and moves files. No UI.
        .target(name: "WinnowKit"),
        .executableTarget(
            name: "Winnow",
            dependencies: [
                "WinnowKit",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            resources: [.process("Resources")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // The fake Mac in a temporary folder that both test targets work on.
        .target(name: "WinnowTestSupport", dependencies: ["WinnowKit"], path: "Tests/WinnowTestSupport"),
        .testTarget(name: "WinnowKitTests", dependencies: ["WinnowKit", "WinnowTestSupport"]),
        .testTarget(
            name: "WinnowTests",
            dependencies: ["Winnow", "WinnowKit", "WinnowTestSupport"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
)
