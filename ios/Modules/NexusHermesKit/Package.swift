// swift-tools-version:5.9
import PackageDescription

/// NexusHermesKit：Hermes Gateway 协议的 Foundation-only 核心包。
/// 不依赖 SwiftUI / NexusCore，可在 Linux/macOS 上独立运行 `swift test`。
/// NexusHermesKitUI：SwiftUI P0 界面（iOS 16 / macOS 13），依赖 NexusHermesKit，不依赖 NexusCore。
let package = Package(
    name: "NexusHermesKit",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "NexusHermesKit", targets: ["NexusHermesKit"]),
        .library(name: "NexusHermesKitUI", targets: ["NexusHermesKitUI"]),
        .library(name: "NexusDesignTokens", targets: ["NexusDesignTokens"]),
    ],
    targets: [
        .target(
            name: "NexusDesignTokens",
            path: "Sources/NexusDesignTokens"
        ),
        .target(
            name: "NexusHermesKit",
            path: "Sources/NexusHermesKit",
            exclude: [
                "Sessions/README.md",
                "Messages/README.md",
                "Capabilities/README.md",
            ]
        ),
        .target(
            name: "NexusHermesKitUI",
            dependencies: ["NexusHermesKit", "NexusDesignTokens"],
            path: "Sources/NexusHermesKitUI",
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "NexusHermesKitTests",
            dependencies: ["NexusHermesKit"],
            path: "Tests/NexusHermesKitTests"
        ),
        .testTarget(
            name: "NexusHermesKitUITests",
            dependencies: ["NexusHermesKitUI", "NexusHermesKit", "NexusDesignTokens"],
            path: "Tests/NexusHermesKitUITests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
