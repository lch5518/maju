import Foundation
import Observation

/// 메모리 전용 자막 저장소. 디스크에 저장하지 않습니다 (대화 기록·오디오 파일·로그 없음).
///
/// 규칙
/// - 같은 UUID 의 업데이트는 같은 자막을 갱신합니다 (중간 → 최종).
/// - 최종 이후 늦게 도착한 중간 결과는 무시합니다.
/// - 번역은 원문 버전(revision)으로 관리되어 더 오래된 비동기 결과가 새 결과를 덮어쓰지 않습니다.
/// - 교정은 기대 버전이 일치할 때만 원문+번역을 한 번에 적용합니다.
@MainActor
@Observable
public final class CaptionStore {
    public private(set) var captions: [Caption] = []

    @ObservationIgnored private var index: [UUID: Int] = [:]
    @ObservationIgnored private var engineSources: [UUID: String] = [:]
    @ObservationIgnored public var limit: Int

    public init(limit: Int = 200) {
        self.limit = max(1, limit)
    }

    public struct ApplyResult: Equatable, Sendable {
        public enum Outcome: Equatable, Sendable { case ignored, created, updated, removed }
        public var outcome: Outcome
        public var sourceChanged: Bool
        public var becameFinal: Bool
        /// 로컬 번역(Apple 번역)이 필요한지.
        public var needsTranslation: Bool

        static let ignored = ApplyResult(outcome: .ignored, sourceChanged: false, becameFinal: false, needsTranslation: false)
        static let removed = ApplyResult(outcome: .removed, sourceChanged: false, becameFinal: false, needsTranslation: false)
    }

    public func caption(_ id: UUID) -> Caption? {
        index[id].map { captions[$0] }
    }

    public var latest: Caption? { captions.last }

    @discardableResult
    public func apply(_ update: RecognitionUpdate, engine: ProcessingMode, fixedLanguage: String?) -> ApplyResult {
        let text = update.source.trimmingCharacters(in: .whitespacesAndNewlines)
        let liveTranslation = update.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = Lang.normalize(reported: update.language, text: text, fixed: fixedLanguage)

        guard let i = index[update.id] else {
            if text.isEmpty && (liveTranslation ?? "").isEmpty { return .ignored }
            let hasLive = !(liveTranslation ?? "").isEmpty
            let caption = Caption(
                id: update.id,
                engine: engine,
                createdAt: Date(),
                source: text,
                sourceLanguage: language,
                translation: liveTranslation ?? "",
                isFinal: update.isFinal,
                revision: 1,
                translatedRevision: hasLive ? 1 : 0,
                translationStatus: hasLive ? .done : .pending,
                segments: [.text(text)],
                corrections: [],
                correctionState: .none
            )
            captions.append(caption)
            index[update.id] = captions.count - 1
            engineSources[update.id] = text
            trim()
            let needs = !text.isEmpty && (engine == .local || (update.isFinal && !hasLive))
            return ApplyResult(outcome: .created, sourceChanged: true, becameFinal: update.isFinal, needsTranslation: needs)
        }

        var c = captions[i]
        if c.isFinal && !update.isFinal { return .ignored }
        // 빈 최종 결과 = 그 발화의 중간 결과 철회 (LocalKit 의미). 아직 최종이 아닌 행만 지웁니다.
        if update.isFinal && text.isEmpty && (liveTranslation ?? "").isEmpty && !c.isFinal {
            remove(at: i)
            return .removed
        }

        var sourceChanged = false
        if text != engineSources[update.id] || language != c.sourceLanguage {
            if text.isEmpty && c.isFinal { return .ignored }
            engineSources[update.id] = text
            c.source = text
            c.sourceLanguage = language
            c.revision += 1
            c.segments = [.text(text)]
            c.corrections = []
            c.correctionState = .none
            c.translationStatus = .pending
            sourceChanged = true
        }

        let becameFinal = update.isFinal && !c.isFinal
        c.isFinal = c.isFinal || update.isFinal

        var translationChanged = false
        // 교정이 적용된 자막은 같은 원문에 대한 늦은 Live 번역으로 되돌리지 않습니다.
        let correctionLocked = c.correctionState == .applied && !sourceChanged
        // 빈 Live 번역은 "아직 없음" — 버전을 올리지 않아 최종 시 로컬 보완 번역이 가능하게 둡니다.
        if let liveTranslation, !correctionLocked, !liveTranslation.isEmpty {
            if liveTranslation != c.translation || c.translatedRevision != c.revision {
                c.translation = liveTranslation
                c.translatedRevision = c.revision
                c.translationStatus = .done
                translationChanged = true
            }
        }

        if !sourceChanged && !becameFinal && !translationChanged { return .ignored }
        captions[i] = c

        let needs: Bool
        switch engine {
        case .local:
            needs = sourceChanged && !c.source.isEmpty
        case .live:
            // Live 가 최종 원문에 대한 번역을 (아직) 주지 않았으면 로컬 번역으로 보완합니다.
            // 나중에 Live 번역이 오면 같은 버전으로 덮어씁니다.
            needs = c.isFinal && !c.source.isEmpty && !c.isTranslationCurrent
        }
        return ApplyResult(outcome: .updated, sourceChanged: sourceChanged, becameFinal: becameFinal, needsTranslation: needs)
    }

