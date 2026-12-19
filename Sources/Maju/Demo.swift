import Foundation
import MajuCore
import Synchronization

// 화면 검수 전용 합성 부품 (`--ui-demo`).
// 마이크·네트워크·Keychain·모델 파일을 쓰지 않습니다. 모든 자막은 아래 대본에서 나옵니다.

/// 대본 한 줄: 인식 중 단계별 원문과 그 단계의 번역. 마지막 단계가 최종입니다.
struct DemoLine: Sendable {
    let language: String
    let steps: [(source: String, translation: String)]
}

enum DemoScript {
    static let lines: [DemoLine] = [
        DemoLine(language: Lang.english, steps: [
            ("Good morning.", "좋은 아침입니다."),
            ("Good morning. Thanks for coming", "좋은 아침입니다. 와 주셔서 감사합니다"),
            ("Good morning. Thanks for coming in today.", "좋은 아침입니다. 오늘 와 주셔서 감사합니다."),
        ]),
        DemoLine(language: Lang.korean, steps: [
            ("어제", "Yesterday"),
            ("어제 쿠버네티스 클러스터를", "Yesterday, the Cubernetis cluster"),
            ("어제 쿠버네티스 클러스터를 새로 올렸어요.", "I uploaded a new Cubernetis cluster yesterday."),
        ]),
        DemoLine(language: Lang.english, steps: [
            ("How long did", "얼마나"),
            ("How long did the migration take?", "마이그레이션은 얼마나 걸렸나요?"),
        ]),
        DemoLine(language: Lang.korean, steps: [
            ("대략 두 시간", "About two hours"),
            ("대략 두 시간 정도 걸렸는데", "It took about two hours, but"),
            ("대략 두 시간 정도 걸렸는데, 데이터 확인까지 하면 세 시간이에요.",
             "It took about two hours, three including the data check."),
        ]),
        DemoLine(language: Lang.english, steps: [
            ("That's faster than", "생각보다"),
            ("That's faster than I expected.", "생각보다 빠르네요."),
            ("That's faster than I expected. Let's review the logs together.",
             "생각보다 빠르네요. 같이 로그를 검토해 봅시다."),
        ]),
    ]

    /// 사전 교정 뒤 원문과 그 재번역.
    static let corrected = (source: "어제 Kubernetes 클러스터를 새로 올렸어요.",
                            translation: "I set up a new Kubernetes cluster yesterday.")

    static let dictionary = [DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스", "큐버네티스"])]

    /// 합성 번역 표: 대본에 있는 원문만 번역합니다.
    static let table: [String: String] = {
        var t: [String: String] = [corrected.source: corrected.translation]
        for line in lines { for s in line.steps { t[s.source] = s.translation } }
        return t
    }()
}

/// 대본 표 기반 번역기. 실제 번역처럼 짧게 기다립니다.
struct DemoTranslator: TextTranslator {
    var delay: Duration = .milliseconds(220)

    func translate(_ text: String, from: String, to: String) async throws -> String {
        try await Task.sleep(for: delay)
        return DemoScript.table[text] ?? L("(데모 대본에 없는 문장)", "(Line not in demo script)")
    }
}

/// 합성 Decision: 첫 후보를 고릅니다. 실제 앱처럼 게이트가 닫히면 거부합니다.
struct DemoDecider: WordDeciding {
    let gate: NetworkGate

    func choose(context: String, original: String, replacements: [String]) async throws -> String? {
        guard gate.allowsText else { throw ScopeRestricted() }
        try await Task.sleep(for: .milliseconds(700))
        try Task.checkCancellation()
        guard gate.allowsText else { throw ScopeRestricted() }
        return replacements.first
    }
}

/// 합성 입력: 마이크를 열지 않고 100 ms 마다 빈 조각과 합성 레벨만 보냅니다.
@MainActor
final class DemoAudioInput: AudioInput {
    private var task: Task<Void, Never>?

