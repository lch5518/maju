import AppKit
import Foundation
@testable import Maju
import MajuCore
import SwiftUI
import Testing

@MainActor
private func caption(_ store: CaptionStore, source: String, language: String, final: Bool,
                     translation: String? = nil) -> Caption {
    let id = UUID()
    store.apply(.init(id: id, source: source, language: language, isFinal: final), engine: .local, fixedLanguage: nil)
    if let translation { store.applyTranslation(id: id, revision: 1, text: translation) }
    return store.caption(id)!
}

@MainActor
@Suite("자막 표현")
struct CaptionPresentationTests {
    @Test("인식 중: 같은 글자 크기·자리에서 원문 뒤에 '인식 중'만 붙음")
    func listening() {
        let store = CaptionStore()
        let c = caption(store, source: "Great, so the", language: "en", final: false, translation: "좋아요, 그럼")
        let p = CaptionPresentation(c)
        #expect(p.stage == .listening)
        #expect(p.stateLabel == "인식 중")
        #expect(p.translation == "좋아요, 그럼")
        #expect(!p.isPlaceholder)
        #expect(p.direction == "영어 → 한국어")
        #expect(p.speaker == "영어")
    }

    @Test("최종 + 번역 완료: 상태 문구 없음")
    func final() {
        let store = CaptionStore()
        let c = caption(store, source: "네.", language: "ko", final: true, translation: "Yes.")
        let p = CaptionPresentation(c)
        #expect(p.stage == .final)
        #expect(p.stateLabel == nil)
        #expect(p.direction == "한국어 → 영어")
    }

    @Test("최종인데 번역이 아직 없으면 자리 표시 문구로 줄 높이를 지킴")
    func translating() {
        let store = CaptionStore()
        let c = caption(store, source: "Hello.", language: "en", final: true)
        let p = CaptionPresentation(c)
        #expect(p.stage == .translating)
        #expect(p.isPlaceholder)
        #expect(p.translation == "번역 중…")
    }

