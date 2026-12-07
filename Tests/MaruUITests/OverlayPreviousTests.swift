import AppKit
import Foundation
@testable import Maru
import MaruCore
import SwiftUI
import Testing

@MainActor
private func finished(_ store: CaptionStore, _ source: String, _ language: String, _ translation: String) -> Caption {
    let id = UUID()
    store.apply(.init(id: id, source: source, language: language, isFinal: true), engine: .local, fixedLanguage: nil)
    store.applyTranslation(id: id, revision: 1, text: translation)
    return store.caption(id)!
}

@MainActor
@Suite("자막 창 이전 번역 줄")
struct OverlayPreviousLineTests {
    @Test("말한 쪽 + 끝난 번역. VoiceOver 는 '이전 번역', 방향, 전체 번역, 교정 건수")
    func presentation() throws {
        let store = CaptionStore()
        SampleCaptions.load(into: store)
        let corrected = try #require(store.captions.first { $0.correctionState == .applied })
        let p = PreviousTranslationPresentation(corrected)
        #expect(p.speaker == "한국어")
        #expect(p.translation == DemoScript.corrected.translation)
        #expect(p.accessibilityLabel == "이전 번역, 한국어 → 영어, \(DemoScript.corrected.translation), 사전 교정 1건")

        let plain = PreviousTranslationPresentation(finished(store, "Yes.", "en", "  네.\n"))
        #expect(plain.speaker == "영어")
        #expect(plain.translation == "네.")
        #expect(plain.accessibilityLabel == "이전 번역, 영어 → 한국어, 네.")
    }

    @Test("표본 자막: 위쪽에 마지막 최종 번역, 크게는 인식 중인 지금 자막")
    func samples() throws {
        let store = CaptionStore()
        SampleCaptions.load(into: store)
        let shown = OverlayCaptions.select(store.captions)
        let question = DemoScript.lines[2].steps.last!
        #expect(shown.previous?.translation == question.translation)
        #expect(shown.active.count == 1)
        #expect(shown.current?.isFinal == false)
    }

    @Test("빠른 차례 표본: 바로 앞 영어 차례가 아직 번역 중이라 작은 줄은 비고, 그 차례와 번역 대기 중인 긴 한국어 차례가 크게")
    func rapidTurnSamples() throws {
        let store = CaptionStore()
        let ids = SampleCaptions.loadRapidTurns(into: store)
        #expect(ids.count == 4)
        let shown = OverlayCaptions.select(store.captions)
        #expect(shown.previous == nil)                       // 두 차례 전의 교정된 한국어 차례는 남기지 않음
        #expect(shown.active.map(\.sourceLanguage) == ["en", "ko"])
        let streaming = try #require(shown.active.first)
        #expect(!streaming.isFinal && !streaming.translation.isEmpty)
        let current = try #require(shown.current)
        #expect(CaptionPresentation(current).isPlaceholder)
        #expect(CaptionPresentation(current).stage == .listening)
        #expect(current.source == DemoScript.lines[3].steps.last!.source)
    }

    @Test("늦은 번역 표본: 세 차례 전의 '감사합니다.' 는 작은 줄에 남지 않고, 진행 중인 바로 앞 차례와 지금 차례가 크게")
    func lateTurnSamples() throws {
        let store = CaptionStore()
        let ids = SampleCaptions.loadLateTurns(into: store)
        #expect(ids.count == 4)
        #expect(store.captions.first?.translation == "감사합니다.")
        #expect(store.captions.first?.hasFinishedTranslation == true)
        #expect(CaptionPresentation(store.captions[1]).stage == .failed("번역 실패"))
        let shown = OverlayCaptions.select(store.captions)
        #expect(shown.previous == nil)
        #expect(shown.active.map(\.id) == Array(store.captions.suffix(2).map(\.id)))
        #expect(shown.active.allSatisfy { !$0.isFinal && !$0.translation.isEmpty })
    }

