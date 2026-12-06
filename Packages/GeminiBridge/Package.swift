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
        // Opt-in live-service QA (scripts/live-qa.sh). Not a product, never linked into the app.
        .executableTarget(name: "GeminiLiveQA", dependencies: ["GeminiBridge"]),
        .testTarget(name: "GeminiBridgeTests", dependencies: ["GeminiBridge"]),
    ]
)
