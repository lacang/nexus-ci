// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NexusCore",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("18.0"), .macOS(.v13)],
    products: [
        .library(name: "NexusCore", targets: ["NexusCore"]),
        .executable(name: "NexusSelfTest", targets: ["NexusSelfTest"]),
    ],
    targets: [
        .target(name: "NexusCore", path: "Sources/NexusCore"),
        .testTarget(name: "NexusHealthTests", dependencies: ["NexusCore"], path: "Tests/NexusHealthTests"),
        .executableTarget(name: "NexusSelfTest", dependencies: ["NexusCore"], path: "Tests/NexusSelfTest"),
    ],
    swiftLanguageVersions: [.v5]
)
