import Foundation
import MajuCore

/// 실행 인자. 인자가 없으면 실제 앱과 똑같이 동작합니다.
///
/// - `--demo-captions`: 실제 앱에 표본 자막(교정 1건, 인식 중 1줄 포함)을 메모리로 넣습니다.
///   화면에는 "표본 자막 (실제 인식 아님)" 띠가 자막이 남아 있는 동안 계속 보입니다.
/// - `--ui-demo`: 화면 검수 전용 격리 모드. 합성 엔진·합성 입력·합성 번역만 쓰고
///   마이크, 네트워크, Keychain, 모델 파일, 사용자 설정(UserDefaults)을 건드리지 않습니다.
///   설정 변경은 메모리에만 남습니다. 아래 `--demo-*` 인자는 `--ui-demo` 와 함께일 때만 쓰입니다.
///
/// 값은 `--demo-size=560x640` 처럼 한 토큰으로 씁니다. AppKit 은 `-` 로 시작하지 않는 낱개 인자를 열 파일로 보고
/// 첫 창을 열지 않기 때문입니다(실측). 호환을 위해 `--demo-size 560x640` 도 읽습니다.
struct LaunchOptions: Equatable, Sendable {
    var sampleCaptions = false
    var demo: DemoOptions?

    var isDemo: Bool { demo != nil }

    static let current = LaunchOptions.parse(CommandLine.arguments)

