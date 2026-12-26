// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EngagePush",
    platforms: [
        .iOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(name: "EngagePush", targets: ["EngagePush"]),
        .library(name: "EngagePushExtension", targets: ["EngagePushExtension"]),
    ],
    targets: [
        .target(
            name: "EngagePush",
            path: "Sources/EngagePush"
        ),
        .target(
            name: "EngagePushExtension",
            dependencies: ["EngagePush"],
            path: "Sources/EngagePushExtension"
        ),
        .testTarget(
            name: "EngagePushTests",
            dependencies: ["EngagePush", "EngagePushExtension"],
            path: "Tests/EngagePushTests"
        ),
    ]
)
