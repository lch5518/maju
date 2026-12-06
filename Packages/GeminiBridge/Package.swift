// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GeminiBridge",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GeminiBridge", targets: ["GeminiBridge"]),
    ],
    targets: [
        .target(name: "GeminiBridge"),
        .testTarget(name: "GeminiBridgeTests", dependencies: ["GeminiBridge"]),
    ]
)