    /// 버전이 더 새로운 번역만 적용합니다.
    @discardableResult
    public func applyTranslation(id: UUID, revision: Int, text: String) -> Bool {
        guard let i = index[id] else { return false }
        var c = captions[i]
        guard revision > c.translatedRevision, revision <= c.revision else { return false }
        // 최종 자막에는 최종 원문 버전의 번역만 표시 (늦게 끝난 중간 결과 번역으로 최종을 오염시키지 않음).
        if c.isFinal && revision != c.revision { return false }
        c.translation = text
        c.translatedRevision = revision
        c.translationStatus = revision == c.revision ? .done : .pending
        captions[i] = c
        return true
    }

    public func markTranslationFailed(id: UUID, revision: Int, message: String) {
        guard let i = index[id] else { return }
        var c = captions[i]
        guard c.revision == revision, c.translatedRevision < revision else { return }
        c.translationStatus = .failed(message)
        captions[i] = c
    }

    @discardableResult
    public func setCorrectionState(id: UUID, revision: Int, _ state: CorrectionState) -> Bool {
        guard let i = index[id], captions[i].revision == revision else { return false }
        captions[i].correctionState = state
        return true
    }

    /// 교정 결과(원문+번역)를 같은 자막에 한 번에 적용합니다. 기대 버전이 다르면 아무것도 바꾸지 않습니다.
    @discardableResult
    public func applyCorrection(id: UUID, expectedRevision: Int, source: String, segments: [SourceSegment],
                                records: [CorrectionRecord], translation: String) -> Bool {
        guard let i = index[id] else { return false }
        var c = captions[i]
        guard c.revision == expectedRevision, c.isFinal else { return false }
        c.source = source
        c.segments = segments
        c.corrections = records
        c.revision += 1
        c.translation = translation
        c.translatedRevision = c.revision
        c.translationStatus = .done
        c.correctionState = .applied
        captions[i] = c
        return true
    }

    private func remove(at i: Int) {
        let id = captions[i].id
        captions.remove(at: i)
        engineSources[id] = nil
        index = Dictionary(uniqueKeysWithValues: captions.enumerated().map { ($1.id, $0) })
    }

    /// 주어진 자막만 지웁니다 (예: 표본 자막). 다른 자막의 내용·순서·버전은 그대로 둡니다.
    public func remove(ids: Set<UUID>) {
        guard !ids.isEmpty, captions.contains(where: { ids.contains($0.id) }) else { return }
        captions.removeAll { ids.contains($0.id) }
        for id in ids { engineSources[id] = nil }
        index = Dictionary(uniqueKeysWithValues: captions.enumerated().map { ($1.id, $0) })
    }

    public func clear() {
        captions.removeAll()
        index.removeAll()
        engineSources.removeAll()
    }

    private func trim() {
        guard captions.count > limit else { return }
        let removed = captions.prefix(captions.count - limit)
        for c in removed { engineSources[c.id] = nil }
        captions.removeFirst(captions.count - limit)
        index = Dictionary(uniqueKeysWithValues: captions.enumerated().map { ($1.id, $0) })
    }
}
