import Foundation

/// 자막별 진행형 번역 스케줄러 (이 Mac 의 Apple 번역만 씀 — 네트워크 요청 없음).
///
/// 인식 중인 줄 (로컬 처리)
/// - 원문이 바뀔 때마다 `ProgressiveDraft` 로 앞의 안정된 절·문장은 한 번만 번역해 다시 쓰고, 바뀌는 꼬리만 다시
///   번역해 미리보기로 보입니다. 자막당 번역은 한 번에 하나만 돌고(합치기), 끝나면 그때의 최신 상태로 다음 일을 고릅니다.
/// - 미리보기는 더 새 결과로 만든 조합일 때만 바꿉니다. 느린 번역 중에도 이전 문장을 그대로 두어 비거나 깜빡이지 않습니다.
///
/// 최종 줄
/// - 원문이 마지막 가설과 같아도 **언제나 발화 전체를 한 번에 다시 번역**해 권위 번역으로 바꿉니다(`applyTranslation`).
///   미리보기는 최종 줄에 다시 쓰지 않습니다.
/// - Live: 최종 줄에 Live 번역이 없으면 원문 전체로 로컬 보완 번역합니다 (기존과 같음).
///
/// 인식 중인 줄 (Gemini Live)
/// - 원문이 있는데 쓸모 있는 Live 번역 진행이 `livePreviewDelay`(2초) 동안 없으면, 그때부터 같은 진행형 방식으로
///   이 Mac 에서 미리보기를 만듭니다. 마감 시각은 "마지막 번역 진행 뒤 처음 원문이 앞선 때"에서 셉니다. 그 뒤로 원문이
///   자주 와도, 같은 Live 번역이 반복되어도 미루지 않습니다.
/// - 실제로 새 Live 번역이 오면 Live 가 이기고(미리보기와 섞지 않음), 그 전에 요청한 미리보기 결과는 버립니다.
/// - 언어 팩이 없으면 미리보기만 조용히 끄고 Live 는 그대로 둡니다 (실패 표시 없음).
@MainActor
public final class TranslationScheduler {
    /// 시간 원천 (테스트는 수동 시계를 넣습니다).
    public struct Timing: Sendable {
        /// Live 미리보기 마감 (초).
        public var livePreviewDelay: Double
        /// 단조 증가 시각 (초).
        public var now: @Sendable () -> Double
        /// `now` 기준 절대 시각까지 기다림 (취소되면 throw). 작업이 늦게 시작해도 마감이 밀리지 않습니다.
        public var sleepUntil: @Sendable (Double) async throws -> Void

        public init(livePreviewDelay: Double = 2.0,
                    now: @escaping @Sendable () -> Double = Timing.uptime,
                    sleepUntil: @escaping @Sendable (Double) async throws -> Void = {
                        try await Task.sleep(for: .seconds(max(0, $0 - Timing.uptime())))
                    }) {
            self.livePreviewDelay = livePreviewDelay
            self.now = now
            self.sleepUntil = sleepUntil
        }

        @Sendable public static func uptime() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

        public static let standard = Timing()
    }

    /// 진단·근거용 계수 (메모리 전용, 내용 없음).
    public struct Stats: Sendable, Equatable {
        public var previewCalls = 0
        public var previewCharacters = 0
        public var fullCalls = 0
        public var fullCharacters = 0
        public var previewsShown = 0
        public var previewsRejected = 0
        public var livePreviewsStarted = 0
        public var previewsUnavailable = 0
    }

    private enum Work {
        case preview(ProgressiveDraft.Job, nativeSequence: Int)
        case full(revision: Int, text: String)
    }

    private struct Row {
        var draft = ProgressiveDraft()
        var job: Task<Void, Never>?
        var token = 0
        var shownSeq = 0
        /// 지난 번역 실패 뒤 같은 가설로 다시 시도하지 않음.
        var previewBlocked = false
        var needsFull = false
        // Live
        var firstUnmatchedAt: Double?
        var previewActive = false
        var timer: Task<Void, Never>?
    }

    private let store: CaptionStore
    private let translator: TextTranslator
    private let timing: Timing
    private var rows: [UUID: Row] = [:]
    private var generation = 0
    private var seq = 0
    private var nextToken = 0
    /// Live 미리보기에 쓸 언어 팩이 없는 방향 ("en>ko").
    private var unavailable: Set<String> = []
    public private(set) var stats = Stats()

    public init(store: CaptionStore, translator: TextTranslator, timing: Timing = .standard) {
        self.store = store
        self.translator = translator
        self.timing = timing
    }

    public var inFlightCount: Int { rows.values.filter { $0.job != nil }.count }
    /// 대기 중인 Live 미리보기 마감 수 (테스트·진단용).
    public var pendingDeadlines: Int { rows.values.filter { $0.timer != nil }.count }

    /// 자막이 바뀌었을 수 있음 (적용 결과 없이). 기존 호출 방식 호환.
    public func request(_ id: UUID) {
        handle(id, nil)
    }

