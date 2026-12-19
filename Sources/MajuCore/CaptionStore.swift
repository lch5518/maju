import Foundation
import Observation

/// 메모리 전용 자막 저장소. 디스크에 저장하지 않습니다 (대화 기록·오디오 파일·로그 없음).
///
/// 규칙
/// - 같은 UUID 의 업데이트는 같은 자막을 갱신합니다 (중간 → 최종).
/// - 최종 이후 늦게 도착한 중간 결과는 무시합니다.
/// - 번역은 원문 버전(revision)으로 관리되어 더 오래된 비동기 결과가 새 결과를 덮어쓰지 않습니다.
/// - 교정은 기대 버전이 일치할 때만 원문+번역을 한 번에 적용합니다.
/// - 진행형 미리보기(`applyPreview`)는 인식 중인 줄에 보이기만 하고 번역 버전을 올리지 않습니다. 그래서 최종 결과는
///   원문이 마지막 가설과 같아도 언제나 발화 전체 번역(또는 Live 번역)을 다시 받습니다.
/// - Live 번역은 마지막으로 받은 Live 번역과 비교해 실제로 새로 나온 것만 미리보기를 이깁니다. 같은 Live 번역이
///   반복되어도 미리보기를 이전 Live 번역으로 되돌리지 않습니다.
@MainActor
@Observable
public final class CaptionStore {
    public private(set) var captions: [Caption] = []

    @ObservationIgnored private var index: [UUID: Int] = [:]
    @ObservationIgnored private var engineSources: [UUID: String] = [:]
    /// 줄마다 마지막으로 받은 Live 번역과, 실제로 새로 나온 Live 번역의 순번 (미리보기 펜싱용).
    @ObservationIgnored private var nativeTexts: [UUID: String] = [:]
    @ObservationIgnored private var nativeSeqs: [UUID: Int] = [:]
    /// 마지막으로 실제로 새로 나온 Live 번역이 덮는 원문 (`MeaningText.core`). 그 뒤 원문이 뜻있게 앞섰으면 같은 Live 번역은 오래된 조각.
    @ObservationIgnored private var nativeCovers: [UUID: String] = [:]
    /// 최종 업데이트가 비어 있지 않은 Live 번역을 실어 온 줄 (로컬 보완이 실패했을 때 그 Live 번역으로 마무리할 수 있음).
    @ObservationIgnored private var nativeInFinal: Set<UUID> = []
    @ObservationIgnored public var limit: Int

    public init(limit: Int = 200) {
        self.limit = max(1, limit)
    }

    public struct ApplyResult: Equatable, Sendable {
        public enum Outcome: Equatable, Sendable { case ignored, created, updated, removed }
        public var outcome: Outcome
        public var sourceChanged: Bool
        public var becameFinal: Bool
        /// 로컬 번역(Apple 번역)이 필요한지. 로컬: 원문이 바뀌었거나(미리보기) 최종에 권위 번역이 없음.
        /// Live: 최종인데 Live 번역이 (아직) 없음.
        public var needsTranslation: Bool
        /// Live 번역이 실제로 새로 나왔는지 (글자·숫자가 바뀜. 같은 번역의 반복이나 문장부호만 바뀐 것은 아님).
        public var nativeProgress: Bool = false

        public init(outcome: Outcome, sourceChanged: Bool, becameFinal: Bool, needsTranslation: Bool, nativeProgress: Bool = false) {
            self.outcome = outcome
            self.sourceChanged = sourceChanged
            self.becameFinal = becameFinal
            self.needsTranslation = needsTranslation
            self.nativeProgress = nativeProgress
        }

        static let ignored = ApplyResult(outcome: .ignored, sourceChanged: false, becameFinal: false, needsTranslation: false)
        static let removed = ApplyResult(outcome: .removed, sourceChanged: false, becameFinal: false, needsTranslation: false)
    }

    /// 이 줄에 실제로 새 Live 번역이 온 횟수. 미리보기 요청은 이 값을 기억했다가 바뀌었으면 버립니다.
    public func nativeSequence(_ id: UUID) -> Int { nativeSeqs[id] ?? 0 }

    public func caption(_ id: UUID) -> Caption? {
        index[id].map { captions[$0] }
    }

    public var latest: Caption? { captions.last }

