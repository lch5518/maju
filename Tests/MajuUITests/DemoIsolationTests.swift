import Foundation
@testable import Maju
import MajuCore
import Synchronization
import Testing

@Suite("실행 인자")
struct LaunchOptionsTests {
    @Test("인자가 없으면 실제 앱 그대로 (데모 아님, 표본 없음)")
    func none() {
        let o = LaunchOptions.parse(["Maju"])
        #expect(o.demo == nil)
        #expect(!o.sampleCaptions)
        #expect(!o.isDemo)
    }

    @Test("--demo-captions 만으로는 격리 데모가 켜지지 않음")
    func sampleOnly() {
        let o = LaunchOptions.parse(["Maju", "--demo-captions"])
        #expect(o.sampleCaptions)
        #expect(o.demo == nil)
    }

    @Test("--demo-* 인자는 --ui-demo 없이는 무시")
    func demoFlagsNeedUIDemo() {
        #expect(LaunchOptions.parse(["Maju", "--demo-scope=4", "--demo-running"]).demo == nil)
    }

    @Test("'=' 형식과 띄어 쓴 형식 모두 읽음")
    func values() {
        let o = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-scope=2", "--demo-direction=ko-en",
                                     "--demo-appearance=dark", "--demo-size=520x760",
                                     "--demo-overlay-scale", "1.5", "--demo-missing=model,mic,bogus",
                                     "--demo-overlay-transparency=0.55", "--demo-correction-last",
                                     "--demo-running", "--demo-overlay", "--demo-no-key", "--demo-empty"])
        let d = o.demo!
        #expect(d.scope == .localWithDecision)
        #expect(d.direction == .koToEn)
        #expect(d.appearance == .dark)
        #expect(d.mainSize == CGSize(width: 520, height: 760))
        #expect(d.overlayScale == 1.5)
        #expect(d.overlayTransparency == 0.55 && d.correctionLast)
        #expect(d.missing == [.model, .mic])
        #expect(d.autoStart && d.openOverlay && !d.hasKey && !d.samples)
    }

    @Test("접근성·활성화 검수 인자는 --ui-demo 와 함께일 때만, 기본은 꺼짐")
    func accessibilityFlags() {
        let on = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-reduce-transparency", "--demo-increase-contrast",
                                      "--demo-activate"]).demo!
        #expect(on.reduceTransparency && on.increaseContrast && on.activate)
        let off = LaunchOptions.parse(["Maju", "--ui-demo"]).demo!
        #expect(!off.reduceTransparency && !off.increaseContrast && !off.activate)
        #expect(LaunchOptions.parse(["Maju", "--demo-reduce-transparency", "--demo-increase-contrast",
                                     "--demo-activate"]).demo == nil)
    }

    @Test("잘못된 값은 기본값 유지")
    func invalid() {
        let d = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-scope=9", "--demo-size=wide",
                                     "--demo-direction=sideways"]).demo!
        #expect(d.scope == .localOnly)
        #expect(d.mainSize == nil)
        #expect(d.direction == .auto)
    }
}

@MainActor
@Suite("격리 데모", .serialized)
struct DemoIsolationTests {
    /// 데모용 메모리 저장소로 바꿔 끼우고, 끝나면 되돌립니다.
    private func withVolatilePreferences<T>(_ seed: [String: Any], _ body: () throws -> T) rethrows -> T {
        let saved = Preferences.store
        Preferences.store = .volatile(seed)
        defer { Preferences.store = saved }
        return try body()
    }

    @Test("메모리 저장소는 UserDefaults.standard 를 읽거나 쓰지 않음")
    func volatileStore() {
        let keys = ["mode", "decision", "direction", "overlayScale", "overlayTransparency", "captionScale", "dictionary",
                    "deviceUID", "localModel", "overlayFrame", "appLanguage", "languageFirst", "languageSecond",
                    "autoCheckUpdatesOff", "lastUpdateCheck", "dismissedUpdateVersion"]
        let before = keys.map { UserDefaults.standard.object(forKey: $0).map { "\($0)" } }
        withVolatilePreferences([:]) {
            #expect(Preferences.store.isVolatile)
            Preferences.mode = .live
            Preferences.decision = true
            Preferences.direction = .koToEn
            Preferences.overlayScale = 1.7
            Preferences.overlayTransparency = 0.45
            Preferences.captionScale = 1.3
            Preferences.deviceUID = "demo-device"
            Preferences.dictionary = DemoScript.dictionary
            Preferences.overlayFrame = CGRect(x: 10, y: 20, width: 700, height: 300)
            Preferences.appLanguage = .en
            Preferences.languagePair = LanguagePair(first: "ja", second: "ko")
            Preferences.autoCheckUpdates = false
            Preferences.lastUpdateCheck = Date(timeIntervalSince1970: 1_800_000_000)
            Preferences.dismissedUpdateVersion = "0.2.0"
            #expect(!Preferences.autoCheckUpdates)
            #expect(Preferences.lastUpdateCheck == Date(timeIntervalSince1970: 1_800_000_000))
            #expect(Preferences.dismissedUpdateVersion == "0.2.0")
            #expect(Preferences.appLanguage == .en)
            #expect(Preferences.languagePair == LanguagePair(first: "ja", second: "ko"))
            #expect(Preferences.overlayFrame == CGRect(x: 10, y: 20, width: 700, height: 300))
            #expect(Preferences.mode == .live)
            #expect(Preferences.decision)
            #expect(Preferences.direction == .koToEn)
            #expect(Preferences.overlayScale == 1.7)
            #expect(Preferences.overlayTransparency == 0.45)
            #expect(Preferences.captionScale == 1.3)
            #expect(Preferences.dictionary == DemoScript.dictionary)
        }
        let after = keys.map { UserDefaults.standard.object(forKey: $0).map { "\($0)" } }
        #expect(before == after)
    }