    /// `CaptionStore.apply` 결과를 받아 필요한 번역 일을 고릅니다.
    public func handle(_ id: UUID, _ result: CaptionStore.ApplyResult?) {
        guard let c = store.caption(id) else {
            drop(id)
            return
        }
        var row = rows[id] ?? Row()
        if c.isFinal {
            row.timer?.cancel()
            row.timer = nil
            row.previewActive = false
            row.firstUnmatchedAt = nil
            let wants = result?.needsTranslation ?? (!c.source.isEmpty && !c.isTranslationCurrent)
            if wants, !c.source.isEmpty, !c.isTranslationCurrent { row.needsFull = true }
            rows[id] = row
            pump(id)
            cleanup(id)
            return
        }
        if rows.count > 64 { sweep() }
        switch c.engine {
        case .local:
            row.draft.mergesPendingUnits = false
            if row.draft.observe(source: c.source, language: c.sourceLanguage) { row.previewBlocked = false }
            rows[id] = row
            pump(id)
        case .live:
            let now = timing.now()
            let progressed = result?.nativeProgress ?? false
            if progressed {
                // 실제로 새 Live 번역: Live 가 이김. 미리보기를 멈추고 마감을 다시 셉니다.
                row.previewActive = false
                row.firstUnmatchedAt = nil
                row.timer?.cancel()
                row.timer = nil
            }
            row.draft.mergesPendingUnits = !row.previewActive
            let sourceMoved = row.draft.observe(source: c.source, language: c.sourceLanguage)
            if sourceMoved { row.previewBlocked = false }
            let sourceChanged = result?.sourceChanged ?? sourceMoved
            if sourceChanged, !c.source.isEmpty, !progressed {
                if row.previewActive {
                    rows[id] = row
                    pump(id)
                    return
                }
                if row.firstUnmatchedAt == nil {
                    row.firstUnmatchedAt = now
                    row.timer?.cancel()
                    row.timer = arm(id, at: now + timing.livePreviewDelay)
                }
            }
            rows[id] = row
        }
    }

    /// 실행 중인 작업과 마감을 모두 취소합니다 (자막 지우기). 늦게 끝난 결과는 적용하지 않습니다.
    public func cancelAll() {
        generation &+= 1
        for row in rows.values {
            row.job?.cancel()
            row.timer?.cancel()
        }
        rows.removeAll()
        unavailable.removeAll()
    }

    /// 엔진이 멈출 때: 미리보기와 마감만 멈춥니다. 최종 줄의 권위 번역은 계속합니다.
    public func stopPreviews() {
        for (id, var row) in rows {
            row.timer?.cancel()
            row.timer = nil
            row.previewActive = false
            row.firstUnmatchedAt = nil
            if !row.needsFull, let job = row.job {
                job.cancel()
                row.job = nil
                row.token = 0
            }
            rows[id] = row
            if row.job == nil, !row.needsFull { rows[id] = nil }
        }
        unavailable.removeAll()
    }

    // MARK: - 내부

    /// 저장소에서 사라진 자막(상한으로 잘림 등)의 상태를 버립니다.
    private func sweep() {
        for id in rows.keys where store.caption(id) == nil { drop(id) }
    }

    private func drop(_ id: UUID) {
        guard let row = rows.removeValue(forKey: id) else { return }
        row.job?.cancel()
        row.timer?.cancel()
    }

    private func arm(_ id: UUID, at deadline: Double) -> Task<Void, Never> {
        let gen = generation
        let timing = self.timing
        return Task { [weak self] in
            do { try await timing.sleepUntil(deadline) } catch { return }
            guard let self, gen == self.generation else { return }
            self.deadlineReached(id)
        }
    }

    private func deadlineReached(_ id: UUID) {
        guard var row = rows[id] else { return }
        row.timer = nil
        guard let c = store.caption(id), !c.isFinal, !c.source.isEmpty, let first = row.firstUnmatchedAt else {
            rows[id] = row
            return
        }
        let due = first + timing.livePreviewDelay
        let now = timing.now()
        if now + 1e-6 < due {
            row.timer = arm(id, at: due)
            rows[id] = row
            return
        }
        row.previewActive = true
        row.firstUnmatchedAt = nil
        stats.livePreviewsStarted += 1
        rows[id] = row
        pump(id)
    }

    private func previewAllowed(_ c: Caption, _ row: Row) -> Bool {
        guard !c.isFinal, !row.previewBlocked else { return false }
        switch c.engine {
        case .local: return true
        case .live: return row.previewActive && !unavailable.contains(Self.pair(c))
        }
    }

    private static func pair(_ c: Caption) -> String { "\(c.sourceLanguage)>\(c.targetLanguage)" }