    @discardableResult
    public func apply(_ update: RecognitionUpdate, engine: ProcessingMode, fixedLanguage: String?,
                      pair: LanguagePair = .defaultPair) -> ApplyResult {
        let text = update.source.trimmingCharacters(in: .whitespacesAndNewlines)
        let liveTranslation = update.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = Lang.normalize(reported: update.language, text: text, fixed: fixedLanguage, pair: pair)
        let target = Lang.target(for: language, in: pair)

        guard let i = index[update.id] else {
            if text.isEmpty && (liveTranslation ?? "").isEmpty { return .ignored }
            let hasLive = !(liveTranslation ?? "").isEmpty
            let caption = Caption(
                id: update.id,
                engine: engine,
                createdAt: Date(),
                source: text,
                sourceLanguage: language,
                targetLanguage: target,
                translation: liveTranslation ?? "",
                isFinal: update.isFinal,
                revision: 1,
                translatedRevision: hasLive ? 1 : 0,
                translationStatus: hasLive ? .done : .pending,
                translationOrigin: hasLive ? .native : .none,
                segments: [.text(text)],
                corrections: [],
                correctionState: .none
            )
            captions.append(caption)
            index[update.id] = captions.count - 1
            engineSources[update.id] = text
            if hasLive, let liveTranslation {
                nativeTexts[update.id] = liveTranslation
                nativeSeqs[update.id] = 1
                nativeCovers[update.id] = MeaningText.core(text)
            }
            trim()
            let needs = !text.isEmpty && (engine == .local || (update.isFinal && !hasLive))
            return ApplyResult(outcome: .created, sourceChanged: !text.isEmpty, becameFinal: update.isFinal,
                               needsTranslation: needs, nativeProgress: hasLive)
        }

        var c = captions[i]
        if c.isFinal && !update.isFinal { return .ignored }
        // 빈 최종 결과 = 그 발화의 중간 결과 철회 (LocalKit 의미). 아직 최종이 아닌 행만 지웁니다.
        if update.isFinal && text.isEmpty && (liveTranslation ?? "").isEmpty && !c.isFinal {
            remove(at: i)
            return .removed
        }

        var sourceChanged = false
        if text != engineSources[update.id] || language != c.sourceLanguage || target != c.targetLanguage {
            if text.isEmpty && c.isFinal { return .ignored }
            engineSources[update.id] = text
            c.source = text
            c.sourceLanguage = language
            c.targetLanguage = target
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
        var nativeProgress = false
        // 교정이 적용된 자막은 같은 원문에 대한 늦은 Live 번역으로 되돌리지 않습니다.
        let correctionLocked = c.correctionState == .applied && !sourceChanged
        // 빈 Live 번역은 "아직 없음" — 버전을 올리지 않아 최종 시 로컬 보완 번역이 가능하게 둡니다.
        if update.isFinal, let liveTranslation, !liveTranslation.isEmpty { nativeInFinal.insert(update.id) }
        if let liveTranslation, !correctionLocked, !liveTranslation.isEmpty {
            let id = update.id
            let sourceCore = MeaningText.core(c.source)
            nativeProgress = Self.meaningfullyDifferent(liveTranslation, nativeTexts[id] ?? "")
            nativeTexts[id] = liveTranslation
            if nativeProgress {
                // 실제로 새 Live 번역: 지금 원문을 덮는 것으로 보고 미리보기·로컬 보완보다 우선합니다.
                nativeSeqs[id, default: 0] += 1
                nativeCovers[id] = sourceCore
                if liveTranslation != c.translation || c.translatedRevision != c.revision || c.translationOrigin != .native {
                    c.translation = liveTranslation
                    c.translatedRevision = c.revision
                    c.translationStatus = .done
                    c.translationOrigin = .native
                    translationChanged = true
                }
            } else {
                // 같은 Live 번역의 반복 (브리지는 한쪽만 바뀌어도 누적 원문·번역을 함께 보냄) 또는 문장부호만 바뀐 것.
                // 번역보다 원문이 먼저 없었으면(출력이 입력 전사보다 먼저 옴) 늦게 온 원문은 같은 오디오의 전사로 봅니다.
                if nativeCovers[id]?.isEmpty == true, !sourceCore.isEmpty { nativeCovers[id] = sourceCore }
                let matched = nativeCovers[id] == sourceCore
                switch c.translationOrigin {
                case .native:
                    if liveTranslation != c.translation {
                        c.translation = liveTranslation
                        translationChanged = true
                    }
                    // 원문이 이 번역 뒤로 뜻있게 앞섰으면(오래된 조각) 현재 번역으로 다시 표시하지 않음 → 최종이면 로컬 전체 보완.
                    if matched, c.translatedRevision != c.revision {
                        c.translatedRevision = c.revision
                        c.translationStatus = .done
                        translationChanged = true
                    }
                case .preview, .none:
                    // 미리보기는 오래된 Live 조각으로 되돌리지 않음. 원문과 맞물린 같은 Live 번역의 최종만 Live 로.
                    if matched, c.isFinal {
                        c.translation = liveTranslation
                        c.translatedRevision = c.revision
                        c.translationStatus = .done
                        c.translationOrigin = .native
                        translationChanged = true
                    }
                case .local, .correction:
                    break   // 로컬 전체 번역·교정 결과는 같은 Live 번역의 반복으로 덮지 않음
                }
            }
        }

        if !sourceChanged && !becameFinal && !translationChanged { return .ignored }
        captions[i] = c

        let needs: Bool
        switch engine {
        case .local:
            // 인식 중: 원문이 바뀌면 미리보기. 최종: 원문이 마지막 가설과 같아도 발화 전체를 권위 번역합니다.
            needs = !c.source.isEmpty && (sourceChanged || (c.isFinal && !c.isTranslationCurrent))
        case .live:
            // Live 가 최종 원문에 대한 번역을 (아직) 주지 않았으면 로컬 번역으로 보완합니다.
            // 나중에 Live 번역이 오면 같은 버전으로 덮어씁니다.
            needs = c.isFinal && !c.source.isEmpty && !c.isTranslationCurrent
        }
        return ApplyResult(outcome: .updated, sourceChanged: sourceChanged, becameFinal: becameFinal,
                           needsTranslation: needs, nativeProgress: nativeProgress)
    }

    /// 뜻이 다른지: 문장부호·공백만 바뀐 것은 같고, 숫자 문장부호(1.5/15, −15/15)가 바뀐 것은 다름 (`MeaningText`).
    static func meaningfullyDifferent(_ a: String, _ b: String) -> Bool { MeaningText.differs(a, b) }

    /// Live 줄의 로컬 전체 보완 번역이 실패했을 때(예: 언어 팩 없음): 최종 업데이트가 Live 번역을 실어 왔으면 실패 문구 대신
    /// 그 Live 번역으로 마무리합니다 (진행형 번역 이전과 같은 결과). 최종에 Live 번역이 없었으면(중간 결과의 조각뿐) 실패로 둡니다.
    @discardableResult
    public func settleWithNative(id: UUID, revision: Int) -> Bool {
        guard let i = index[id], nativeInFinal.contains(id), let native = nativeTexts[id], !native.isEmpty else { return false }
        var c = captions[i]
        guard c.engine == .live, c.isFinal, c.revision == revision, !c.isTranslationCurrent,
              c.correctionState != .applied else { return false }
        c.translation = native
        c.translatedRevision = revision
        c.translationStatus = .done
        c.translationOrigin = .native
        captions[i] = c
        return true
    }

    /// 인식 중인 줄에 진행형 미리보기(초안)를 보입니다. 번역 버전(`translatedRevision`)은 올리지 않습니다.
    /// 최종이 되었거나, 교정됐거나, 요청 뒤 실제로 새 Live 번역이 왔으면(`nativeSequence` 가 다름) 적용하지 않습니다.
    @discardableResult
    public func applyPreview(id: UUID, text: String, nativeSequence: Int) -> Bool {
        guard let i = index[id] else { return false }
        var c = captions[i]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !c.isFinal, c.correctionState != .applied,
              (nativeSeqs[id] ?? 0) == nativeSequence else { return false }
        guard trimmed != c.translation || c.translationOrigin != .preview else { return false }
        c.translation = trimmed
        c.translationOrigin = .preview
        c.translationStatus = .pending
        captions[i] = c
        return true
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
        c.translationOrigin = .local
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
        c.translationOrigin = .correction
        c.correctionState = .applied
        captions[i] = c
        return true
    }

    private func remove(at i: Int) {
        let id = captions[i].id
        captions.remove(at: i)
        forget(id)
        index = Dictionary(uniqueKeysWithValues: captions.enumerated().map { ($1.id, $0) })
    }

    /// 주어진 자막만 지웁니다 (예: 표본 자막). 다른 자막의 내용·순서·버전은 그대로 둡니다.
    public func remove(ids: Set<UUID>) {
        guard !ids.isEmpty, captions.contains(where: { ids.contains($0.id) }) else { return }
        captions.removeAll { ids.contains($0.id) }
        for id in ids { forget(id) }
        index = Dictionary(uniqueKeysWithValues: captions.enumerated().map { ($1.id, $0) })
    }

    public func clear() {
        captions.removeAll()
        index.removeAll()
        engineSources.removeAll()
        nativeTexts.removeAll()
        nativeSeqs.removeAll()
        nativeCovers.removeAll()
        nativeInFinal.removeAll()
    }

    private func forget(_ id: UUID) {
        engineSources[id] = nil
        nativeTexts[id] = nil
        nativeSeqs[id] = nil
        nativeCovers[id] = nil
        nativeInFinal.remove(id)
    }

    private func trim() {
        guard captions.count > limit else { return }
        let removed = captions.prefix(captions.count - limit)
        for c in removed { forget(c.id) }
        captions.removeFirst(captions.count - limit)
        index = Dictionary(uniqueKeysWithValues: captions.enumerated().map { ($1.id, $0) })
    }
}
