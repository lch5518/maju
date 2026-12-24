import Foundation

/// 의미론적 버전(SemVer) 비교. 앞의 `v`/`V` 접두사와 선택적 프리릴리스(`-beta.1`)를 지원합니다.
public struct SemanticVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// `-` 뒤의 프리릴리스 식별자(예: `beta.1`). 정식 릴리스는 `nil`.
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        let trimmed = prerelease?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prerelease = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        // 빌드 메타데이터(`+...`)는 SemVer 규칙상 비교에서 제외합니다.
        if let plus = text.firstIndex(of: "+") {
            text = String(text[..<plus])
        }
        guard !text.isEmpty else { return nil }
        let mainPart: String
        let prereleasePart: String?
        if let dash = text.firstIndex(of: "-") {
            mainPart = String(text[..<dash])
            let tail = String(text[text.index(after: dash)...])
            guard !tail.isEmpty else { return nil }
            prereleasePart = tail
        } else {
            mainPart = text
            prereleasePart = nil
        }
        let parts = mainPart.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        let nums = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber) else { return nil }
            return Int(part)
        }
        guard nums.count == parts.count else { return nil }
        self.major = nums[0]
        self.minor = nums[1]
        self.patch = nums.count == 3 ? nums[2] : 0
        self.prerelease = prereleasePart
    }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        if let prerelease { return "\(base)-\(prerelease)" }
        return base
    }

    public var displayTag: String { "v\(description)" }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (nil, .some): return false   // 정식 판이 프리릴리스보다 높음
        case (.some, nil): return true
        case let (.some(a), .some(b)):
            return comparePrerelease(a, b)
        }
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.split(separator: ".")
        let b = rhs.split(separator: ".")
        for (x, y) in zip(a, b) where x != y {
            if let nx = Int(x), let ny = Int(y) { return nx < ny }
            if Int(x) != nil { return true }
            if Int(y) != nil { return false }
            return x < y
        }
        return a.count < b.count
    }
}

/// GitHub Releases 최신 판 메타데이터.
public struct ReleaseInfo: Equatable, Sendable {
    public let version: SemanticVersion
    public let tagName: String
    public let releasePageURL: URL
    public let dmgURL: URL
    public let dmgName: String
    public let dmgSize: Int64
    public let sha256URL: URL?
    public let notes: String
    public let publishedAt: Date?

    public init(version: SemanticVersion,
                tagName: String,
                releasePageURL: URL,
                dmgURL: URL,
                dmgName: String,
                dmgSize: Int64,
                sha256URL: URL?,
                notes: String,
                publishedAt: Date? = nil) {
        self.version = version
        self.tagName = tagName
        self.releasePageURL = releasePageURL
        self.dmgURL = dmgURL
        self.dmgName = dmgName
        self.dmgSize = dmgSize
        self.sha256URL = sha256URL
        self.notes = notes
        self.publishedAt = publishedAt
    }

    /// 릴리스 노트 첫 몇 줄을 짧게 추린 요약 (없으면 nil).
    public var shortSummary: String? {
        let lines = notes
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("```") }
        guard !lines.isEmpty else { return nil }
        return lines.prefix(3).joined(separator: "\n")
    }
}

/// 업데이트 내려받기 진행 상태.
public struct UpdateDownloadProgress: Equatable, Sendable {
    public let receivedBytes: Int64
    public let totalBytes: Int64

    public init(receivedBytes: Int64, totalBytes: Int64) {
        self.receivedBytes = max(0, receivedBytes)
        self.totalBytes = max(0, totalBytes)
    }

    public var fraction: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, max(0, Double(receivedBytes) / Double(totalBytes)))
    }

    public var percent: Int? {
        fraction.map { Int(($0 * 100).rounded()) }
    }
}

/// GitHub Releases 응답 파싱과 URL·체크섬 검증 규칙.
public enum GitHubReleaseParser {
    public static let repositoryOwner = "lch5518"
    public static let repositoryName = "maju"
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/lch5518/maju/releases/latest")!
    public static let releasesPageURL = URL(string: "https://github.com/lch5518/maju/releases")!

