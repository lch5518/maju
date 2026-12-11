import Foundation

/// 이전 이름 '마루(Maru)'로 저장한 설정·이름 사전·로컬 모델·Gemini 키를 '마주' 위치로 한 번 옮깁니다.
///
/// - 실제 앱(번들 식별자 `app.maju.Maju`)에서만 부릅니다. 격리 데모·테스트·`--self-check` 는 부르지 않습니다.
/// - 한 번만 시도합니다(`markerKey`). 이전 설정 도메인은 그대로 두고, 이전 Keychain 항목은 새 항목을 저장한 뒤에만 지웁니다.
public enum LegacyMigration {
    public static let bundleID = "app.maju.Maju"
    public static let legacyBundleID = "app.maru.Maru"
    /// 옮기기를 시도했음을 새 설정 도메인에 남기는 키.
    public static let markerKey = "LegacyMaruMigrationDone"
    static let legacyModelsPath = "Maru/Models"
    static let modelsPath = "Maju/Models"
    static let legacyDirectoryRecordName = ".maru-verified.json"
    static let directoryRecordName = ".maju-verified.json"

    public struct Report: Equatable, Sendable {
        public var settings = false
        public var models = false
        public var key = false
        public init(settings: Bool = false, models: Bool = false, key: Bool = false) {
            self.settings = settings
            self.models = models
            self.key = key
        }
    }

    /// - Parameters:
    ///   - defaults: 새 도메인(`app.maju.Maju`)의 설정 저장소.
    ///   - legacySettings: 이전 도메인의 저장값 (`UserDefaults.persistentDomain(forName:)`).
    ///   - appSupport: `~/Library/Application Support`.
    ///   - moveKey: 이전 Keychain 항목을 새 항목으로 옮기고 옮겼으면 true.
    @discardableResult
    public static func run(defaults: UserDefaults,
                           legacySettings: [String: Any]?,
                           appSupport: URL,
                           moveKey: () -> Bool,
                           fileManager: FileManager = .default) -> Report {
        guard !defaults.bool(forKey: markerKey) else { return Report() }
        var report = Report()
        report.settings = copySettings(legacySettings, into: defaults)
        report.models = moveModels(appSupport: appSupport, fileManager: fileManager)
        report.key = moveKey()
        defaults.set(true, forKey: markerKey)
        return report
    }

    /// 실제 앱에서 부르는 형태: 표준 설정·로그인 Keychain·사용자 Application Support.
    @discardableResult
    public static func runForApp() -> Report {
        let defaults = UserDefaults.standard
        return run(defaults: defaults,
                   legacySettings: defaults.persistentDomain(forName: legacyBundleID),
                   appSupport: .applicationSupportDirectory,
                   moveKey: { moveKeychainItem(from: .legacyGeminiKey, to: .geminiKey) })
    }

    /// 새 도메인에 아직 없는 키만 복사합니다. 하나라도 복사했으면 true.
    static func copySettings(_ legacy: [String: Any]?, into defaults: UserDefaults) -> Bool {
        guard let legacy, !legacy.isEmpty else { return false }
        var copied = false
        for (key, value) in legacy where key != markerKey && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            copied = true
        }
        return copied
    }

    /// `Maru/Models` 를 `Maju/Models` 로 옮기고 Cohere 폴더의 검증 기록 이름을 바꿉니다.
    /// 새 폴더에 이미 내용이 있으면 합치지 않고 그대로 둡니다.
    static func moveModels(appSupport: URL, fileManager: FileManager) -> Bool {
        let legacy = appSupport.appending(path: legacyModelsPath, directoryHint: .isDirectory)
        let target = appSupport.appending(path: modelsPath, directoryHint: .isDirectory)
        guard isDirectory(legacy, fileManager) else { return false }
        if isDirectory(target, fileManager) {
            guard (try? fileManager.contentsOfDirectory(atPath: target.path))?.isEmpty == true else { return false }
            guard (try? fileManager.removeItem(at: target)) != nil else { return false }
        }
        do {
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: legacy, to: target)
        } catch {
            return false
        }
        for name in (try? fileManager.contentsOfDirectory(atPath: target.path)) ?? [] {
            let dir = target.appending(path: name, directoryHint: .isDirectory)
            let old = dir.appending(path: legacyDirectoryRecordName)
            guard fileManager.fileExists(atPath: old.path) else { continue }
            try? fileManager.moveItem(at: old, to: dir.appending(path: directoryRecordName))
        }
        let legacyParent = legacy.deletingLastPathComponent()
        if (try? fileManager.contentsOfDirectory(atPath: legacyParent.path))?.isEmpty == true {
            try? fileManager.removeItem(at: legacyParent)
        }
        return true
    }

    /// 새 항목이 없고 이전 항목이 있으면 값을 옮깁니다. 이전 항목은 새 항목을 저장한 뒤에만 지웁니다.
    /// 이전 앱이 만든 항목이라 macOS 가 한 번 접근 허용을 물을 수 있습니다.
    public static func moveKeychainItem(from legacy: KeychainItem, to item: KeychainItem) -> Bool {
        guard !item.exists, legacy.exists, let value = legacy.read() else { return false }
        guard (try? item.save(value)) != nil, item.exists else { return false }
        try? legacy.delete()
        return true
    }

    private static func isDirectory(_ url: URL, _ fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
