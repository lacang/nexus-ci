// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NexusCore",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "NexusCore", targets: ["NexusCore"]),
        .executable(name: "NexusSelfTest", targets: ["NexusSelfTest"]),
    ],
    dependencies: [
        .package(path: "../Modules/NexusHermesKit"),
    ],
    targets: [
        .target(
            name: "NexusCore",
            dependencies: [
                .product(name: "NexusHermesKitUI", package: "NexusHermesKit"),
                .product(name: "NexusDesignTokens", package: "NexusHermesKit"),
            ],
            path: "Sources/NexusCore",
            resources: [
                .process("Resources"),
            ]
        ),
        .executableTarget(
            name: "NexusSelfTest",
            dependencies: [
                "NexusCore",
                .product(name: "NexusHermesKitUI", package: "NexusHermesKit"),
            ],
            path: "Tests/NexusSelfTest"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
