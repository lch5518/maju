import AVFoundation
import Foundation
import LocalKit
import MajuCapture
import MajuCore
import MajuEngines
import Translation

/// `Maju --self-check`: 실제 준비 상태를 한 번 출력하고 종료합니다 (QA 용).
/// 대화 내용·오디오·키 값은 출력하지 않습니다 (키는 존재 여부만).
enum SelfCheck {
    static func runAndExit() -> Never {
        Task.detached {
            var lines: [String] = ["마주 자체 점검", "번들: \(Bundle.main.bundleIdentifier ?? "(번들 없음)")"]
            let en = Locale.Language(identifier: "en"), ko = Locale.Language(identifier: "ko")
            if #available(macOS 26.4, *) {
                for (name, strategy) in [("고품질", TranslationSession.Strategy.highFidelity), ("저지연", .lowLatency)] {
                    let a = LanguageAvailability(preferredStrategy: strategy)
                    let s1 = await a.status(from: en, to: ko), s2 = await a.status(from: ko, to: en)
                    lines.append("언어 팩 [\(name)] 영→한: \(describe(s1)) · 한→영: \(describe(s2))")
                }
            }
            let a = LanguageAvailability()
            lines.append("언어 팩 [SDK 기본 전략] 영→한: \(describe(await a.status(from: en, to: ko)))")
            lines.append("MacTranslator.installed 영→한: \(await MacTranslator.installed(from: "en", to: "ko")) · 한→영: \(await MacTranslator.installed(from: "ko", to: "en"))")
            for m in LocalModel.allCases {
                let info = LocalModelInfo(m)
                let resumable = LocalModels.installed(m) ? 0 : LocalModels.resumableBytes(m)
                lines.append("로컬 모델 \(info.title) [\(info.runtime)]: \(LocalModels.installed(m) ? "설치됨" : "미설치")"
                    + " · 내려받기 \(info.downloadSize)" + (resumable > 0 ? " · 이어받을 부분 \(LocalModelInfo.size(resumable))" : "")
                    + (m == Preferences.storedLocalModel ? " · 선택됨" : ""))
            }
            lines.append("Cohere 런타임: FluidAudio 0.18.6 CoherePipeline (Core ML, 모델 파일은 로컬 경로에서만 읽음)")
            let devices = AudioDeviceCatalog.inputDevices()
            let def = AudioDeviceCatalog.defaultInputDevice()
            lines.append("기본 입력: \(def.map { "\($0.name) (\($0.routeDescription))" } ?? "없음")")
            for d in devices { lines.append("  입력 장치: \(d.name) · \(d.routeDescription)") }
            let perm: String = switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: "허용됨"
            case .denied: "거부됨"
            case .restricted: "제한됨"
            case .notDetermined: "아직 묻지 않음"
            @unknown default: "알 수 없음"
            }
            lines.append("마이크 권한: \(perm)")
            lines.append("Gemini 키 (Keychain 항목 존재): \(KeychainItem.geminiKey.exists ? "예" : "아니오")")
            for s in NetworkScope.allCases { lines.append("범위 \(s.badge) \(s.title): \(s.detail)") }
            // 전역 단축키는 등록하지 않고 저장된 선택과 macOS 키보드 단축키만 비교합니다 (실행 중인 마주의 단축키를 건드리지 않음).
            lines.append(await MainActor.run { shortcutLine() })
            print(lines.joined(separator: "\n"))
            exit(0)
        }
        dispatchMain()
    }

    @MainActor
    static func shortcutLine() -> String {
        let config = GlobalShortcut.Configuration.app
        let combo = GlobalShortcut.savedCombo(in: Preferences.store, configuration: config)
        let off = Preferences.store.bool(forKey: GlobalShortcut.Keys.off)
        let conflict = SystemShortcuts.conflicts(combo, in: SystemShortcuts.current())
        return "전역 단축키 (등록 검사 안 함): \(combo.symbols)\(combo == config.defaultCombo ? " (기본)" : "") · "
            + (off ? "꺼짐" : "켜짐") + " · " + (conflict ? "macOS 키보드 단축키와 겹침" : "macOS 키보드 단축키와 겹치지 않음")
            + " · 표시 자판 \(KeyboardLayout.asciiLayoutID ?? "알 수 없음")"
    }

    static func describe(_ s: LanguageAvailability.Status) -> String {
        switch s {
        case .installed: "설치됨"
        case .supported: "내려받기 필요"
        case .unsupported: "지원 안 됨"
        @unknown default: "알 수 없음"
        }
    }
}
