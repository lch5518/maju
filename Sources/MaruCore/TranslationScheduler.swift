import Foundation

/// 자막별로 합쳐지는(coalescing) 버전 관리 비동기 번역.
/// - 자막당 동시에 하나의 번역만 실행하고, 그 사이 원문이 바뀌면 끝난 뒤 최신 버전을 다시 번역합니다.
/// - 결과는 CaptionStore.applyTranslation 의 버전 검사를 통과할 때만 표시됩니다.
@MainActor
public final class TranslationScheduler {
    private let store: CaptionStore
    private var translator: TextTranslator
    private var inFlight: [UUID: Task<Void, Never>] = [:]
    private var again: Set<UUID> = []

    public init(store: CaptionStore, translator: TextTranslator) {
        self.store = store
        self.translator = translator
    }

    public var inFlightCount: Int { inFlight.count }

    public func request(_ id: UUID) {
        if inFlight[id] != nil {
            again.insert(id)
            return
        }
        guard let c = store.caption(id), !c.source.isEmpty, c.translatedRevision < c.revision else { return }
        let text = c.source, revision = c.revision
        let from = c.sourceLanguage, to = c.targetLanguage
        let translator = self.translator
        inFlight[id] = Task { [weak self] in
            let result: Result<String, Error>
            do {
                result = .success(try await translator.translate(text, from: from, to: to))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.finish(id: id, revision: revision, result: result)
        }
    }

    private func finish(id: UUID, revision: Int, result: Result<String, Error>) {
        inFlight[id] = nil
        switch result {
        case .success(let text):
            store.applyTranslation(id: id, revision: revision, text: text)
        case .failure(let error):
            if !(error is CancellationError) {
                store.markTranslationFailed(id: id, revision: revision, message: Self.describe(error))
            }
        }
        if again.remove(id) != nil { request(id) }
    }

    public func cancelAll() {
        for t in inFlight.values { t.cancel() }
        inFlight.removeAll()
        again.removeAll()
    }

    static func describe(_ error: Error) -> String {
        let text = String(describing: error).lowercased()
        if text.contains("notinstalled") || text.contains("not installed") {
            return "언어 팩 필요"
        }
        return "번역 실패"
    }
}