    @Test("데모 시작 값: 범위 → 엔진·교정, 방향, 사전")
    func seed() {
        var d = DemoOptions()
        d.scope = .liveWithDecision
        d.direction = .enToKo
        d.overlayScale = 1.4
        withVolatilePreferences(Preferences.seed(for: d)) {
            #expect(Preferences.mode == .live)
            #expect(Preferences.decision)
            #expect(Preferences.direction == .enToKo)
            #expect(Preferences.overlayScale == 1.4)
            #expect(Preferences.captionScale == 1)
            #expect(Preferences.overlayTransparency == OverlayBackground.defaultTransparency)
            #expect(Preferences.dictionary.map(\.canonical) == ["Kubernetes"])
        }
    }

    @Test("자막 창 배경 투명도: 모델에서 바꾸면 저장되고 다음 실행(새 모델)이 그대로 읽음, 범위 밖 저장값은 범위 안으로")
    func overlayTransparencyPersists() {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-overlay-transparency=0.4"])
        withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.overlayTransparency == 0.4)
            model.overlayTransparency = 0.85
            #expect(Preferences.overlayTransparency == 0.85)
            #expect(AppModel(options: options).overlayTransparency == 0.85)
            Preferences.store.set(3.0, forKey: "overlayTransparency")
            #expect(AppModel(options: options).overlayTransparency == OverlayBackground.range.upperBound)
        }
    }

    @Test("자막 창 배경 투명도: 고른 적 없으면 새 기본 80%, 예전 기본 70% 를 직접 고른 저장값은 그대로, '기본'은 80%")
    func overlayTransparencyDefault() {
        let options = LaunchOptions.parse(["Maju", "--ui-demo"])
        withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.overlayTransparency == 0.8)
            #expect(Preferences.store.double(forKey: "overlayTransparency") == 0) // 읽기만 해서는 저장하지 않음
            model.overlayTransparency = 0.7
            #expect(AppModel(options: options).overlayTransparency == 0.7)
            model.overlayTransparency = OverlayBackground.defaultTransparency
            #expect(AppModel(options: options).overlayTransparency == 0.8)
        }
    }

    @Test("교정이 지금 자막인 표본: 영어 최종 → 사전 교정 1건이 적용된 한국어 최종")
    func correctionLastSample() {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-correction-last"])
        let model = withVolatilePreferences(Preferences.seed(for: options.demo!)) { AppModel(options: options) }
        let captions = model.session.store.captions
        #expect(captions.count == 2)
        #expect(captions.last?.correctionState == .applied && captions.last?.corrections.count == 1)
        #expect(model.showsSampleNotice)
    }

    @Test("데모 AppModel: 마이크 없음, 키 저장·삭제 거부, 합성 상태만 보고")
    func demoModel() throws {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-scope=2", "--demo-missing=model"])
        try withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.isDemo)
            #expect(model.capture == nil)
            #expect(model.hasKey)
            #expect(model.scope == .localWithDecision)
            #expect(model.microphoneName.contains("데모"))
            #expect(model.blockers == [.model(model.localModel)])
            #expect(model.showsSampleNotice)
            #expect(throws: AppModel.DemoRestriction.self) { try model.saveKey("not-a-real-key-000000000000") }
            #expect(throws: AppModel.DemoRestriction.self) { try model.deleteKey() }
            #expect(model.hasKey)
            model.clearCaptions()
            #expect(!model.showsSampleNotice)
            // 바꾼 설정은 메모리에만.
            model.setDirection(.koToEn)
            #expect(Preferences.store.isVolatile)
            #expect(Preferences.direction == .koToEn)
        }
    }

    @Test("표본 지우기는 표본 줄만 지우고, 그 사이 들어온 실제 자막은 남김 (전체 지우기와 별개)")
    func clearSamplesKeepsRealRows() {
        let options = LaunchOptions.parse(["Maju", "--ui-demo"])
        let model = withVolatilePreferences(Preferences.seed(for: options.demo!)) { AppModel(options: options) }
        let samples = model.session.store.captions.map(\.id)
        #expect(samples.count == 4)
        // 실제 통역처럼 들어온 새 줄.
        let real = UUID()
        model.session.store.apply(.init(id: real, source: "This is a live sentence.", language: "en", isFinal: true),
                                  engine: .local, fixedLanguage: nil)
        model.session.store.applyTranslation(id: real, revision: 1, text: "실제 문장입니다.")
        #expect(model.showsSampleNotice)
        model.clearSampleCaptions()
        #expect(model.session.store.captions.map(\.id) == [real])
        #expect(model.session.store.caption(real)?.translation == "실제 문장입니다.")
        #expect(!model.showsSampleNotice)
        // 전체 지우기는 여전히 모두 지움.
        model.clearCaptions()
        #expect(model.session.store.captions.isEmpty)
    }

    @Test("합성 통역을 바로 시작하는 데모는 표본 없이 빈 화면에서 시작 (같은 대본이 겹쳐 보이지 않음)")
    func runningDemoStartsEmpty() {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-running"])
        let model = withVolatilePreferences(Preferences.seed(for: options.demo!)) { AppModel(options: options) }
        #expect(model.session.store.captions.isEmpty)
        #expect(!model.showsSampleNotice)
        #expect(model.isDemo)
    }

    @Test("키 없음 데모: 교정은 켜지지 않고 Live 는 시작하지 않음")
    func demoWithoutKey() async throws {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-scope=4", "--demo-no-key", "--demo-empty"])
        let model = withVolatilePreferences(Preferences.seed(for: options.demo!)) { AppModel(options: options) }
        #expect(!model.hasKey)
        #expect(!model.session.decisionEnabled)
        #expect(model.blockers.contains(.key))
        await model.session.start()
        #expect(model.session.phase == .idle)
        #expect(model.errorMessage == SessionError.missingKey.errorDescription)
    }

    @Test("합성 엔진: 같은 UUID 로 인식 중 → 최종, 고정 방향이면 그 언어만")
    func demoEngine() async throws {
        let updates = Mutex<[RecognitionUpdate]>([])
        let engine = DemoEngine(mode: .local, stepInterval: .milliseconds(5), pause: .milliseconds(5))
        try await engine.start(language: "ko", onUpdate: { u in updates.withLock { $0.append(u) } }, onStatus: { _ in })
        let deadline = ContinuousClock.now + .seconds(3)
        while updates.withLock({ $0.filter(\.isFinal).count }) < 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        await engine.stop()
        let all = updates.withLock { $0 }
        #expect(all.allSatisfy { $0.language == "ko" })
        #expect(all.allSatisfy { $0.translation == nil }) // 로컬 모드는 번역을 Apple 번역 쪽(여기서는 합성)에 맡김
        let first = try #require(all.first)
        let sameLine = all.filter { $0.id == first.id }
        #expect(sameLine.count >= 2)
        #expect(sameLine.dropLast().allSatisfy { !$0.isFinal })
        #expect(sameLine.last?.isFinal == true)
    }

    @Test("합성 세션 ②: 최종 원문의 사전 후보를 합성 Decision 이 고르고 같은 자막에 교정·재번역 적용")
    func demoSessionCorrection() async throws {
        let gate = NetworkGate()
        let deps = DemoEngines.dependencies(audio: DemoAudioInput(), gate: gate, hasKey: { true },
                                            stepInterval: .milliseconds(10), pause: .milliseconds(10),
                                            translationDelay: .milliseconds(1))
        let session = InterpreterSession(dependencies: deps, mode: .local, decisionEnabled: true, direction: .koToEn)
        session.setDictionary(DemoScript.dictionary)
        await session.start()
        #expect(session.phase == .running)
        let deadline = ContinuousClock.now + .seconds(5)
        while !session.store.captions.contains(where: { $0.correctionState == .applied }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        await session.stop()
        let corrected = try #require(session.store.captions.first { $0.correctionState == .applied })
        #expect(corrected.source == DemoScript.corrected.source)
        #expect(corrected.translation == DemoScript.corrected.translation)
        #expect(corrected.corrections.first?.original == "쿠버네티스")
        #expect(session.store.captions.allSatisfy { $0.sourceLanguage == "ko" })
    }

    @Test("데모 업데이터: --demo-update 는 네트워크 없이 배너·닫기·자동확인 격리")
    func demoUpdaterIsolation() {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-update=9.9.9"])
        withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.updater.isDemo)
            #expect(model.updater.showsBanner)
            #expect(model.updater.availableRelease?.version == SemanticVersion("9.9.9"))
            model.updater.dismissBanner()
            #expect(!model.updater.showsBanner)
            #expect(model.updater.availableRelease?.version == SemanticVersion("9.9.9"))
            model.updater.checkAutomaticallyIfNeeded()
            #expect(!model.updater.state.isBusy)
        }
    }
}