    /// 자막당 하나만 실행합니다. 끝나면 다시 불려 최신 상태에서 다음 일을 고릅니다.
    private func pump(_ id: UUID) {
        guard var row = rows[id], row.job == nil else { return }
        guard let c = store.caption(id) else { drop(id); return }
        let work: Work
        if row.needsFull {
            guard !c.source.isEmpty, !c.isTranslationCurrent else {
                row.needsFull = false
                rows[id] = row
                cleanup(id)
                return
            }
            work = .full(revision: c.revision, text: c.source)
        } else if previewAllowed(c, row) {
            row.draft.resolveFromCache { nextSeq() }
            rows[id] = row
            refreshPreview(id)
            row = rows[id] ?? row
            guard let job = row.draft.nextJob() else { return }
            row.draft.started(job)
            work = .preview(job, nativeSequence: store.nativeSequence(id))
        } else {
            return
        }

        let from = c.sourceLanguage, to = c.targetLanguage
        let translator = self.translator
        let gen = generation
        nextToken += 1
        let token = nextToken
        let text: String
        switch work {
        case .full(_, let t):
            text = t
            stats.fullCalls += 1
            stats.fullCharacters += t.count
        case .preview(let job, _):
            text = job.text
            stats.previewCalls += 1
            stats.previewCharacters += text.count
        }
        row.token = token
        row.job = Task { [weak self] in
            let result: Result<String, Error>
            do {
                result = .success(try await translator.translate(text, from: from, to: to))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.finish(id: id, token: token, generation: gen, work: work, from: from, to: to, result: result)
        }
        rows[id] = row
    }

    private func nextSeq() -> Int {
        seq += 1
        return seq
    }

    private func finish(id: UUID, token: Int, generation gen: Int, work: Work, from: String, to: String,
                        result: Result<String, Error>) {
        guard gen == generation, var row = rows[id], row.token == token else { return }
        row.job = nil
        row.token = 0
        rows[id] = row
        let c = store.caption(id)
        switch (work, result) {
        case (.full(let revision, _), .success(let text)):
            store.applyTranslation(id: id, revision: revision, text: text)
            row.needsFull = !(store.caption(id)?.isTranslationCurrent ?? true)
                && store.caption(id)?.revision != revision
            rows[id] = row
        case (.full(let revision, _), .failure(let error)):
            // Live: 원문 전체 보완이 실패하면(언어 팩 없음 등) 실패 문구 대신 마지막 Live 번역을 그대로 둡니다.
            if !(error is CancellationError), !store.settleWithNative(id: id, revision: revision) {
                store.markTranslationFailed(id: id, revision: revision, message: Self.describe(error))
            }
            row.needsFull = store.caption(id).map { $0.revision != revision && !$0.isTranslationCurrent } ?? false
            rows[id] = row
        case (.preview(let job, let nativeSequence), .success(let text)):
            // 그사이 언어가 바뀌었으면 (자동 감지) 이 결과는 다른 방향의 번역.
            guard let c, c.sourceLanguage == from, c.targetLanguage == to else { break }
            row.draft.complete(job, translation: text, seq: nextSeq())
            rows[id] = row
            if store.nativeSequence(id) != nativeSequence {
                stats.previewsRejected += 1
            } else {
                refreshPreview(id)
            }
        case (.preview, .failure(let error)):
            row.previewBlocked = true
            rows[id] = row
            if error is CancellationError { break }
            if let c, c.engine == .live {
                // Live: 미리보기는 덤. 언어 팩이 없으면 이 방향의 미리보기만 끄고 Live 를 그대로 둡니다.
                if Self.isPackMissing(error) {
                    unavailable.insert("\(from)>\(to)")
                    stats.previewsUnavailable += 1
                }
            } else if let c, !c.isFinal {
                store.markTranslationFailed(id: id, revision: c.revision, message: Self.describe(error))
            }
        }
        pump(id)
        cleanup(id)
    }

    /// 지금 만들 수 있는 가장 새 조합이 화면보다 새로우면 보입니다.
    private func refreshPreview(_ id: UUID) {
        guard var row = rows[id], let c = store.caption(id), !c.isFinal else { return }
        if c.engine == .live, !row.previewActive { return }
        guard let comp = row.draft.composition(), comp.seq > row.shownSeq else { return }
        if store.applyPreview(id: id, text: comp.text, nativeSequence: store.nativeSequence(id)) {
            stats.previewsShown += 1
        }
        row.shownSeq = comp.seq
        if c.engine == .live { row.firstUnmatchedAt = nil }
        rows[id] = row
    }

    /// 최종 권위 번역까지 끝난 줄의 상태를 버립니다 (메모리 상한).
    private func cleanup(_ id: UUID) {
        guard let row = rows[id], row.job == nil, row.timer == nil, !row.needsFull else { return }
        if let c = store.caption(id), !c.isFinal { return }
        rows[id] = nil
    }

    static func isPackMissing(_ error: Error) -> Bool {
        let text = String(describing: error).lowercased()
        return text.contains("notinstalled") || text.contains("not installed")
    }

    static func describe(_ error: Error) -> String {
        if isPackMissing(error) {
            return L("언어 팩 필요", "Language pack required")
        }
        return L("번역 실패", "Translation failed")
    }
}
