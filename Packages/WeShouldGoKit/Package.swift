// swift-tools-version: 6.2
// First-party modules for We Should Go (spec §2). Not third-party dependencies.

import PackageDescription

let package = Package(
    name: "WeShouldGoKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26), .watchOS(.v26)],
    products: [
        .library(name: "WeShouldGoDomain", targets: ["WeShouldGoDomain"]),
        .library(name: "WeShouldGoReference", targets: ["WeShouldGoReference"]),
        .library(name: "WeShouldGoSync", targets: ["WeShouldGoSync"]),
        .library(name: "WeShouldGoAI", targets: ["WeShouldGoAI"]),
        .library(name: "WeShouldGoMaps", targets: ["WeShouldGoMaps"]),
    ],
    targets: [
        // Models, rules engines, timeline builder. No UI.
        .target(name: "WeShouldGoDomain"),
        // Versioned reference data (spec §4a), bundled as JSON.
        .target(name: "WeShouldGoReference", dependencies: ["WeShouldGoDomain"], resources: [.copy("Resources/reference")]),
        .target(name: "WeShouldGoSync", dependencies: ["WeShouldGoDomain"]),
        .target(name: "WeShouldGoAI", dependencies: ["WeShouldGoDomain"]),
        .target(name: "WeShouldGoMaps", dependencies: ["WeShouldGoDomain"]),
        .testTarget(name: "WeShouldGoDomainTests", dependencies: ["WeShouldGoDomain"]),
        .testTarget(name: "WeShouldGoReferenceTests", dependencies: ["WeShouldGoReference"]),
        .testTarget(name: "WeShouldGoMapsTests", dependencies: ["WeShouldGoMaps"]),
        .testTarget(name: "WeShouldGoSyncTests", dependencies: ["WeShouldGoSync", "WeShouldGoDomain"]),
        .testTarget(name: "WeShouldGoAITests", dependencies: ["WeShouldGoAI", "WeShouldGoDomain"]),
    ]
)
