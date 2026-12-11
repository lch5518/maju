import Foundation
import GeminiBridge
import Testing

/// 스위트를 가로지르는 비동기 직렬 잠금. GeminiEndpoint 재정의는 프로세스 전역이므로
/// Gemini 코드를 쓰는 모든 테스트는 `Endpoints.exclusive` 안에서만 실행합니다.
actor TestSerial {
    static let shared = TestSerial()
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        if !locked {
            locked = true
            return
        }
        await withCheckedContinuation { waiters.append($0) } // 소유권은 unlock 에서 넘겨받음
    }

    func unlock() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }
}

enum Endpoints {
    /// 닫힌 루프백 포트. 테스트 중 어떤 요청도 공개 Google 엔드포인트로 나가지 않도록,
    /// 쓰지 않는 칸과 테스트 사이 상태는 항상 여기로 둡니다 (nil 로 공식 기본값을 복원하지 않음).
    static let blackholeLive = URL(string: "ws://127.0.0.1:9/ws/blackhole")!
    static let blackholeRest = URL(string: "http://127.0.0.1:9/v1beta/decisions")!

    static func isLoopback(_ url: URL) -> Bool {
        ["127.0.0.1", "localhost", "::1"].contains(url.host(percentEncoded: false) ?? "")
    }

    @MainActor
    static func exclusive<T>(live: URL?, rest: URL?, _ body: () async throws -> T) async throws -> T {
        await TestSerial.shared.lock()
        GeminiEndpoint.override(live: live ?? blackholeLive, rest: rest ?? blackholeRest)
        #expect(isLoopback(GeminiEndpoint.live) && isLoopback(GeminiEndpoint.rest))
        do {
            let result = try await body()
            GeminiEndpoint.override(live: blackholeLive, rest: blackholeRest)
            await TestSerial.shared.unlock()
            return result
        } catch {
            GeminiEndpoint.override(live: blackholeLive, rest: blackholeRest)
            await TestSerial.shared.unlock()
            throw error
        }
    }
}
