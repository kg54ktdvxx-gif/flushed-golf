// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
// ⚠️ CRITICAL: iOS 27 is the REQUIRED MINIMUM - NO BACKWARD COMPATIBILITY
// This app is built exclusively for the latest OS versions to leverage cutting-edge features:
// - iOS 26 Liquid Glass UI
// - Advanced Camera Capture controls
// - Latest Vision framework optimizations
// - Swift 6.2 concurrency features
//
// See: Docs/RELEASE.md for rationale

import PackageDescription

let package = Package(
    name: "FlushedGolf",
    platforms: [
        .iOS("27.0"),
        // macOS for the FlushedGolfValidator app, PipelineDiagnostics and `swift test`
        .macOS(.v15),
    ],
    products: [
        // Main library containing all golf analysis services
        .library(
            name: "FlushedGolfCore",
            targets: ["FlushedGolfCore"]
        ),
        // CLI tool for running pipeline diagnostics on test videos
        .executable(
            name: "PipelineDiagnostics",
            targets: ["PipelineDiagnostics"]
        ),
    ],
    dependencies: [
        // Snapshot testing for UI regression tests
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.15.0"),
        // No other external dependencies - keeping the core lightweight
        // ML models are loaded via CoreML at runtime
        // Apple Intelligence features use on-device Foundation Models
    ],
    targets: [
        // Core library with all services and models
        .target(
            name: "FlushedGolfCore",
            dependencies: [],
            path: "Sources/FlushedGolfCore",
            resources: [
                // Use .copy to preserve .mlpackage bundle structure
                .copy("Resources/Models"),
                // Process other resources normally
                .process("Resources/TestFootage"),
            ],
            swiftSettings: [
                // Swift 6 strict concurrency is enabled by default with swiftLanguageModes: [.v6]
                // The following features are already enabled in Swift 6:
                // - BareSlashRegexLiterals, ConciseMagicFile, ForwardTrailingClosures
                // - ImplicitOpenExistentials, DisableOutwardActorInference

                // ExistentialAny is still an upcoming feature in Swift 6
                .enableUpcomingFeature("ExistentialAny"),
                // iOS 26 specific optimizations
                .define("IOS26_AVAILABLE", .when(platforms: [.iOS])),
            ]
        ),
        // CLI tool for pipeline diagnostics (macOS only)
        .executableTarget(
            name: "PipelineDiagnostics",
            dependencies: ["FlushedGolfCore"],
            path: "Sources/PipelineDiagnostics",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        // Unit and integration tests
        .testTarget(
            name: "FlushedGolfCoreTests",
            dependencies: [
                "FlushedGolfCore",
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing")
            ],
            path: "Tests/FlushedGolfCoreTests",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
