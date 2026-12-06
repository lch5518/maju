import Foundation
import MaruCore
import Synchronization

/// 조건이 참이 될 때까지 짧게 기다립니다.
@MainActor
func eventually(_ timeout: Duration = .seconds(3), _ condition: @MainActor () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// 테스트가 열 때까지 기다리게 하는 문.
final class Latch: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let resume = state.withLock { s -> Bool in
                if s.open { return true }
                s.waiters.append(c)
                return false
            }
            if resume { c.resume() }
        }
    }

    func open() {
        let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.open = true
            defer { s.waiters.removeAll() }
            return s.waiters
        }
        for w in waiters { w.resume() }
    }
}

final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    @discardableResult func increment() -> Int { value.withLock { $0 += 1; return $0 } }
}

/// 결정적인 가짜 번역기: "[ko] text" 형태. 선택적으로 문(latch)에서 대기.
final class FakeTranslator: TextTranslator {
    let calls = Mutex<[String]>([])
    let latch: Latch?
    let failing: Bool

    init(latch: Latch? = nil, failing: Bool = false) {
        self.latch = latch
        self.failing = failing
    }

    var callCount: Int { calls.withLock { $0.count } }
    var texts: [String] { calls.withLock { $0 } }

    func translate(_ text: String, from: String, to: String) async throws -> String {
        calls.withLock { $0.append(text) }
        if let latch { await latch.wait() }
        try Task.checkCancellation()
        if failing { throw NSError(domain: "Fake", code: 1) }
        return "[\(to)] \(text)"
    }
}

/// 가짜 Decision. 요청을 직렬화(JSON)해 기록 — 시뮬레이션된 네트워크 경계.
final class FakeDecider: WordDeciding {
    struct Request: Codable, Equatable { let context: String; let original: String; let replacements: [String] }
    let requests = Mutex<[Request]>([])
    let wire = Mutex<[Data]>([])
    let answer: @Sendable (Request) async throws -> String?

    init(answer: @escaping @Sendable (Request) async throws -> String?) {
        self.answer = answer
    }

    var count: Int { requests.withLock { $0.count } }
    var all: [Request] { requests.withLock { $0 } }

    func choose(context: String, original: String, replacements: [String]) async throws -> String? {
        try Task.checkCancellation()
        let r = Request(context: context, original: original, replacements: replacements)
        let data = try JSONEncoder().encode(r)
        requests.withLock { $0.append(r) }
        wire.withLock { $0.append(data) }
        return try await answer(r)
    }
}

/// 지정한 원문만 latch 에서 기다리는 번역기.
final class SelectiveTranslator: TextTranslator {
    let blocked: Set<String>
    let latch: Latch
    let started = Counter()

    init(blocked: Set<String>, latch: Latch) {
        self.blocked = blocked
        self.latch = latch
    }

    func translate(_ text: String, from: String, to: String) async throws -> String {
        started.increment()
        if blocked.contains(text) { await latch.wait() }
        return "[\(to)] \(text)"
    }
}
