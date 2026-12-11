import Foundation
import GeminiBridge
import MajuCore
import MajuEngines
import Synchronization
import Testing

// 진행형 번역의 실제 GeminiBridge 경계 테스트.
// LiveEngineAdapter → LiveInterpreter → URLSessionWebSocketTask → 127.0.0.1 모의 서버가 보내는 입력 전사·번역 순서를
// 바꿔 가며, 세션·저장소에 실제로 보인 번역 칸(미리보기 / Live / 최종)과 소켓에서 센 요청 수를 확인합니다.
// 미리보기 마감은 테스트 시간을 줄이려 0.3 초 (제품 2 초), 실제 시계.

/// 원문을 기록하는 결정적 번역기 "[ko] 원문".
final class RecordingTranslator: TextTranslator {
    let calls = Mutex<[String]>([])
    var texts: [String] { calls.withLock { $0 } }
    func translate(_ text: String, from: String, to: String) async throws -> String {
        calls.withLock { $0.append(text) }
        try await Task.sleep(for: .milliseconds(30))
        return "[\(to)] \(text)"
    }
}

/// 세션 저장소를 5 ms 마다 살펴 번역 칸이 바뀐 순간을 기록합니다 (화면에 실제로 보인 값).
@MainActor
final class CaptionTape {
    struct Frame: Sendable {
        let t: Double
        let id: UUID
        let source: String
        let translation: String
        let origin: TranslationOrigin
        let isFinal: Bool
    }
    private(set) var frames: [Frame] = []
    private var task: Task<Void, Never>?
    let t0 = TranslationScheduler.Timing.uptime()