    /// 내려받기 허용 최대 크기 (500 MB — 현재 앱 DMG 는 약 8 MB).
    public static let maxDownloadBytes: Int64 = 500 * 1024 * 1024

    public enum ParseError: Error, Equatable, Sendable {
        case invalidJSON
        case ignoredRelease
        case invalidVersion(String)
        case missingDMGAsset
        case untrustedURL(String)
    }

    private struct RawRelease: Decodable {
        let tag_name: String
        let html_url: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let published_at: String?
        let assets: [RawAsset]?
    }

    private struct RawAsset: Decodable {
        let name: String
        let size: Int64?
        let browser_download_url: String
    }

    /// 허용된 GitHub 호스트인지 확인합니다 (HTTPS 전용).
    public static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if host == "github.com" || host == "api.github.com" {
            return true
        }
        return host.hasSuffix(".githubusercontent.com")
    }

    /// GitHub `/releases/latest` JSON 본문을 파싱합니다.
    public static func parseLatestRelease(_ data: Data) throws -> ReleaseInfo {
        let raw: RawRelease
        do {
            raw = try JSONDecoder().decode(RawRelease.self, from: data)
        } catch {
            throw ParseError.invalidJSON
        }
        if raw.draft == true || raw.prerelease == true {
            throw ParseError.ignoredRelease
        }
        guard let version = SemanticVersion(raw.tag_name) else {
            throw ParseError.invalidVersion(raw.tag_name)
        }
        guard let pageURL = URL(string: raw.html_url), isAllowedDownloadURL(pageURL) else {
            throw ParseError.untrustedURL(raw.html_url)
        }
        let assets = raw.assets ?? []
        let expectedPrefix = "Maju-\(version.description)-"
        // 우선순위: Maju-<version>-arm64.dmg → *arm64*.dmg → *.dmg
        let dmgAsset = assets.first { $0.name == "\(expectedPrefix)arm64.dmg" }
            ?? assets.first { $0.name.lowercased().hasSuffix("arm64.dmg") }
            ?? assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        guard let dmgAsset else {
            throw ParseError.missingDMGAsset
        }
        guard let dmgURL = URL(string: dmgAsset.browser_download_url), isAllowedDownloadURL(dmgURL) else {
            throw ParseError.untrustedURL(dmgAsset.browser_download_url)
        }
        let shaAsset = assets.first { $0.name == "\(dmgAsset.name).sha256" }
            ?? assets.first { $0.name.lowercased().hasSuffix(".dmg.sha256") }
        let shaURL: URL?
        if let shaAsset {
            guard let url = URL(string: shaAsset.browser_download_url), isAllowedDownloadURL(url) else {
                throw ParseError.untrustedURL(shaAsset.browser_download_url)
            }
            shaURL = url
        } else {
            shaURL = nil
        }

        let publishedAt: Date? = raw.published_at.flatMap {
            ISO8601DateFormatter().date(from: $0)
        }
        return ReleaseInfo(
            version: version,
            tagName: raw.tag_name,
            releasePageURL: pageURL,
            dmgURL: dmgURL,
            dmgName: dmgAsset.name,
            dmgSize: max(0, dmgAsset.size ?? 0),
            sha256URL: shaURL,
            notes: raw.body ?? "",
            publishedAt: publishedAt
        )
    }

    /// `shasum -a 256` 출력(`"<64-hex>  Maju-0.1.2-arm64.dmg"`) 또는 64자리 16진수 문자열에서 SHA-256 다이제스트를 꺼냅니다.
    /// 파일 이름이 함께 적혀 있으면 기대 파일명과 일치하는 줄을 우선합니다.
    public static func parseSHA256(_ text: String, expectedFileName: String? = nil) -> String? {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        func extract(_ line: String) -> (hash: String, name: String?)? {
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard let first = parts.first else { return nil }
            let candidate = String(first).lowercased()
            guard candidate.count == 64,
                  candidate.unicodeScalars.allSatisfy({
                      ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
                  }) else {
                return nil
            }
            let fileName: String? = parts.count > 1
                ? String(parts[1]).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "*", with: "")
                : nil
            return (candidate, fileName)
        }

        let parsed = lines.compactMap(extract)
        guard !parsed.isEmpty else { return nil }
        if let expectedFileName {
            if let exact = parsed.first(where: { $0.name == expectedFileName }) {
                return exact.hash
            }
            // 파일 이름이 아예 적혀 있지 않은 단일 해시 줄만 허용 (다른 파일 이름이 적혀 있으면 거부).
            if parsed.count == 1, parsed[0].name == nil {
                return parsed[0].hash
            }
            return nil
        }
        return parsed.first?.hash
    }
}

