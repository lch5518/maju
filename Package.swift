// swift-tools-version: 6.2
//
// Maru — 영어↔한국어 대면 통역 (네이티브 SwiftUI, macOS)
//
// 루트 SwiftPM 패키지. 두 개의 독립 SwiftPM 라이브러리를 링크합니다.
//   - Packages/LocalKit      (로컬 Whisper 인식 + Apple 번역, 로컬 워커 소유)
//   - Packages/GeminiBridge  (Gemini Live / Decision, 클라우드 워커 소유)
import PackageDescription

let package = Package(
    name: "Maru",
    // 배포 대상 26.0. Apple 번역 전략 API(26.4+)는 #available 로 사용합니다.
    // (배포 대상을 26.4 로 올리면 Command Line Tools 의 Swift Testing 매크로 플러그인을 찾지 못합니다.)
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Maru", targets: ["Maru"]),
    ],
    dependencies: [
        .package(path: "Packages/LocalKit"),
        .package(path: "Packages/GeminiBridge"),
    ],
    targets: [
        // 순수 로직: 자막 저장소, 버전 관리 번역, 사전 매칭, 교정 펜싱, 세션 오케스트레이션, 네트워크 범위.
        .target(name: "MaruCore"),
        // 마이크 선택·캡처·16 kHz 모노 변환·정리.
        .target(name: "MaruCapture", dependencies: ["MaruCore"]),
        // LocalKit / GeminiBridge 를 MaruCore 프로토콜에 연결하는 어댑터.
        .target(
            name: "MaruEngines",
            dependencies: [
                "MaruCore",
                .product(name: "LocalKit", package: "LocalKit"),
                .product(name: "GeminiBridge", package: "GeminiBridge"),
            ]
        ),
        .executableTarget(
            name: "Maru",
            dependencies: [
                "MaruCore", "MaruCapture", "MaruEngines",
                .product(name: "LocalKit", package: "LocalKit"),
            ]
        ),
        // 진행형 번역 근거 하네스 (제품이 아님, 앱 번들에 들어가지 않음):
        // `swift run -c release maru-translation-bench local|short|live|edge …` — docs/PROGRESSIVE.md 참고.
        .executableTarget(
            name: "maru-translation-bench",
            dependencies: [
                "MaruCore", "MaruEngines",
                .product(name: "LocalKit", package: "LocalKit"),
            ]
        ),
        .testTarget(name: "MaruCoreTests", dependencies: ["MaruCore"]),
        // 화면 표현 규칙과 격리 데모(--ui-demo)의 테스트. 실제 마이크·네트워크·Keychain 을 쓰지 않습니다.
        .testTarget(name: "MaruUITests", dependencies: ["Maru", "MaruCore"]),
        .testTarget(
            name: "MaruIntegrationTests",
            dependencies: [
                "MaruCore", "MaruEngines", "MaruCapture",
                .product(name: "LocalKit", package: "LocalKit"),
                .product(name: "GeminiBridge", package: "GeminiBridge"),
            ]
        ),
    ]
)