    func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk> {
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        task?.cancel()
        task = Task.detached {
            var t = 0.0
            while !Task.isCancelled {
                t += 0.1
                let level = Float(0.02 + 0.05 * abs(sin(t * 2.3)) * abs(sin(t * 0.7)))
                continuation.yield(AudioChunk(samples: [], level: level))
                try? await Task.sleep(for: .milliseconds(100))
            }
            continuation.finish()
        }
        return stream
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

/// 합성 엔진: 대본을 단계별(인식 중 → 최종)로 같은 UUID 에 보냅니다.
/// 고정 방향이면 그 언어의 줄만 보냅니다. Live 모드에서는 번역도 함께 보냅니다.
final class DemoEngine: SpeechEngine {
    let mode: ProcessingMode
    let stepInterval: Duration
    let pause: Duration

    private struct State {
        var language: String?
        var task: Task<Void, Never>?
        var current: (id: UUID, line: DemoLine, step: Int)?
        var onUpdate: (@Sendable (RecognitionUpdate) -> Void)?
    }
    private let state = Mutex(State())

    init(mode: ProcessingMode, stepInterval: Duration = .milliseconds(900), pause: Duration = .milliseconds(1400)) {
        self.mode = mode
        self.stepInterval = stepInterval
        self.pause = pause
    }

    func start(language: String?,
               onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        onStatus(EngineStatus(L("데모 엔진 · 합성 대본 재생", "Demo engine · Playing synthetic script")))
        let task = Task.detached { [weak self] in
            var index = 0
            while !Task.isCancelled, let self {
                let wanted = self.state.withLock { $0.language }
                let line = DemoScript.lines[index % DemoScript.lines.count]
                index += 1
                if let wanted, wanted != line.language { continue }
                let id = UUID()
                for (n, step) in line.steps.enumerated() {
                    guard !Task.isCancelled else { return }
                    self.state.withLock { $0.current = (id, line, n) }
                    onUpdate(self.update(id: id, line: line, step: n, final: n == line.steps.count - 1, text: step))
                    try? await Task.sleep(for: self.stepInterval)
                }
                self.state.withLock { $0.current = nil }
                try? await Task.sleep(for: self.pause)
            }
        }
        state.withLock {
            $0.language = language
            $0.task = task
            $0.onUpdate = onUpdate
        }
    }

    private func update(id: UUID, line: DemoLine, step: Int, final: Bool,
                        text: (source: String, translation: String)) -> RecognitionUpdate {
        RecognitionUpdate(id: id, source: text.source,
                          translation: mode == .live ? text.translation : nil,
                          language: line.language, isFinal: final)
    }

    func push(_ samples: [Float]) async {}

    func setLanguage(_ language: String?) async {
        state.withLock { $0.language = language }
    }

    /// 정지하면 인식 중이던 줄을 지금까지의 원문으로 확정합니다 (실제 엔진과 같은 순서).
    func stop() async {
        let (task, pending, onUpdate) = state.withLock { s in
            defer { s.task = nil; s.current = nil }
            return (s.task, s.current, s.onUpdate)
        }
        task?.cancel()
        if let pending, let onUpdate {
            let step = pending.line.steps[pending.step]
            onUpdate(update(id: pending.id, line: pending.line, step: pending.step, final: true, text: step))
        }
    }
}

enum DemoEngines {
    /// 합성 세션 의존성. 실제 엔진·번역·Decision 을 만들지 않습니다.
    @MainActor
    static func dependencies(audio: AudioInput, gate: NetworkGate,
                             hasKey: @escaping @MainActor () -> Bool,
                             stepInterval: Duration = .milliseconds(900),
                             pause: Duration = .milliseconds(1400),
                             translationDelay: Duration = .milliseconds(220)) -> InterpreterSession.Dependencies {
        InterpreterSession.Dependencies(
            makeEngine: { mode in
                if mode == .live, !hasKey() { throw SessionError.missingKey }
                return DemoEngine(mode: mode, stepInterval: stepInterval, pause: pause)
            },
            translator: DemoTranslator(delay: translationDelay),
            makeDecider: { hasKey() ? DemoDecider(gate: gate) : nil },
            audio: audio,
            gate: gate)
    }
}

enum SampleCaptions {
    /// 표본 자막: 최종 2줄, 사전 교정이 적용된 최종 1줄, 인식 중 1줄. 메모리에만 넣습니다.
    @MainActor
    @discardableResult
    static func load(into store: CaptionStore) -> Set<UUID> {
        let lines = DemoScript.lines
        var ids: Set<UUID> = []
        ids.insert(final(lines[0], into: store))
        ids.insert(corrected(into: store))
        ids.insert(final(lines[2], into: store))

        let interim = UUID()
        let step = lines[3].steps[1]
        store.apply(.init(id: interim, source: step.source, language: lines[3].language, isFinal: false),
                    engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: interim, revision: 1, text: step.translation)
        ids.insert(interim)
        return ids
    }

    /// 빠르게 주고받는 순간의 표본 (`--demo-rapid-turns`, 메모리에만 넣음).
    /// 번역이 끝난 영어 차례 → 교정된 한국어 차례 → 번역이 아직 들어오는 영어 차례(최종 전) → 번역을 기다리는 긴 한국어 인식 중.
    /// 자막 창은 바로 앞 영어 차례가 아직 끝나지 않았으므로 위쪽 작은 줄을 비우고, 그 영어 차례(보조색)와
    /// 지금 한국어 차례를 크게 보입니다. 두 차례 전의 교정된 한국어 차례는 작은 줄에 남기지 않습니다.
    @MainActor
    @discardableResult
    static func loadRapidTurns(into store: CaptionStore) -> Set<UUID> {
        let lines = DemoScript.lines
        var ids: Set<UUID> = []
        ids.insert(final(lines[0], into: store))
        ids.insert(corrected(into: store))

        let streaming = UUID()
        let question = lines[2].steps[1]
        store.apply(.init(id: streaming, source: question.source, language: lines[2].language, isFinal: false),
                    engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: streaming, revision: 1, text: question.translation)
        ids.insert(streaming)

        let pending = UUID()
        store.apply(.init(id: pending, source: lines[3].steps[2].source, language: lines[3].language, isFinal: false),
                    engine: .local, fixedLanguage: nil)
        ids.insert(pending)
        return ids
    }

    /// 늦은 번역 표본 (`--demo-late-turns`, 메모리에만 넣음, Live 처럼 번역이 원문과 함께 옴).
    /// 진짜 "Thank you." → "감사합니다." 차례 → 보완 번역이 실패한 한국어 최종 → 번역이 아직 들어오는 영어 차례(최종 전)
    /// → 인식 중인 한국어 지금 차례. 바로 앞 영어 차례가 끝나지 않았으므로 위쪽 작은 줄은 비고,
    /// 세 차례 전의 "감사합니다." 를 남기지 않습니다 (이전 규칙에서는 이 줄이 "감사합니다." 에 머물렀음).
    @MainActor
    @discardableResult
    static func loadLateTurns(into store: CaptionStore) -> Set<UUID> {
        let lines = DemoScript.lines
        let thanks = UUID(), failed = UUID(), streaming = UUID(), current = UUID()
        store.apply(.init(id: thanks, source: "Thank you.", translation: "감사합니다.", language: Lang.english, isFinal: true),
                    engine: .live, fixedLanguage: nil)
        let korean = lines[1].steps[lines[1].steps.count - 1]
        store.apply(.init(id: failed, source: korean.source, language: lines[1].language, isFinal: true),
                    engine: .live, fixedLanguage: nil)
        store.markTranslationFailed(id: failed, revision: 1, message: L("번역 실패", "Translation failed"))
        let question = lines[2].steps[1]
        store.apply(.init(id: streaming, source: question.source, translation: question.translation,
                          language: lines[2].language, isFinal: false), engine: .live, fixedLanguage: nil)
        let answer = lines[3].steps[1]
        store.apply(.init(id: current, source: answer.source, translation: answer.translation,
                          language: lines[3].language, isFinal: false), engine: .live, fixedLanguage: nil)
        return [thanks, failed, streaming, current]
    }

    /// 교정이 지금 자막인 표본 (`--demo-correction-last`, 메모리에만 넣음): 영어 최종 → 사전 교정된 한국어 최종.
    /// 자막 창의 지금 자막에 교정 단어 링크와 "교정 1건" 버튼이 보입니다.
    @MainActor
    @discardableResult
    static func loadCorrectionLast(into store: CaptionStore) -> Set<UUID> {
        [final(DemoScript.lines[0], into: store), corrected(into: store)]
    }

    /// 대본 한 줄의 마지막 단계를 최종 원문과 그 번역으로 넣습니다.
    @MainActor
    private static func final(_ line: DemoLine, into store: CaptionStore) -> UUID {
        let id = UUID()
        let last = line.steps[line.steps.count - 1]
        store.apply(.init(id: id, source: last.source, language: line.language, isFinal: true),
                    engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: id, revision: 1, text: last.translation)
        return id
    }

    /// 대본 둘째 줄(한국어)을 최종으로 넣고 사전 교정(쿠버네티스 → Kubernetes)과 재번역을 적용합니다.
    @MainActor
    private static func corrected(into store: CaptionStore) -> UUID {
        let line = DemoScript.lines[1]
        let id = final(line, into: store)
        let original = line.steps[line.steps.count - 1]
        let groups = DictionaryMatcher.groups(in: original.source, entries: DemoScript.dictionary)
        let applied = DictionaryMatcher.applying(groups.map { ($0, "Kubernetes") }, to: original.source)
        store.applyCorrection(id: id, expectedRevision: 1, source: applied.source, segments: applied.segments,
                              records: applied.corrections.map {
                                  CorrectionRecord(id: $0.id, original: $0.original, replacement: $0.replacement,
                                                   occurrences: $0.occurrences,
                                                   translationBefore: original.translation,
                                                   translationAfter: DemoScript.corrected.translation)
                              }, translation: DemoScript.corrected.translation)
        return id
    }
}