/// 자동 업데이트 확인 주기 및 새 버전 판별 정책.
public enum UpdateCheckPolicy {
    /// 자동 확인 최소 간격 (24시간).
    public static let automaticCheckInterval: TimeInterval = 24 * 60 * 60

    public static func shouldAutoCheck(enabled: Bool,
                                       isDemo: Bool,
                                       lastCheckedAt: Date?,
                                       now: Date = Date()) -> Bool {
        guard enabled, !isDemo else { return false }
        guard let lastCheckedAt else { return true }
        return now.timeIntervalSince(lastCheckedAt) >= automaticCheckInterval
    }

    /// 원격 버전이 현재 버전보다 새 버전인지 판별합니다.
    public static func isUpdateAvailable(remote: SemanticVersion, current: SemanticVersion) -> Bool {
        remote > current
    }

    /// 메인 창 상단 배너를 보여줄지 (사용자가 해당 버전을 '나중에'로 닫지 않았을 때만).
    public static func shouldShowBanner(remote: SemanticVersion,
                                        current: SemanticVersion,
                                        dismissedVersion: String?) -> Bool {
        guard isUpdateAvailable(remote: remote, current: current) else { return false }
        guard let dismissedVersion, let skipped = SemanticVersion(dismissedVersion) else { return true }
        return remote > skipped
    }
}

/// 업데이트 바이너리 코드 서명·메타데이터 검증 규칙.
public enum UpdateVerificationRule {
    public static let expectedBundleIdentifier = "app.maju.Maju"

    /// Apple Team ID 형식(영문 대문자 + 숫자 10자리)인지 검사합니다.
    public static func isValidTeamIdentifier(_ teamID: String) -> Bool {
        teamID.count == 10 && teamID.unicodeScalars.allSatisfy {
            ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x30 && $0.value <= 0x39)
        }
    }

    /// 현재 실행 중인 앱과 같은 Apple Developer ID Team ID 로 서명된 Maju 번들인지 검증하는 Security 요구식.
    public static func designatedRequirement(bundleIdentifier: String = expectedBundleIdentifier,
                                             teamIdentifier: String) -> String? {
        guard isValidTeamIdentifier(teamIdentifier),
              !bundleIdentifier.isEmpty,
              !bundleIdentifier.contains("\"") else {
            return nil
        }
        return "anchor apple generic and identifier \"\(bundleIdentifier)\" and certificate leaf[subject.OU] = \"\(teamIdentifier)\" and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */"
    }

    /// 스테이징된 앱 번들의 식별자와 버전이 기대한 업데이트와 일치하는지 검사합니다 (다운그레이드·재전송 방지).
    public static func validateStagedBundle(bundleIdentifier: String?,
                                            shortVersion: String?,
                                            expectedVersion: SemanticVersion) -> Bool {
        guard bundleIdentifier == expectedBundleIdentifier,
              let shortVersion,
              let parsed = SemanticVersion(shortVersion) else {
            return false
        }
        return parsed == expectedVersion
    }

    /// 설치 경로가 자동 교체 가능한 정상 위치인지 검사합니다 (DMG 읽기 전용 볼륨·App Translocation 제외).
    public static func isReplaceableBundlePath(_ path: String) -> Bool {
        guard path.hasSuffix(".app") else { return false }
        if path.hasPrefix("/Volumes/") { return false }
        if path.contains("/AppTranslocation/") { return false }
        return true
    }
}
