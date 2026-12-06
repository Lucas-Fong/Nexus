// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CodexNotch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "NotchUsage", targets: ["NotchUsage"]),
        .executable(name: "NotchUsageTestRunner", targets: ["NotchUsageTestRunner"])
    ],
    targets: [
        .target(name: "NotchUsageCore"),
        .executableTarget(name: "NotchUsage", dependencies: ["NotchUsageCore"]),
        .executableTarget(
            name: "NotchUsageTestRunner",
            dependencies: ["NotchUsageCore"],
            path: "Tests/NotchUsageTests"
        )
    ]
)