    @Test("글자 크기: 지금 번역의 0.6배 이하, 13pt 이상, 자막 창 배율을 따름")
    func size() {
        var last: CGFloat = 0
        for scale in stride(from: AppModel.scaleRange.lowerBound, through: AppModel.scaleRange.upperBound, by: AppModel.scaleStep) {
            let previous = CaptionMetrics.overlayPreviousSize(scale: scale)
            #expect(previous >= 13)
            #expect(previous <= CaptionMetrics.overlayTranslationSize(scale: scale) * 0.6 + 0.5)
            #expect(previous >= last)
            last = previous
        }
        #expect(CaptionMetrics.overlayPreviousSize(scale: 2) > CaptionMetrics.overlayPreviousSize(scale: 1))
    }

    @Test("좁은 창의 아주 긴 번역도 한 줄: 높이가 짧은 번역과 같고 두 줄 높이보다 낮음")
    func singleLineWhenNarrow() {
        let store = CaptionStore()
        let short = finished(store, "네.", "ko", "Yes.")
        let long = finished(store, "Long", "en", String(repeating: "데이터 확인까지 하면 세 시간 정도 걸렸습니다. ", count: 12))
        func height(_ c: Caption, width: CGFloat, size: CGFloat) -> CGFloat {
            NSHostingView(rootView: PreviousTranslationLine(caption: c, size: size).frame(width: width)).fittingSize.height
        }
        for scale in [0.7, 1.0, 2.0] {
            let size = CaptionMetrics.overlayPreviousSize(scale: scale)
            for width: CGFloat in [260, 432] {   // 432 = 자막 창 최소 폭 460 − 안쪽 여백
                let h = height(long, width: width, size: size)
                #expect(h == height(short, width: width, size: size))
                #expect(h < size * 2)
            }
        }
    }

    @Test("--demo-rapid-turns: --ui-demo 와 함께일 때만, 빠른 차례 표본을 메모리에 넣고 표본 지우기로 모두 지움")
    func rapidTurnsDemo() {
        #expect(LaunchOptions.parse(["Maru", "--demo-rapid-turns"]).demo == nil)
        #expect(LaunchOptions.parse(["Maru", "--ui-demo"]).demo?.rapidTurns == false)
        let options = LaunchOptions.parse(["Maru", "--ui-demo", "--demo-rapid-turns", "--demo-overlay"])
        #expect(options.demo?.rapidTurns == true)
        let saved = Preferences.store
        Preferences.store = .volatile(Preferences.seed(for: options.demo!))
        defer { Preferences.store = saved }
        let model = AppModel(options: options)
        #expect(model.showsSampleNotice)
        #expect(OverlayCaptions.select(model.session.store.captions).active.count == 2)
        model.clearSampleCaptions()
        #expect(model.session.store.captions.isEmpty)
        #expect(OverlayCaptions.select(model.session.store.captions) == OverlayCaptions())
    }

    @Test("--demo-late-turns: --ui-demo 와 함께일 때만, 늦은 번역 표본을 메모리에 넣고 표본 지우기로 모두 지움")
    func lateTurnsDemo() {
        #expect(LaunchOptions.parse(["Maru", "--demo-late-turns"]).demo == nil)
        #expect(LaunchOptions.parse(["Maru", "--ui-demo"]).demo?.lateTurns == false)
        let options = LaunchOptions.parse(["Maru", "--ui-demo", "--demo-late-turns", "--demo-overlay"])
        #expect(options.demo?.lateTurns == true)
        let saved = Preferences.store
        Preferences.store = .volatile(Preferences.seed(for: options.demo!))
        defer { Preferences.store = saved }
        let model = AppModel(options: options)
        #expect(model.showsSampleNotice)
        #expect(model.session.store.captions.first?.translation == "감사합니다.")
        #expect(OverlayCaptions.select(model.session.store.captions).previous == nil)
        model.clearSampleCaptions()
        #expect(model.session.store.captions.isEmpty)
    }
}
