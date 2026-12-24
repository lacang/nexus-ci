// swift-tools-version:5.9
import PackageDescription

/// NexusHermesKit：Hermes Gateway 协议的 Foundation-only 核心包。
/// 不依赖 SwiftUI / NexusCore，可在 Linux/macOS 上独立运行 `swift test`。
/// NexusHermesKitUI 留待 M4；模块边界与契约见同目录 README。
let package = Package(
    name: "NexusHermesKit",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "NexusHermesKit", targets: ["NexusHermesKit"]),
    ],
    targets: [
        .target(
            name: "NexusHermesKit",
            path: "Sources/NexusHermesKit",
            exclude: [
                "Sessions/README.md",
                "Messages/README.md",
                "Capabilities/README.md",
            ]
        ),
        .testTarget(
            name: "NexusHermesKitTests",
            dependencies: ["NexusHermesKit"],
            path: "Tests/NexusHermesKitTests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
