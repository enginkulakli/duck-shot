// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DuckShotCore",
    platforms: [
        .iOS(.v17),
        .watchOS(.v10),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DuckShotCore",
            targets: ["DuckShotCore"]
        )
    ],
    targets: [
        .target(
            name: "DuckShotCore",
            path: "Sources/DuckShotCore"
        ),
        .testTarget(
            name: "DuckShotCoreTests",
            dependencies: ["DuckShotCore"],
            path: "Tests/DuckShotCoreTests"
        )
    ]
)
