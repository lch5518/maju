// swift-tools-version: 6.2
//
// LocalKit — Maru's offline engine: whisper.cpp (Metal) speech recognition + Apple Translation.
//
// whisper.cpp is consumed as the *official* upstream XCFramework attached to the
// ggml-org/whisper.cpp release `b5454`, which is the same commit (d1be6fde) as the
// stable tag v1.9.5. SwiftPM verifies the archive's SHA-256 before use, so the
// binary cannot drift. The framework is a dynamic, ad-hoc-signed `whisper.framework`
// built with GGML_METAL_EMBED_LIBRARY (the Metal shader source is embedded in the
// binary and compiled at runtime), so no `.metallib` resource or Xcode Metal
// toolchain is needed. See docs/LOCAL.md ("Packaging") for app-bundle embed/sign steps.
import PackageDescription

let package = Package(
    name: "LocalKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LocalKit", targets: ["LocalKit"]),
    ],
    targets: [
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5454/whisper-b5454-xcframework.zip",
            checksum: "e57f8c48933000acabc13bb913fbe82805d483a2deff692cc6738836bd92393b"
        ),
        .target(
            name: "LocalKit",
            dependencies: ["whisper"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Benchmark / evidence harness (not a product; run with
        // `swift run --package-path Packages/LocalKit -c release maru-local-bench`).
        .executableTarget(
            name: "maru-local-bench",
            dependencies: ["LocalKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LocalKitTests",
            dependencies: ["LocalKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
