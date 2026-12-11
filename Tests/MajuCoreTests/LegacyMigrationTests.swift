import Foundation
@testable import MajuCore
import Testing

@Suite("이전 이름 마루에서 옮기기")
struct LegacyMigrationTests {
    private func scratch() throws -> (UserDefaults, String, URL) {
        let suite = "app.maju.tests.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let dir = FileManager.default.temporaryDirectory.appending(path: "maju-migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (defaults, suite, dir)
    }

    private func cleanUp(_ suite: String, _ dir: URL) {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test("설정은 새 도메인에 없는 키만 복사하고 한 번만 시도")
    func settingsCopiedOnce() throws {
        let (defaults, suite, dir) = try scratch()
        defer { cleanUp(suite, dir) }
        defaults.set("ko-en", forKey: "direction")
        var keyMoves = 0
        let report = LegacyMigration.run(defaults: defaults,
                                         legacySettings: ["direction": "en-ko", "engine": "local", "dictionary": ["Maju"]],
                                         appSupport: dir, moveKey: { keyMoves += 1; return true })
        #expect(report == .init(settings: true, models: false, key: true))
        #expect(defaults.string(forKey: "direction") == "ko-en")
        #expect(defaults.string(forKey: "engine") == "local")
        #expect(defaults.stringArray(forKey: "dictionary") == ["Maju"])
        #expect(defaults.bool(forKey: LegacyMigration.markerKey))

        let again = LegacyMigration.run(defaults: defaults, legacySettings: ["other": 1],
                                        appSupport: dir, moveKey: { keyMoves += 1; return true })
        #expect(again == .init())
        #expect(defaults.object(forKey: "other") == nil)
        #expect(keyMoves == 1)
    }

    @Test("이전 설정이 없으면 아무것도 바꾸지 않음")
    func nothingToMigrate() throws {
        let (defaults, suite, dir) = try scratch()
        defer { cleanUp(suite, dir) }
        let report = LegacyMigration.run(defaults: defaults, legacySettings: nil, appSupport: dir, moveKey: { false })
        #expect(report == .init())
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "Maju").path))
    }

    @Test("모델 폴더를 옮기고 Cohere 검증 기록 이름을 바꿈")
    func modelsMoved() throws {
        let (defaults, suite, dir) = try scratch()
        defer { cleanUp(suite, dir) }
        let legacy = dir.appending(path: "Maru/Models", directoryHint: .isDirectory)
        try write("ggml", to: legacy.appending(path: "ggml-large-v3-turbo.bin"))
        try write("{}", to: legacy.appending(path: ".ggml-large-v3-turbo.bin.verified.json"))
        try write("{}", to: legacy.appending(path: "cohere-2.0-nano/.maru-verified.json"))
        // 새 이름으로 미리 만들어진 빈 폴더(예: 설정의 Finder에서 보기)는 덮어씁니다.
        try FileManager.default.createDirectory(at: dir.appending(path: "Maju/Models"), withIntermediateDirectories: true)

        let report = LegacyMigration.run(defaults: defaults, legacySettings: nil, appSupport: dir, moveKey: { false })
        #expect(report.models)
        let target = dir.appending(path: "Maju/Models")
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: target.appending(path: "ggml-large-v3-turbo.bin").path))
        #expect(fm.fileExists(atPath: target.appending(path: ".ggml-large-v3-turbo.bin.verified.json").path))
        #expect(fm.fileExists(atPath: target.appending(path: "cohere-2.0-nano/.maju-verified.json").path))
        #expect(!fm.fileExists(atPath: target.appending(path: "cohere-2.0-nano/.maru-verified.json").path))
        #expect(!fm.fileExists(atPath: dir.appending(path: "Maru").path))
    }

    @Test("새 모델 폴더에 내용이 있으면 합치지 않음")
    func existingModelsKept() throws {
        let (defaults, suite, dir) = try scratch()
        defer { cleanUp(suite, dir) }
        try write("old", to: dir.appending(path: "Maru/Models/ggml-large-v3-turbo.bin"))
        try write("new", to: dir.appending(path: "Maju/Models/ggml-large-v3-turbo.bin"))

        let report = LegacyMigration.run(defaults: defaults, legacySettings: nil, appSupport: dir, moveKey: { false })
        #expect(!report.models)
        let kept = try String(contentsOf: dir.appending(path: "Maju/Models/ggml-large-v3-turbo.bin"), encoding: .utf8)
        #expect(kept == "new")
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "Maru/Models/ggml-large-v3-turbo.bin").path))
    }
}
