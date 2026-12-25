// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ProbePkg",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v17)],
    products: [.library(name: "ProbeCore", targets: ["ProbeCore"])],
    targets: [
        .target(
            name: "ProbeCore",
            path: "Sources/ProbeCore",
            resources: [.process("Resources")]
        ),
    ],
    swiftLanguageVersions: [.v5]
)