    static func parse(_ arguments: [String]) -> LaunchOptions {
        var out = LaunchOptions()
        let args = Array(arguments.dropFirst())
        out.sampleCaptions = args.contains("--demo-captions")
        guard args.contains("--ui-demo") else { return out }

        var demo = DemoOptions()
        func value(_ flag: String) -> String? {
            if let joined = args.first(where: { $0.hasPrefix(flag + "=") }) {
                return String(joined.dropFirst(flag.count + 1))
            }
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let s = value("--demo-scope"), let n = Int(s), let scope = NetworkScope(rawValue: n) {
            demo.scope = scope
        }
        if let d = value("--demo-direction") {
            switch d {
            case "auto": demo.direction = .auto
            case "en-ko": demo.direction = .enToKo
            case "ko-en": demo.direction = .koToEn
            default: break
            }
        }
        if let a = value("--demo-appearance"), let appearance = DemoOptions.Appearance(rawValue: a) {
            demo.appearance = appearance
        }
        if let l = value("--demo-lang"), let lang = AppLanguageSetting(rawValue: l.lowercased()) {
            demo.language = lang
        }
        if let p = value("--demo-pair") {
            let parts = p.split(separator: "-").map(String.init)
            if parts.count == 2, let a = Lang.canonical(parts[0]), let b = Lang.canonical(parts[1]), a != b {
                demo.languagePair = LanguagePair(first: a, second: b)
            }
        }
        if let s = value("--demo-size").flatMap(Self.size) { demo.mainSize = s }
        if let s = value("--demo-overlay-size").flatMap(Self.size) { demo.overlaySize = s }
        if let s = value("--demo-overlay-resize").flatMap(Self.size) { demo.overlayResize = s }
        if let s = value("--demo-text-scale").flatMap(Double.init) { demo.captionScale = s }
        if let s = value("--demo-overlay-scale").flatMap(Double.init) { demo.overlayScale = s }
        if let t = value("--demo-overlay-transparency").flatMap(Double.init) { demo.overlayTransparency = t }
        if let m = value("--demo-missing") {
            demo.missing = Set(m.split(separator: ",").compactMap { DemoOptions.Missing(rawValue: String($0)) })
        }
        demo.samples = !args.contains("--demo-empty")
        demo.rapidTurns = args.contains("--demo-rapid-turns")
        demo.lateTurns = args.contains("--demo-late-turns")
        demo.correctionLast = args.contains("--demo-correction-last")
        demo.autoStart = args.contains("--demo-running")
        demo.hasKey = !args.contains("--demo-no-key")
        demo.openOverlay = args.contains("--demo-overlay")
        demo.openMenuPreview = args.contains("--demo-menu")
        demo.openSettings = args.contains("--demo-settings")
        demo.startScrolledUp = args.contains("--demo-scrolled-up")
        demo.rememberFrame = args.contains("--demo-remember-frame")
        demo.error = value("--demo-error")
        demo.updateVersion = value("--demo-update")
        demo.reduceTransparency = args.contains("--demo-reduce-transparency")
        demo.increaseContrast = args.contains("--demo-increase-contrast")
        demo.activate = args.contains("--demo-activate")
        demo.backdrop = args.contains("--demo-backdrop")
        demo.settingsTab = value("--demo-settings-tab").flatMap(SettingsTab.init(rawValue:))
        demo.hotKeyTest = args.contains("--demo-hotkey-test")
        demo.hotKeyRealDefault = demo.hotKeyTest && args.contains("--demo-hotkey-real-default")
        out.demo = demo
        return out
    }

    /// "560x640" → CGSize
    static func size(_ text: String) -> CGSize? {
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
}

/// 화면 검수용 격리 데모 설정 (`--ui-demo`).
struct DemoOptions: Equatable, Sendable {
    enum Appearance: String, Sendable { case system, light, dark }
    /// 준비 배너를 보려고 일부러 "없음"으로 표시할 항목.
    enum Missing: String, Sendable { case model, key, packs, mic }

    var scope: NetworkScope = .localOnly
    var direction: Direction = .auto
    var languagePair: LanguagePair = .defaultPair
    var appearance: Appearance = .system
    var language: AppLanguageSetting?
    var mainSize: CGSize?
    var overlaySize: CGSize?
    /// 자막 창이 처음 보이면 이 프로세스 안에서 그 창 크기를 바꿉니다(왼쪽 위 고정, `--demo-overlay-resize=700x320`).
    /// 사용자의 가장자리 크기 조절 대신입니다: 이 창은 접근성 크기 설정을 받지 않고 합성 끌기는 창 이동이 됩니다(실측).
    var overlayResize: CGSize?
    var captionScale: Double?
    var overlayScale: Double?
    /// 자막 창 배경 투명도 시작 값 (`--demo-overlay-transparency=0.5`, 메모리에만).
    var overlayTransparency: Double?
    var missing: Set<Missing> = []
    /// 시작할 때 표본 자막을 넣을지 (`--demo-empty` 이면 빈 화면. `--demo-running` 이면 넣지 않음).
    var samples = true
    /// 표본 대신 빠르게 주고받는 순간의 표본을 넣을지 (`--demo-rapid-turns`. 자막 창의 이전 번역 줄 검수용).
    var rapidTurns = false
    /// 표본 대신 몇 차례 전의 "감사합니다." 뒤 차례들의 번역이 실패·진행 중인 순간의 표본을 넣을지
    /// (`--demo-late-turns`. 자막 창 이전 번역 줄이 오래된 차례에 머물지 않는지 검수용).
    var lateTurns = false
    /// 표본의 마지막 자막을 사전 교정된 최종 자막으로 (`--demo-correction-last`. 자막 창에서 교정 링크·버튼 누르기 검수용).
    var correctionLast = false
    /// 시작하자마자 합성 엔진으로 통역을 시작할지.
    var autoStart = false
    /// 키가 있는 것으로 볼지 (Keychain 은 읽지 않음).
    var hasKey = true
    var openOverlay = false
    var openMenuPreview = false
    var openSettings = false
    /// 자막 목록을 맨 위로 올려 둔 채 시작 (따라가기 해제 검수용).
    var startScrolledUp = false
    /// 자막 창 위치·크기를 검사용 별도 도메인(app.maju.Maju.uidemo.frame)에 저장·복원 (`--demo-remember-frame`).
    /// 다시 실행해도 남는지 보는 검사용이고, 다른 설정은 여전히 메모리에만 둡니다. 없으면 위치·크기도 메모리에만.
    var rememberFrame = false
    /// 오류 배너 표시 검수용 문구.
    var error: String?
    /// 업데이트 배너·설정 표시 검수용 새 버전 (예: `--demo-update=0.2.0`, 네트워크 없음).
    var updateVersion: String?
    /// 이 데모 프로세스의 SwiftUI 환경에서만 "투명도 줄이기"를 켠 것처럼 그립니다 (시스템 설정은 바꾸지 않음).
    var reduceTransparency = false
    /// 이 데모 프로세스의 SwiftUI 환경에서만 "대비 높이기"를 켠 것처럼 그립니다 (시스템 설정은 바꾸지 않음).
    var increaseContrast = false
    /// 데모 앱을 앞으로 가져와 창을 활성 상태로 그립니다 (스크린샷용. 기본은 다른 앱의 포커스를 빼앗지 않음).
    var activate = false
    /// 자막 창 뒤에 흰 문서·색 그라데이션·어두운 면이 섞인 배경 창을 띄웁니다 (유리 효과를 여러 배경 위에서 검수).
    var backdrop = false
    /// 설정 창을 열 때 처음 보일 탭.
    var settingsTab: SettingsTab?
    /// 전역 단축키 OS 수준 검사 (scripts/hotkey-check.sh). 검사 전용 키(F16–F19, 기본 ⌃⇧F18)만 등록하고,
    /// 단축키 설정은 별도 저장소(app.maju.Maju.uidemo.hotkey)에 두며 기록을 표준 출력에 씁니다.
    /// 이 인자가 없는 데모는 어떤 전역 단축키도 등록하지 않습니다.
    var hotKeyTest = false
    /// `--demo-hotkey-test` 와 함께일 때만: 처음 실행 기본값을 실제 기본 ⌃⇧↩ 로 (검사 스크립트의 선택 단계).
    var hotKeyRealDefault = false
}