    func start(_ store: CaptionStore) {
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.record(store)
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    func stop(_ store: CaptionStore) {
        record(store)
        task?.cancel()
    }

    private func record(_ store: CaptionStore) {
        for c in store.captions {
            let last = frames.last { $0.id == c.id }
            if last == nil || last!.translation != c.translation || last!.origin != c.translationOrigin
                || last!.isFinal != c.isFinal || last!.source != c.source {
                frames.append(Frame(t: TranslationScheduler.Timing.uptime() - t0, id: c.id, source: c.source,
                                    translation: c.translation, origin: c.translationOrigin, isFinal: c.isFinal))
            }
        }
    }
}

@MainActor
private func pace(_ h: WireHarness, frames: Int, every ms: Int = 100) async {
    for _ in 0..<frames {
        h.audio.send(1)
        try? await Task.sleep(for: .milliseconds(ms))
    }
}

private let fast = TranslationScheduler.Timing(livePreviewDelay: 0.3)

@Suite("진행형 번역: 실제 GeminiBridge 경계", .serialized)
@MainActor
struct ProgressiveWireTests {
    @Test("③ 입력 전사만 오고 번역이 늦으면 마감 뒤 미리보기, Live 번역이 오면 Live 가 이김 (한 줄, 섞임 없음, 요청 수 그대로)")
    func delayedNativeOutput() async throws {
        let server = MockLiveServer(script: [], timeline: [
            .input("Good morning everyone,", at: 1),
            .input("thanks for joining the Maju planning call.", at: 3),
            .input("First, the Orion review moved to Thursday.", at: 5),
            .input("Please do not ship the fifteen units yet.", at: 7),
            .output("여러분 좋은 아침입니다,", at: 12),
            .output(" 마주 기획 회의에 참석해 주셔서 감사합니다.", at: 14, complete: true),
        ])
        let translator = RecordingTranslator()
        try await WireHarness.run(scope: .live, translator: translator, liveServer: server, timing: fast) { h in
            let tape = CaptionTape()
            tape.start(h.session.store)
            await h.session.start()
            #expect(h.session.phase == .running, "\(h.session.errorMessage ?? "")")
            await pace(h, frames: 16)
            #expect(await eventually { h.session.store.captions.first?.isFinal == true })
            tape.stop(h.session.store)
            await h.session.stop()

            let caps = h.session.store.captions
            #expect(caps.count == 1)
            let frames = tape.frames
            let firstSource = try #require(frames.first { !$0.source.isEmpty })
            let firstPreview = try #require(frames.first { $0.origin == .preview })
            let firstNative = try #require(frames.first { $0.origin == .native })
            #expect(firstPreview.t < firstNative.t)
            #expect(firstPreview.t - firstSource.t >= 0.3)
            #expect(firstPreview.t - firstSource.t < 1.2, "\(firstPreview.t - firstSource.t)")
            // 섞지 않음: 미리보기 칸은 로컬 결과만, Live 칸은 Live 결과만
            for f in frames where !f.translation.isEmpty {
                if f.origin == .preview { #expect(f.translation.hasPrefix("[ko] ")) }
                if f.origin == .native { #expect(!f.translation.contains("[ko]")) }
            }
            // Live 가 이긴 뒤에는 미리보기로 되돌아가지 않음 (원문이 더 앞서지 않았으므로)
            #expect(!frames.contains { $0.t > firstNative.t && $0.origin == .preview })
            let final = try #require(caps.first)
            #expect(final.isFinal && final.translationOrigin == .native && final.isTranslationCurrent)
            #expect(final.translation.contains("마주 기획 회의"))
            #expect(h.session.translations.stats.fullCalls == 0)
            #expect(!translator.texts.isEmpty)
            // 소켓에서 센 요청: 미리보기는 아무것도 보내지 않음
            #expect(h.liveServer.connections == 1)
            #expect(h.liveServer.count(.setup) == 1)
            #expect(h.liveServer.count(.audio) == 16)
            #expect(h.decisionServer.requests.isEmpty)
        }
    }

    @Test("④ 오래된 Live 번역이 입력 전사마다 반복돼도 마감은 처음 앞선 원문에서 셈, 미리보기 중 Decision 0, 최종에서만 1")
    func staleRepeatedNative() async throws {
        let server = MockLiveServer(script: [], timeline: [
            .input("마주 회의를 시작합니다.", at: 1),
            .output("Let's start the Maju meeting.", at: 1),
            .input("먼저 오리온 검토는", at: 3),
            .input("목요일 오전 10시로", at: 5),
            .input("옮겼습니다.", at: 7),
            LiveTimelineEvent(afterAudioFrames: 12, messages: [MockLiveServer.json(["serverContent": ["turnComplete": true]])]),
        ])
        let translator = RecordingTranslator()
        try await WireHarness.run(scope: .liveWithDecision, translator: translator, liveServer: server, timing: fast) { h in
            let tape = CaptionTape()
            tape.start(h.session.store)
            await h.session.start()
            await pace(h, frames: 8)
            #expect(await eventually(.seconds(3)) { h.session.store.captions.first?.isPreview == true })
            #expect(h.decisionServer.requests.isEmpty)
            await pace(h, frames: 6)
            #expect(await eventually { h.session.store.captions.first?.correctionState == .applied })
            tape.stop(h.session.store)
            await h.session.stop()

            let frames = tape.frames
            let advanced = try #require(frames.first { $0.source.contains("먼저") })
            let preview = try #require(frames.first { $0.origin == .preview })
            #expect(preview.t - advanced.t >= 0.3 && preview.t - advanced.t < 1.0, "\(preview.t - advanced.t)")
            #expect(preview.translation.hasPrefix("[en] 마주 회의를 시작합니다."))
            #expect(h.decisionServer.requests.count == 1)
            #expect(h.liveServer.count(.audio) == 14)
            let final = try #require(h.session.store.captions.first)
            #expect(final.isFinal && final.source.hasPrefix("Maju 회의를"))
            // 최종의 Live 번역은 첫 문장만 덮는 오래된 조각 → 원문 전체 로컬 보완을 요청하고(되돌리지 않음),
            // 교정 뒤 로컬 재번역이 그 위에 적용
            #expect(h.session.translations.stats.fullCalls == 1)
            #expect(translator.texts.contains { $0.hasPrefix("마주 회의를 시작합니다.") && $0.hasSuffix("옮겼습니다.") })
            #expect(final.translationOrigin == .correction)
            #expect(!tape.frames.contains { $0.isFinal && $0.translation == "Let's start the Maju meeting." && $0.origin == .native })
        }
    }

    @Test("③ Live 번역이 끝내 없으면 미리보기 → 정지 때 최종은 원문 전체로 로컬 보완")
    func noNativeFallback() async throws {
        let server = MockLiveServer(script: [], timeline: [
            .input("Good morning everyone,", at: 1),
            .input("thanks for joining.", at: 3),
            .input("We will start with the review.", at: 5),
        ])
        let translator = RecordingTranslator()
        try await WireHarness.run(scope: .live, translator: translator, liveServer: server, timing: fast) { h in
            await h.session.start()
            await pace(h, frames: 8)
            #expect(await eventually(.seconds(3)) { h.session.store.captions.first?.isPreview == true })
            await h.session.stop()
            let full = "Good morning everyone, thanks for joining. We will start with the review."
            #expect(await eventually { h.session.store.captions.first?.isTranslationCurrent == true })
            let c = try #require(h.session.store.captions.first)
            #expect(c.isFinal && c.source == full)
            #expect(c.translation == "[ko] \(full)" && c.translationOrigin == .local)
            #expect(translator.texts.last == full)
        }
    }

    @Test("서버가 입력 전사도 번역도 보내지 않으면 미리보기를 만들 수 없음 (줄 없음, 번역기 호출 0)")
    func nothingDelivered() async throws {
        let translator = RecordingTranslator()
        try await WireHarness.run(scope: .live, translator: translator, liveServer: MockLiveServer(script: []), timing: fast) { h in
            await h.session.start()
            await pace(h, frames: 10)
            try? await Task.sleep(for: .milliseconds(600))
            #expect(h.session.store.captions.isEmpty)
            #expect(translator.texts.isEmpty)
            await h.session.stop()
            #expect(h.liveServer.count(.audio) == 10)
        }
    }

    @Test("네 범위: 진행형 미리보기가 돌아도 소켓 요청 수는 그대로", arguments: NetworkScope.allCases)
    func fourScopesNoExtraRequests(scope: NetworkScope) async throws {
        // Live: 줄마다 번역이 입력 전사보다 0.4 초 늦게 와서 미리보기가 끼어듦.
        var timeline: [LiveTimelineEvent] = []
        for (i, line) in WireScript.lines.enumerated() {
            timeline.append(.input(line.source, at: 6 * i + 1, offset: Double(10 * i)))
            timeline.append(.output(line.translation, at: 6 * i + 5, complete: true))
        }
        let translator = RecordingTranslator()
        let fastest = TranslationScheduler.Timing(livePreviewDelay: 0.15)
        try await WireHarness.run(scope: scope, translator: translator, liveServer: MockLiveServer(script: [], timeline: timeline),
                                  timing: fastest) { h in
            await h.session.start()
            #expect(h.session.phase == .running)
            if scope.sendsAudio {
                await pace(h, frames: 18)
            } else {
                for i in 0..<3 {
                    h.audio.send(1)
                    try? await Task.sleep(for: .milliseconds(120))   // 중간 결과 미리보기가 돌 시간
                    h.audio.send(2)
                    #expect(await eventually { h.finals() >= i + 1 })
                }
            }
            #expect(await eventually(.seconds(10)) { h.finals() == 3 })
            #expect(await h.settled())
            await h.session.stop()
            let caps = h.session.store.captions
            #expect(caps.count == 3)
            let decisions = h.decisionServer.requests
            // 미리보기가 실제로 돌았음 (중간 결과·늦은 번역 구간에서 이 Mac 번역기 호출)
            #expect(translator.texts.contains { t in WireScript.lines.contains { t == String($0.source.prefix(4)) || t == $0.source } })
            if scope.sendsAudio {
                #expect(h.session.translations.stats.livePreviewsStarted >= 1)
                #expect(h.liveServer.connections == 1)
                #expect(h.liveServer.count(.setup) == 1)
                #expect(h.liveServer.count(.audio) == 18)
                #expect(h.liveServer.count(.audioStreamEnd) == 1)
                #expect(h.liveServer.count(.contextUpdate) == 0)
            } else {
                #expect(h.liveServer.totalBytes == 0)
                #expect(h.session.translations.stats.previewCalls >= 3)
            }
            #expect(decisions.count == (scope.sendsText ? 3 : 0))
            for r in decisions {
                #expect(!r.bodyText.contains("MARKER_PREV"))
                #expect(!r.bodyText.contains("[en]") && !r.bodyText.contains("[ko]"))   // 미리보기 문장은 나가지 않음
            }
            if scope == .localOnly { #expect(decisions.isEmpty && h.liveServer.frames.isEmpty) }
        }
    }
}