    @Test("중간 결과 번역이 남아 있어도 최종 번역 실패는 실패로 표시 (이전 번역을 최종처럼 보이지 않음)")
    func failed() {
        let store = CaptionStore()
        let id = UUID()
        store.apply(.init(id: id, source: "Hello", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: id, revision: 1, text: "안녕")
        store.apply(.init(id: id, source: "Hello there.", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        store.markTranslationFailed(id: id, revision: 2, message: "언어 팩 없음")
        let p = CaptionPresentation(store.caption(id)!)
        #expect(p.stage == .failed("언어 팩 없음"))
        #expect(p.isPlaceholder)
        #expect(p.translation.contains("언어 팩 없음"))
        #expect(!p.translation.contains("안녕"))
    }

    @Test("진행형 미리보기: 인식 중에는 미리보기 문장, 원문이 같은 최종은 전체 번역 전까지 미리보기 + '번역 갱신 중' (빈칸 없음)")
    func progressivePreview() {
        let store = CaptionStore()
        let id = UUID()
        let text = "Good morning everyone. Thanks for joining."
        store.apply(.init(id: id, source: text, language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        #expect(store.applyPreview(id: id, text: "좋은 아침입니다. 참석해 주셔서 감사합니다.", nativeSequence: 0))
        var p = CaptionPresentation(store.caption(id)!)
        #expect(p.stage == .listening && p.translation == "좋은 아침입니다. 참석해 주셔서 감사합니다." && !p.isPlaceholder)
        store.apply(.init(id: id, source: text, language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        p = CaptionPresentation(store.caption(id)!)
        #expect(p.stage == .translating)
        #expect(p.stateLabel == "번역 갱신 중")
        #expect(p.translation == "좋은 아침입니다. 참석해 주셔서 감사합니다." && !p.isPlaceholder)
        #expect(!store.applyPreview(id: id, text: "늦은 미리보기", nativeSequence: 0))
        store.applyTranslation(id: id, revision: store.caption(id)!.revision, text: "여러분 좋은 아침입니다. 참석해 주셔서 감사합니다.")
        p = CaptionPresentation(store.caption(id)!)
        #expect(p.stage == .final && p.stateLabel == nil)
        #expect(p.translation == "여러분 좋은 아침입니다. 참석해 주셔서 감사합니다.")
    }

    @Test("표본 자막: 교정 1건이 버튼 수와 VoiceOver 문장에 나타남")
    func corrected() {
        let store = CaptionStore()
        SampleCaptions.load(into: store)
        let corrected = store.captions.first { $0.correctionState == .applied }!
        let p = CaptionPresentation(corrected)
        #expect(p.correctionCount == 1)
        #expect(corrected.translation == DemoScript.corrected.translation)
        #expect(corrected.source == DemoScript.corrected.source)
        #expect(p.accessibilitySummary.contains("사전 교정 1건"))
        #expect(store.captions.filter { !$0.isFinal }.count == 1)
    }
}

@MainActor
@Suite("범위 표시")
struct ScopeTextTests {
    @Test("② 문구는 개인정보 한 문장에 그대로 들어감 (번호 없이 이름: 문구)")
    func scopeTwo() {
        let line = ScopeText.line(.localWithDecision)
        #expect(line == "로컬 + Gemini 교정: 음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송")
        #expect(line.hasSuffix(NetworkScope.localWithDecision.detail))
        #expect(!line.contains("②"))
    }

    @Test("범위마다 전송 내용 설명이 서로 다르고, 완전 로컬은 전송 없음")
    func sent() {
        #expect(Set(NetworkScope.allCases.map(ScopeText.sent)).count == 4)
        #expect(ScopeText.sent(.localOnly).hasPrefix("전송: 없음"))
    }

    @Test("네 범위 모두 서로 다른 한 줄")
    func four() {
        #expect(Set(NetworkScope.allCases.map(ScopeText.line)).count == 4)
    }

    @Test("방향 이름은 한국어로, 셋이 서로 다름")
    func directionTitles() {
        #expect(DirectionChoice.title(.auto) == "자동 감지")
        #expect(DirectionChoice.title(.enToKo) == "영어 → 한국어")
        #expect(DirectionChoice.title(.koToEn) == "한국어 → 영어")
        #expect(Set(Direction.allCases.map(DirectionChoice.shortcut)) == ["⌘1", "⌘2", "⌘3"])
        // 좁은 창의 줄인 이름도 셋이 서로 다름.
        #expect(Set(Direction.allCases.map(DirectionChoice.shortTitle)) == ["자동", "영 → 한", "한 → 영"])
    }

    @Test("상태 이름: 데모에서는 실행 중 상태에 (데모)가 붙음. 시작/정지 이름은 모든 창에서 같음")
    func stateTitles() {
        #expect(SessionStatus.title(.idle, demo: false) == "대기")
        #expect(SessionStatus.title(.running, demo: false) == "통역 중")
        #expect(SessionStatus.title(.running, demo: true) == "통역 중 (데모)")
        #expect(StartStopButton.title(.idle) == "통역 시작")
        #expect(StartStopButton.title(.running) == "통역 정지")
    }
}

@Suite("자막 크기와 배치")
struct MetricsTests {
    @Test("번역 글자 크기: 창 너비에 따라 22–40 사이, 배율을 곱함")
    func translationSize() {
        #expect(CaptionMetrics.translationSize(width: 300, scale: 1) == 22)
        #expect(CaptionMetrics.translationSize(width: 3000, scale: 1) == 40)
        let narrow = CaptionMetrics.translationSize(width: 520, scale: 1)
        let wide = CaptionMetrics.translationSize(width: 1300, scale: 1)
        #expect(narrow < wide)
        #expect(CaptionMetrics.translationSize(width: 980, scale: 1.5) > CaptionMetrics.translationSize(width: 980, scale: 1))
    }

    @Test("원문은 번역보다 작고 13pt 이상")
    func sourceSize() {
        for t in stride(from: 15.0, through: 80.0, by: 5.0) {
            let s = CaptionMetrics.sourceSize(translation: t)
            #expect(s >= 13)
            #expect(s < t || t <= 15)
        }
    }

    @Test("배치 구분 기준")
    func layoutClass() {
        #expect(LayoutClass.forWidth(520) == .compact)
        #expect(LayoutClass.forWidth(980) == .regular)
        #expect(LayoutClass.forWidth(1320) == .wide)
    }

    @Test("글자 배율은 0.7–2.0, 0.1 단위")
    @MainActor
    func clamp() {
        #expect(AppModel.clampScale(0.1) == 0.7)
        #expect(AppModel.clampScale(5) == 2.0)
        #expect(AppModel.clampScale(1.04) == 1.0)
        #expect(AppModel.clampScale(1.26) == 1.3)
    }
}

@Suite("새 자막 따라가기")
struct ScrollFollowTests {
    typealias M = ScrollFollow.Metrics

    @Test("맨 아래에서 내용이 길어지면 따라가기를 유지하고 다시 맨 아래로 붙임")
    func growthKeepsFollowing() {
        let old = M(offset: 400, content: 1000, container: 600)
        let grown = M(offset: 400, content: 1180, container: 600) // 새 자막: 위치는 그대로, 내용만 늘어남
        #expect(!grown.atBottom)
        let next = ScrollFollow.next(following: true, old: old, new: grown)
        #expect(next.following)
        #expect(next.scrollToBottom)
    }

    @Test("읽는 사람이 위로 올리면 따라가기 해제, 그 뒤 새 자막이 와도 끌어내리지 않음")
    func userScrollUpStops() {
        let bottom = M(offset: 400, content: 1000, container: 600)
        let up = M(offset: 120, content: 1000, container: 600)
        let afterUp = ScrollFollow.next(following: true, old: bottom, new: up)
        #expect(!afterUp.following)
        #expect(!afterUp.scrollToBottom)
        let grown = M(offset: 120, content: 1300, container: 600)
        let afterGrowth = ScrollFollow.next(following: afterUp.following, old: up, new: grown)
        #expect(!afterGrowth.following)
        #expect(!afterGrowth.scrollToBottom)
    }

    @Test("맨 아래로 다시 내리면(또는 '최신 자막으로') 따라가기 재개")
    func returnToBottomResumes() {
        let up = M(offset: 120, content: 1300, container: 600)
        let bottom = M(offset: 700, content: 1300, container: 600)
        #expect(ScrollFollow.next(following: false, old: up, new: bottom).following)
    }

    @Test("창 높이를 줄여도 따라가기는 유지 (내용 위치만 다시 맞춤)")
    func resizeKeepsFollowing() {
        let old = M(offset: 400, content: 1000, container: 600)
        let resized = M(offset: 400, content: 1000, container: 420)
        let next = ScrollFollow.next(following: true, old: old, new: resized)
        #expect(next.following)
        #expect(next.scrollToBottom)
    }

    @Test("내용이 창보다 짧으면 맨 아래로 봄")
    func shortContent() {
        #expect(M(offset: 0, content: 200, container: 600).atBottom)
    }
}

/// 자막 창 맑은 유리(흐림 층 + 불투명 밝은 글자)의 규칙. 유리 자체의 굴절·흐림은 빼고 흐림 층만으로 계산한 보수적인 값입니다
/// (실제 화면에서는 유리가 바탕을 조금 더 어둡게 해서 대비가 더 높게 나옵니다. docs/UI-REVIEW.md §3.7).
@Suite("자막 창 맑은 유리")
struct ClearGlassTests {
    private static func luminance(_ color: Color) -> (l: Double, alpha: Double) {
        let c = NSColor(color).usingColorSpace(.sRGB)!
        func lin(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
        return (0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent),
                Double(c.alphaComponent))
    }

    /// 순백 바탕 위에 검정 흐림 층을 깐 바탕의 상대 휘도.
    private static func dimmedWhite(_ dim: Double) -> Double {
        let v = 1 - dim
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    private static func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    @Test("맑은 유리 위 글자색은 모두 불투명 (뒤 화면 색이 글자에 섞이지 않음), 테가 있음")
    func opaqueInk() {
        for increased in [false, true] {
            let ink = CaptionInk.clearGlass(increasedContrast: increased)
            for color in [ink.text, ink.secondary, ink.accent, ink.danger] {
                #expect(Self.luminance(color).alpha == 1)
            }
            #expect(ink.halo != nil)
        }
        #expect(CaptionInk.standard.halo == nil)
    }

    @Test("배경 투명도: 기본 80%(흐림 층 20%)는 이전 기본 70%보다 맑고, 높을수록 흐림 층만 옅어짐 (30–95%·5% 단위·잘못된 저장값)")
    func transparency() {
        typealias B = OverlayBackground
        #expect(B.defaultTransparency == 0.8)
        #expect(B.dimming(transparency: B.defaultTransparency, increasedContrast: false) == 0.2)
        let dims = stride(from: 30, through: 95, by: 5).map { B.dimming(transparency: Double($0) / 100, increasedContrast: false) }
        #expect(dims.count == 14 && dims.first == 0.7 && dims.last == 0.05)
        #expect(zip(dims, dims.dropFirst()).allSatisfy { $0 > $1 })
        #expect(B.clamp(0.05) == 0.3 && B.clamp(1.4) == 0.95 && B.clamp(0.72) == 0.7 && B.clamp(.nan) == B.defaultTransparency)
        // 저장값 없음(0) → 새 기본값. 직접 고른 값은 예전 기본 70% 를 포함해 그대로.
        #expect(B.stored(0) == B.defaultTransparency && B.stored(5) == 0.95 && B.stored(0.55) == 0.55 && B.stored(0.7) == 0.7)
        #expect(B.percent(0.8) == "80%" && B.percent(0.95) == "95%" && B.percent(0.55) == "55%")
    }

    @Test("대비 높이기: 어느 투명도에서도 흐림 층 62% 이상, 순백 바탕 위 원문(작은 글자)까지 테 없이 4.5:1 이상")
    func increasedContrastFloor() {
        let ink = CaptionInk.clearGlass(increasedContrast: true)
        for percent in stride(from: 30, through: 95, by: 5) {
            let dim = OverlayBackground.dimming(transparency: Double(percent) / 100, increasedContrast: true)
            // 바탕이 비쳐 보일 만큼만 (불투명하지 않음).
            #expect(dim >= 0.62 && dim <= 0.7)
            let bg = Self.dimmedWhite(dim)
            #expect(Self.ratio(Self.luminance(ink.text).l, bg) >= 4.5)
            #expect(Self.ratio(Self.luminance(ink.secondary).l, bg) >= 4.5)
        }
    }
}

@Suite("Dock 재열기와 메뉴 막대 아이콘")
struct DockAndMenuBarTests {
    @Test("Dock 아이콘 클릭 시 메인 창이 닫혀 있거나 최소화·숨김 상태면(자막 창만 떠 있어도) 메인 창을 염")
    func dockReopenRules() {
        // 창이 모두 닫힘
        #expect(MainWindowReopen.shouldRevealMain(mainWindowExists: false, mainWindowVisible: false, mainWindowMiniaturized: false, hasVisibleWindows: false))
        // 메인 창은 닫혔지만 자막 창만 열려 있어 hasVisibleWindows == true 인 경우
        #expect(MainWindowReopen.shouldRevealMain(mainWindowExists: false, mainWindowVisible: false, mainWindowMiniaturized: false, hasVisibleWindows: true))
        #expect(MainWindowReopen.shouldRevealMain(mainWindowExists: true, mainWindowVisible: false, mainWindowMiniaturized: false, hasVisibleWindows: true))
        // 메인 창이 Dock 으로 최소화되어 있는 경우
        #expect(MainWindowReopen.shouldRevealMain(mainWindowExists: true, mainWindowVisible: false, mainWindowMiniaturized: true, hasVisibleWindows: false))
        #expect(MainWindowReopen.shouldRevealMain(mainWindowExists: true, mainWindowVisible: true, mainWindowMiniaturized: true, hasVisibleWindows: true))
        // 메인 창이 이미 보이고 최소화도 안 되어 있으면 macOS 기본 활성화에 맡김
        #expect(!MainWindowReopen.shouldRevealMain(mainWindowExists: true, mainWindowVisible: true, mainWindowMiniaturized: false, hasVisibleWindows: true))
    }

    @Test("메뉴 막대 아이콘: 마주 두 말풍선 템플릿 이미지(1x/2x/3x), 대기(윤곽선) vs 통역 중(채움 + 가운데 렌즈 비움)")
    @MainActor
    func menuBarTemplateIcon() throws {
        let idle = MenuBarIcon.image(running: false)
        let running = MenuBarIcon.image(running: true)
        #expect(idle.isTemplate)
        #expect(running.isTemplate)
        #expect(idle.size == MenuBarIcon.size)
        #expect(running.size == MenuBarIcon.size)
        #expect(idle.representations.count == 3)
        #expect(running.representations.count == 3)

        func opaqueCount(in image: NSImage) throws -> (total: Int, centerAlpha: CGFloat) {
            let rep = try #require(image.representations.compactMap { $0 as? NSBitmapImageRep }.first { $0.pixelsWide == Int(MenuBarIcon.size.width) * 2 })
            var count = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                        count += 1
                    }
                }
            }
            let center = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.alphaComponent ?? 1
            return (count, center)
        }

        let idleStats = try opaqueCount(in: idle)
        let runningStats = try opaqueCount(in: running)
        #expect(idleStats.total > 80)
        #expect(runningStats.total > idleStats.total) // 통역 중은 채운 기호
        #expect(runningStats.centerAlpha < 0.05)      // 겹치는 가운데 렌즈는 비움 (evenOdd)
    }

    @Test("상단 메뉴 막대 아이콘은 좌클릭과 우클릭 모두 팝업을 염")
    @MainActor
    func statusBarAcceptsLeftAndRightClicks() {
        #expect(StatusBarController.acceptedClicks.contains(.leftMouseDown))
        #expect(StatusBarController.acceptedClicks.contains(.rightMouseDown))
    }
}

@MainActor
@Suite("표시 언어 전환", .serialized)
struct DisplayLanguageTests {
    @Test("영어 UI 문구: 시작/정지, 상태, 방향, 범위, 자막, 단축키가 영어로 표시됨")
    func englishPresentationStrings() {
        #expect(StartStopButton.title(.idle, lang: .en) == "Start")
        #expect(StartStopButton.title(.running, lang: .en) == "Stop")
        #expect(SessionStatus.title(.idle, demo: false, lang: .en) == "Ready")
        #expect(SessionStatus.title(.running, demo: false, lang: .en) == "Interpreting")
        #expect(SessionStatus.title(.running, demo: true, lang: .en) == "Interpreting (Demo)")
        #expect(SessionStatus.localizedStatus("이 Mac 에서 인식 중 · Whisper turbo", lang: .en) == "Recognizing on this Mac · Whisper turbo")
        #expect(SessionStatus.localizedStatus("Recognizing on this Mac · Whisper turbo", lang: .ko) == "이 Mac 에서 인식 중 · Whisper turbo")
        #expect(DirectionChoice.title(.auto, lang: .en) == "Auto-detect")
        #expect(DirectionChoice.shortTitle(.enToKo, lang: .en) == "EN → KO")
        #expect(ScopeText.line(.localOnly, lang: .en).hasPrefix("Fully Local:"))
        #expect(ScopeText.sent(.localOnly, lang: .en).hasPrefix("Sent: Nothing"))
        #expect(ShortcutText.status(.off, lang: .en) == "Off")
        #expect(ShortcutText.help(.off, lang: .en) == "Start/Stop interpreting (⌘↩)")

        let store = CaptionStore()
        let c = caption(store, source: "Hello", language: "en", final: false, translation: "안녕하세요")
        let p = CaptionPresentation(c, lang: .en)
        #expect(p.speaker == "English")
        #expect(p.direction == "English → Korean")
        #expect(p.stateLabel == "Listening")
    }

    @Test("AppModel 에서 언어를 바꾸면 즉시 반영되고 메모리에 저장됨 (--demo-lang 포함)")
    func appModelLanguageSwitching() {
        let savedStore = Preferences.store
        let savedActive = AppLanguage.active
        defer {
            Preferences.store = savedStore
            AppLanguage.active = savedActive
        }

        let enOptions = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-lang=en"])
        #expect(enOptions.demo?.language == .en)
        Preferences.store = .volatile(Preferences.seed(for: enOptions.demo!))
        let model = AppModel(options: enOptions)
        #expect(model.appLanguageSetting == .en)
        #expect(model.language == .en)
        #expect(AppLanguage.active == .en)
        #expect(model.microphoneName == "Demo Input (No Microphone)")

        // 실시간으로 한국어 전환
        model.appLanguageSetting = .ko
        #expect(model.language == .ko)
        #expect(AppLanguage.active == .ko)
        #expect(Preferences.appLanguage == .ko)
        #expect(model.microphoneName.contains("데모"))

        // 다시 영어로 전환
        model.appLanguageSetting = .en
        #expect(model.language == .en)
        #expect(AppLanguage.active == .en)
        #expect(Preferences.appLanguage == .en)
    }

    @Test("로컬 모델별 지원 언어(Whisper 25 / Cohere 13) 및 모델 전환 시 미지원 언어 자동 보정")
    func modelLanguageSupportAndClamping() async {
        let savedStore = Preferences.store
        let savedActive = AppLanguage.active
        defer {
            Preferences.store = savedStore
            AppLanguage.active = savedActive
        }

        let opts = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-pair=ru-ko"])
        #expect(opts.demo?.languagePair == LanguagePair(first: "ru", second: "ko"))
        Preferences.store = .volatile(Preferences.seed(for: opts.demo!))
        let model = AppModel(options: opts)
        model.localModel = .turbo
        #expect(model.supportedLanguages.count == 25)
        model.setLanguagePair(LanguagePair(first: "ru", second: "ko"))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.languagePair == LanguagePair(first: "ru", second: "ko"))

        // 같은 언어를 고르면 자동 자리 바꿈
        model.setFirstLanguage("ko")
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.languagePair == LanguagePair(first: "ko", second: "ru"))

        // Cohere 로 바꾸면 미지원 언어(ru)가 자동 보정되고 지원되는 언어(ko)는 유지
        model.localModel = .cohereNano
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.supportedLanguages.count == 13)
        #expect(model.languagePair.contains("ko"))
        #expect(!model.languagePair.contains("ru"))
    }
}
