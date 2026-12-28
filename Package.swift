// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OilWaterMonotype",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "MonotypeEngine",
            targets: ["MonotypeEngine"]
        ),
        .library(
            name: "MonotypeUI",
            targets: ["MonotypeUI"]
        ),
        .executable(
            name: "MonotypeDesktop",
            targets: ["MonotypeDesktop"]
        )
    ],
    targets: [
        .target(
            name: "MonotypeEngine",
            dependencies: [],
            resources: [
                .copy("Shaders")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "MonotypeUI",
            dependencies: ["MonotypeEngine"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "MonotypeDesktop",
            dependencies: ["MonotypeEngine", "MonotypeUI"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "MonotypeEngineTests",
            dependencies: ["MonotypeEngine", "MonotypeUI"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
