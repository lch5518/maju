import Foundation
import Observation

/// 세대(generation)로 차단되는 비차단 사전 교정.
///
/// 흐름 (최종 원문에만 적용)
/// 1. 사전 변형과 일치하는 부분을 찾아 그룹으로 묶음 (후보는 사전의 표준형만)
/// 2. 그룹마다 Gemini Decision 에 제한 문맥(후보가 든 현재 문장만) + 원문 표현 + 후보만 전송
/// 3. 채택된 그룹의 일치 범위만 교체 → Apple 번역으로 로컬 재번역
/// 4. 세대·취소·자막 버전을 다시 확인한 뒤 같은 자막에 원문+번역을 한 번에 적용
///
/// 끄기/범위 축소 시 즉시 세대를 올리고 모든 작업을 취소하므로, 응답이 돌아오거나
/// 재번역 중이던 결과도 적용되지 않습니다. 기권·오류·시간 초과는 원문을 유지합니다.
@MainActor
@Observable
public final class CorrectionCoordinator {
    @ObservationIgnored private let store: CaptionStore
    @ObservationIgnored private var translator: TextTranslator
    @ObservationIgnored private var decider: WordDeciding?
    @ObservationIgnored private var jobs: [UUID: (generation: Int, task: Task<Void, Never>)] = [:]
    @ObservationIgnored public var dictionary: [DictionaryEntry] = []
    @ObservationIgnored public var timeout: Duration = .seconds(8)

    public private(set) var generation = 0
    public private(set) var isEnabled = false
    public private(set) var inFlightCount = 0
    /// 지금까지 적용된 교정 수 (세션 표시용, 메모리 전용).
    public private(set) var appliedCount = 0

    public init(store: CaptionStore, translator: TextTranslator) {
        self.store = store
        self.translator = translator
    }

    public func setDecider(_ decider: WordDeciding?) {
        if decider == nil { cancelAll() }
        self.decider = decider
    }

    public func setEnabled(_ on: Bool) {
        guard on != isEnabled else { return }
        isEnabled = on
        if !on { cancelAll() }
    }

    /// 즉시 차단: 세대를 올리고 진행 중인 모든 Decision/재번역 작업을 취소합니다.
    public func cancelAll() {
        generation &+= 1
        for job in jobs.values { job.task.cancel() }
        for id in jobs.keys {
            if let c = store.caption(id), c.correctionState == .checking {
                store.setCorrectionState(id: id, revision: c.revision, .kept)
            }
        }
        jobs.removeAll()
        inFlightCount = 0
    }

    /// 최종 자막이 확정되면 호출합니다. 네트워크 작업은 백그라운드에서 진행되며 호출자를 막지 않습니다.
    public func finalized(_ id: UUID) {
        guard isEnabled, let decider, let caption = store.caption(id), caption.isFinal else { return }
        if let existing = jobs[id] { existing.task.cancel(); jobs[id] = nil }

        let groups = Array(DictionaryMatcher.groups(in: caption.source, entries: dictionary)
            .prefix(DecisionLimits.maxGroupsPerCaption))
        guard !groups.isEmpty else { return }

        let gen = generation
        let source = caption.source
        let revision = caption.revision
        let from = caption.sourceLanguage
        let to = caption.targetLanguage
        let translationBefore = caption.translation
        // 제한 문맥: 후보가 든 현재 발화의 해당 문장만 (이전 발화 제외).
        let requests = groups.map { g in
            (group: g, context: DictionaryMatcher.boundedContext(source: source, focus: g.ranges.first))
        }
        let translator = self.translator
        let timeout = self.timeout

        store.setCorrectionState(id: id, revision: revision, .checking)
        let task = Task { [weak self] in
            // 1) Decision — 그룹별 병렬, 각각 시간 제한. 실패/기권/잘못된 답은 원문 유지.
            let adopted = await withTaskGroup(of: (Int, String?).self) { tg in
                for (i, req) in requests.enumerated() {
                    tg.addTask {
                        let answer = try? await Self.withTimeout(timeout) {
                            try await decider.choose(context: req.context, original: req.group.original,
                                                     replacements: req.group.candidates)
                        }
                        guard let picked = answer,
                              req.group.candidates.contains(picked) else { return (i, nil) }
                        return (i, picked)
                    }
                }
                var picks: [Int: String] = [:]
                for await (i, pick) in tg { if let pick { picks[i] = pick } }
                return picks
            }
            guard let self, self.isCurrent(gen, id) else { return }
            if adopted.isEmpty {
                self.finishJob(id, gen: gen) { $0.store.setCorrectionState(id: id, revision: revision, .kept) }
                return
            }
            let adoptions = adopted.keys.sorted().map { (group: requests[$0].group, replacement: adopted[$0]!) }
            let applied = DictionaryMatcher.applying(adoptions, to: source)

            // 2) 로컬 재번역 (네트워크 없음). 실패하면 원문 유지.
            let translated: String
            do {
                translated = try await translator.translate(applied.source, from: from, to: to)
            } catch {
                if self.isCurrent(gen, id) {
                    self.finishJob(id, gen: gen) { $0.store.setCorrectionState(id: id, revision: revision, .kept) }
                }
                return
            }

            // 3) 재번역 중에 꺼졌거나 원문이 바뀌었으면 버림. 아니면 원자적으로 적용.
            guard self.isCurrent(gen, id) else { return }
            // 교정 전 번역: 그사이 이 원문 버전의 권위 번역이 끝났으면 그것 (미리보기 초안이 아니라).
            let current = self.store.caption(id)
            let before = current.flatMap { $0.revision == revision && $0.isTranslationCurrent ? $0.translation : nil }
                ?? translationBefore
            let records = applied.corrections.map {
                CorrectionRecord(id: $0.id, original: $0.original, replacement: $0.replacement,
                                 occurrences: $0.occurrences, translationBefore: before,
                                 translationAfter: translated)
            }
            self.finishJob(id, gen: gen) { me in
                if me.store.applyCorrection(id: id, expectedRevision: revision, source: applied.source,
                                            segments: applied.segments, records: records, translation: translated) {
                    me.appliedCount += 1
                } else {
                    me.store.setCorrectionState(id: id, revision: revision, .kept)
                }
            }
        }
        jobs[id] = (gen, task)
        inFlightCount = jobs.count
    }

    private func isCurrent(_ gen: Int, _ id: UUID) -> Bool {
        !Task.isCancelled && isEnabled && decider != nil && gen == generation && jobs[id]?.generation == gen
    }

    private func finishJob(_ id: UUID, gen: Int, _ body: (CorrectionCoordinator) -> Void) {
        guard jobs[id]?.generation == gen else { return }
        jobs[id] = nil
        inFlightCount = jobs.count
        body(self)
    }

    nonisolated static func withTimeout<T: Sendable>(_ limit: Duration,
                                                     _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await op() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw CancellationError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}
