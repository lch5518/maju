import Foundation
import Synchronization

/// 앱 화면 표시 언어 (실제 적용되는 언어).
public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case ko
    case en

    public var id: String { rawValue }

    /// 그 언어 자체의 이름 (다른 언어 화면에서도 찾기 쉽도록 항상 원어로 표시).
    public var nativeName: String {
        switch self {
        case .ko: "한국어"
        case .en: "English"
        }
    }

    public func t(_ ko: String, _ en: String) -> String {
        switch self {
        case .ko: ko
        case .en: en
        }
    }

    private static let storage = Mutex<AppLanguage>(.ko)

    /// 현재 프로세스에 적용된 화면 언어.
    /// 테스트·CLI 에서는 기본값(.ko)을 유지하고, 실제 앱은 `AppModel` 이 사용자 설정에 맞춰 갱신합니다.
    public static var active: AppLanguage {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }

    /// 주어진 언어 환경에서 블록을 실행하고 끝나면 이전 값으로 되돌립니다 (테스트용).
    public static func withActive<T>(_ language: AppLanguage, _ body: () throws -> T) rethrows -> T {
        let previous = active
        active = language
        defer { active = previous }
        return try body()
    }
}

/// 사용자가 설정에서 고르는 앱 언어 선택지 (시스템 설정 따름 / 한국어 / English).
public enum AppLanguageSetting: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case ko
    case en

    public var id: String { rawValue }

    /// macOS 선호 언어 목록(`Locale.preferredLanguages`)에서 실제 표시 언어를 결정합니다.
    /// 한국어와 영어 중 먼저 나오는 언어를 따르고, 둘 다 없으면 영어(.en)를 씁니다.
    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        switch self {
        case .ko:
            return .ko
        case .en:
            return .en
        case .system:
            for item in preferredLanguages {
                let lower = item.lowercased()
                if lower == "ko" || lower.hasPrefix("ko-") || lower.hasPrefix("ko_") { return .ko }
                if lower == "en" || lower.hasPrefix("en-") || lower.hasPrefix("en_") { return .en }
            }
            return .en
        }
    }

    public func label(in lang: AppLanguage, preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        switch self {
        case .system:
            let resolved = Self.system.resolved(preferredLanguages: preferredLanguages)
            let resolvedName = resolved == .ko ? lang.t("한국어", "Korean") : lang.t("영어", "English")
            return lang.t("시스템 설정 따름 (\(resolvedName))", "System Default (\(resolvedName))")
        case .ko:
            return AppLanguage.ko.nativeName
        case .en:
            return AppLanguage.en.nativeName
        }
    }
}

/// 한국어/영어 화면 문구 선택 도우미.
public func L(_ ko: String, _ en: String, lang: AppLanguage = AppLanguage.active) -> String {
    lang.t(ko, en)
}
