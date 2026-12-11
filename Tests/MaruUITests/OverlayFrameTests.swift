import AppKit
import Foundation
@testable import Maru
import MaruCore
import SwiftUI
import Testing

/// 화면 배치 (AppKit 좌표, 왼쪽 아래 원점). 주 화면 1512×982 에서 메뉴 막대 33pt 를 뺀 보이는 영역.
private let primary = CGRect(x: 0, y: 0, width: 1512, height: 949)
/// 주 화면 왼쪽에 붙은 외부 화면 (음수 x 가 정상인 배치).
private let leftScreen = CGRect(x: -1920, y: -120, width: 1920, height: 1055)

@MainActor
@Suite("자막 창 위치·크기 기억")
struct OverlayFrameTests {
    @Test("저장값: 숫자 넷만 받고, 무한·NaN·크기 1pt 미만·터무니없는 값은 버림")
    func decode() {
        let frame = CGRect(x: -1500.5, y: -80, width: 700, height: 320)
        #expect(OverlayFrame.decode(OverlayFrame.encode(frame)) == frame)
        #expect(OverlayFrame.decode("120 632 820 150") == CGRect(x: 120, y: 632, width: 820, height: 150))
        for bad in [nil, "", "abc", "1 2 3", "1 2 3 4 5", "nan 0 800 150", "0 inf 800 150", "0 0 0 150", "0 0 800 -5",
                    "1e9 0 800 150", "0 0 800 1e7", "0 0 800 x"] {
            #expect(OverlayFrame.decode(bad) == nil, "\(bad ?? "nil")")
        }
    }

    @Test("처음 열기(저장값 없음): 작은 기본 크기로 보이는 영역 아래 가운데, 화면 안")
    func firstOpen() {
        let f = OverlayFrame.frame(saved: nil, screens: [primary], display: primary, defaultSize: OverlayFrame.defaultSize)
        #expect(f.size == OverlayFrame.defaultSize)
        #expect(f.size.height < 260) // 이전 기본 820×260 보다 낮음
        #expect(f.midX == primary.midX && f.minY == primary.minY + OverlayFrame.bottomMargin)
        #expect(primary.contains(f))
        let narrow = CGRect(x: 0, y: 0, width: 700, height: 500)
        let n = OverlayFrame.frame(saved: nil, screens: [narrow], display: narrow, defaultSize: OverlayFrame.defaultSize)
        #expect(narrow.contains(n) && n.size == CGSize(width: 700, height: 160))
    }

    @Test("저장한 테두리가 화면 안이면 그대로 (외부 화면의 음수 좌표 포함, 손으로 키운 큰 창도 줄이지 않음)")
    func restoresExactly() {
        let screens = [primary, leftScreen]
        for saved in [CGRect(x: 120, y: 632, width: 820, height: 150),
                      CGRect(x: 40, y: 100, width: 1300, height: 700),
                      CGRect(x: -1700, y: -60, width: 900, height: 400)] {
            #expect(OverlayFrame.frame(saved: saved, screens: screens, display: primary, defaultSize: OverlayFrame.defaultSize) == saved)
        }
    }

    @Test("화면 밖으로 걸친 테두리는 가장 많이 겹치는 화면의 보이는 영역 안으로, 너무 크면 그 영역 크기로")
    func clampsToVisibleFrame() {
        let screens = [primary, leftScreen]
        let f = OverlayFrame.fitted(CGRect(x: 1300, y: 900, width: 700, height: 300), screens: screens, fallback: primary)
        #expect(f == CGRect(x: 812, y: 649, width: 700, height: 300))
        let left = OverlayFrame.fitted(CGRect(x: -2100, y: -400, width: 800, height: 300), screens: screens, fallback: primary)
        #expect(left == CGRect(x: -1920, y: -120, width: 800, height: 300))
        let huge = OverlayFrame.fitted(CGRect(x: -10, y: -10, width: 5000, height: 4000), screens: [primary], fallback: primary)
        #expect(huge == primary)
        let tiny = OverlayFrame.fitted(CGRect(x: 100, y: 100, width: 50, height: 20), screens: [primary], fallback: primary)
        #expect(tiny.size == OverlayFrame.minSize && tiny.origin == CGPoint(x: 100, y: 100))
    }

    @Test("저장한 화면이 없어지면(외부 화면 분리) 크기만 살려 기본 화면의 처음 위치로")
    func disconnectedScreen() {
        let saved = CGRect(x: -1700, y: -60, width: 900, height: 400)
        let f = OverlayFrame.frame(saved: saved, screens: [primary], display: primary, defaultSize: OverlayFrame.defaultSize)
        #expect(f.size == saved.size)
        #expect(f.midX == primary.midX && f.minY == primary.minY + OverlayFrame.bottomMargin)
        let far = OverlayFrame.frame(saved: CGRect(x: 90_000, y: 90_000, width: 700, height: 300), screens: [primary],
                                     display: primary, defaultSize: OverlayFrame.defaultSize)
        #expect(primary.contains(far) && far.size == CGSize(width: 700, height: 300))
    }

