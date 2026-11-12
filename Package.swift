// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SlopUsage",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SlopUsage", targets: ["SlopUsage"]),
        .executable(name: "slop-usage", targets: ["slop-usage"]),
    ],
    targets: [
        // Provider fetchers + parsers. Foundation only, so it also builds/tests on Linux.
        .target(name: "UsageCore"),
        // The macOS menu bar app (SwiftUI MenuBarExtra).
        .executableTarget(name: "SlopUsage", dependencies: ["UsageCore"]),
        // Terminal version of the same data: `slop-usage` / `slop-usage --json`.
        .executableTarget(name: "slop-usage", dependencies: ["UsageCore"]),
        .testTarget(name: "UsageCoreTests", dependencies: ["UsageCore"]),
    ]
)
