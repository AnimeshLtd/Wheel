// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "Wheel",
    platforms: [ .macOS(.v15) ],
    products: [
        .library(name: "Wheel", targets: ["Wheel"]),
        .executable(name: "wheel-benchmark", targets: ["WheelBenchmark"]),
        .executable(name: "wheel-sorted-index", targets: ["WheelSortedIndex"])
    ],
    targets: [
        .target(
            name: "Wheel",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
        .executableTarget(name: "WheelBenchmark", dependencies: ["Wheel"]),
        .executableTarget(name: "WheelSortedIndex", dependencies: ["Wheel"]),
        .testTarget(
            name: "WheelTests",
            dependencies: ["Wheel"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
    ]
)