    @Test("SwiftUI 배치 좌표(왼쪽 위 원점) 바꾸기는 서로 역함수")
    func flip() {
        let r = CGRect(x: 120, y: 632, width: 820, height: 150)
        let top = OverlayFrame.flipped(r, primaryHeight: 982)
        #expect(top == CGRect(x: 120, y: 200, width: 820, height: 150))
        #expect(OverlayFrame.flipped(top, primaryHeight: 982) == r)
    }

    @Test("설정 저장소: 테두리만 저장하고 다시 읽음, nil 이면 지움. 메모리 저장소는 UserDefaults.standard 를 건드리지 않음")
    func preference() {
        let before = UserDefaults.standard.object(forKey: "overlayFrame").map { "\($0)" }
        let saved = Preferences.store
        Preferences.store = .volatile()
        defer { Preferences.store = saved }
        #expect(Preferences.overlayFrame == nil)
        Preferences.overlayFrame = CGRect(x: -1700, y: -60, width: 900, height: 400)
        #expect(Preferences.overlayFrame == CGRect(x: -1700, y: -60, width: 900, height: 400))
        #expect(Preferences.store.string(forKey: "overlayFrame") == "-1700.0 -60.0 900.0 400.0")
        Preferences.store.set("nan nan 1 1", forKey: "overlayFrame")
        #expect(Preferences.overlayFrame == nil)
        Preferences.overlayFrame = nil
        #expect(Preferences.store.string(forKey: "overlayFrame") == nil)
        #expect(UserDefaults.standard.object(forKey: "overlayFrame").map { "\($0)" } == before)
    }

    @Test("--demo-remember-frame · --demo-overlay-resize: --ui-demo 와 함께일 때만, 검사 도메인은 실제 앱 도메인과 다름")
    func demoOptions() {
        #expect(LaunchOptions.parse(["Maju", "--demo-remember-frame", "--demo-overlay-resize=700x320"]).demo == nil)
        #expect(LaunchOptions.parse(["Maju", "--ui-demo"]).demo?.rememberFrame == false)
        #expect(LaunchOptions.parse(["Maju", "--ui-demo"]).demo?.overlayResize == nil)
        let d = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-remember-frame", "--demo-overlay-resize=700x320"]).demo
        #expect(d?.rememberFrame == true && d?.overlayResize == CGSize(width: 700, height: 320))
        #expect(OverlayFrame.testStoreName.hasPrefix("app.maru.Maru.uidemo.") && OverlayFrame.testStoreName != "app.maru.Maru")
    }

    @Test("최소 높이에 머리 줄 + 지금 번역 한 줄 + 원문, 기본 높이에 지금 번역 두 줄 + 원문이 들어감 (실제 자막 줄 높이)")
    func compactHeights() {
        let store = CaptionStore()
        func caption(_ source: String, _ translation: String) -> Caption {
            let id = UUID()
            store.apply(.init(id: id, source: source, language: "ko", isFinal: true), engine: .local, fixedLanguage: nil)
            store.applyTranslation(id: id, revision: 1, text: translation)
            return store.caption(id)!
        }
        func rowHeight(_ c: Caption, windowWidth: CGFloat) -> CGFloat {
            let row = CaptionRow(caption: c, translationSize: CaptionMetrics.overlayTranslationSize(scale: 1),
                                 sourceSize: CaptionMetrics.overlaySourceSize(scale: 1), speaker: .inline,
                                 showsSource: true, selectable: false)
            return NSHostingView(rootView: row.frame(width: windowWidth - 16 - 28)).fittingSize.height
        }
        // 바깥 여백 8+8, 머리 줄 30, 읽는 면 위 2 · 아래 8 (OverlayView)
        let chrome: CGFloat = 8 + 30 + 2 + 8 + 8
        let one = rowHeight(caption("네.", "Yes."), windowWidth: OverlayFrame.minSize.width)
        let two = rowHeight(caption("어제 클러스터를 새로 올렸고 서비스를 모두 옮겼어요.",
                                    "I set up a new Kubernetes cluster yesterday and moved every service over to it."),
                            windowWidth: OverlayFrame.defaultSize.width)
        print("자막 줄 높이: 한 줄 \(one), 두 줄 \(two)")
        #expect(two > one * 1.4) // 정말 두 줄로 줄바꿈됨
        #expect(chrome + one <= OverlayFrame.minSize.height)
        #expect(chrome + two <= OverlayFrame.defaultSize.height)
    }
}
