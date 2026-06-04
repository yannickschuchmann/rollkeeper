// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RollkeeperCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RollkeeperCore", targets: ["RollkeeperCore"])
    ],
    targets: [
        .target(name: "RollkeeperCore"),
        .testTarget(name: "RollkeeperCoreTests", dependencies: ["RollkeeperCore"])
    ]
)
