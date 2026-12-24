import Foundation
import MajuCore
import Testing

@Suite("앱 자동 업데이트 규칙")
struct AppUpdateTests {
    @Test("SemanticVersion 파싱과 비교")
    func semanticVersionParsingAndOrder() {
        #expect(SemanticVersion("v0.1.1") == SemanticVersion(major: 0, minor: 1, patch: 1))
        #expect(SemanticVersion("0.2") == SemanticVersion(major: 0, minor: 2, patch: 0))
        #expect(SemanticVersion("V1.2.3+build42") == SemanticVersion(major: 1, minor: 2, patch: 3))
        #expect(SemanticVersion("v0.2.0-beta.1") == SemanticVersion(major: 0, minor: 2, patch: 0, prerelease: "beta.1"))
        #expect(SemanticVersion("") == nil)
        #expect(SemanticVersion("invalid") == nil)
        #expect(SemanticVersion("1") == nil)
        #expect(SemanticVersion("1.2.3-") == nil)
        #expect(SemanticVersion("1.2.3.4") == nil)

        let v011 = SemanticVersion("0.1.1")!
        let v012 = SemanticVersion("0.1.2")!
        let v020Beta1 = SemanticVersion("0.2.0-beta.1")!
        let v020Beta2 = SemanticVersion("0.2.0-beta.2")!
        let v020 = SemanticVersion("0.2.0")!
        let v100 = SemanticVersion("1.0.0")!

        #expect(v011 < v012)
        #expect(v012 < v020Beta1)
        #expect(v020Beta1 < v020Beta2)
        #expect(v020Beta2 < v020)
        #expect(v020 < v100)
        #expect(!(v012 < v012))
    }

    @Test("GitHub Releases 최신 판 JSON 정상 파싱")
    func parseValidRelease() throws {
        let json = """
        {
          "tag_name": "v0.1.2",
          "html_url": "https://github.com/lch5518/maju/releases/tag/v0.1.2",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-22T12:00:00Z",
          "body": "## What's New\\n- One-click auto-update\\n- Faster startup",
          "assets": [
            {
              "name": "Maju-0.1.2-arm64.dmg",
              "size": 8450000,
              "browser_download_url": "https://github.com/lch5518/maju/releases/download/v0.1.2/Maju-0.1.2-arm64.dmg"
            },
            {
              "name": "Maju-0.1.2-arm64.dmg.sha256",
              "size": 88,
              "browser_download_url": "https://github.com/lch5518/maju/releases/download/v0.1.2/Maju-0.1.2-arm64.dmg.sha256"
            }
          ]
        }
        """
        let info = try GitHubReleaseParser.parseLatestRelease(Data(json.utf8))
        #expect(info.version == SemanticVersion("0.1.2"))
        #expect(info.tagName == "v0.1.2")
        #expect(info.dmgName == "Maju-0.1.2-arm64.dmg")
        #expect(info.dmgSize == 8_450_000)
        #expect(info.sha256URL?.absoluteString.hasSuffix(".dmg.sha256") == true)
        #expect(info.shortSummary == "- One-click auto-update\n- Faster startup")
    }

    @Test("초안·프리릴리스·DMG 누락·신뢰할 수 없는 URL 거부")
    func rejectUnsafeOrIncompleteReleases() {
        let draftJSON = """
        {"tag_name":"v0.2.0","html_url":"https://github.com/lch5518/maju/releases/tag/v0.2.0","draft":true,"assets":[]}
        """
        #expect(throws: GitHubReleaseParser.ParseError.ignoredRelease) {
            try GitHubReleaseParser.parseLatestRelease(Data(draftJSON.utf8))
        }

        let prereleaseJSON = """
        {"tag_name":"v0.2.0-rc.1","html_url":"https://github.com/lch5518/maju/releases/tag/v0.2.0-rc.1","prerelease":true,"assets":[]}
        """
        #expect(throws: GitHubReleaseParser.ParseError.ignoredRelease) {
            try GitHubReleaseParser.parseLatestRelease(Data(prereleaseJSON.utf8))
        }

        let noDMGJSON = """
        {"tag_name":"v0.2.0","html_url":"https://github.com/lch5518/maju/releases/tag/v0.2.0","assets":[{"name":"notes.txt","size":10,"browser_download_url":"https://github.com/lch5518/maju/releases/download/v0.2.0/notes.txt"}]}
        """
        #expect(throws: GitHubReleaseParser.ParseError.missingDMGAsset) {
            try GitHubReleaseParser.parseLatestRelease(Data(noDMGJSON.utf8))
        }

        let httpDMGJSON = """
        {"tag_name":"v0.2.0","html_url":"https://github.com/lch5518/maju/releases/tag/v0.2.0","assets":[{"name":"Maju-0.2.0-arm64.dmg","size":10,"browser_download_url":"http://github.com/lch5518/maju/releases/download/v0.2.0/Maju-0.2.0-arm64.dmg"}]}
        """
        #expect(throws: GitHubReleaseParser.ParseError.untrustedURL("http://github.com/lch5518/maju/releases/download/v0.2.0/Maju-0.2.0-arm64.dmg")) {
            try GitHubReleaseParser.parseLatestRelease(Data(httpDMGJSON.utf8))
        }

        let foreignHostJSON = """
        {"tag_name":"v0.2.0","html_url":"https://github.com/lch5518/maju/releases/tag/v0.2.0","assets":[{"name":"Maju-0.2.0-arm64.dmg","size":10,"browser_download_url":"https://evil.example/Maju-0.2.0-arm64.dmg"}]}
        """
        #expect(throws: GitHubReleaseParser.ParseError.untrustedURL("https://evil.example/Maju-0.2.0-arm64.dmg")) {
            try GitHubReleaseParser.parseLatestRelease(Data(foreignHostJSON.utf8))
        }
    }

    @Test("SHA-256 파일 파서: 정상·다중 줄·파일명 불일치·잘못된 형식")
    func parseSHA256() {
        let validHash = "55707a9e82bce8a25323fd07773488d0548ee4fda96fb523d673216d2c0a5372"
        #expect(GitHubReleaseParser.parseSHA256("\(validHash)  Maju-0.1.1-arm64.dmg\n", expectedFileName: "Maju-0.1.1-arm64.dmg") == validHash)
        #expect(GitHubReleaseParser.parseSHA256("\(validHash.uppercased())\n", expectedFileName: "Maju-0.1.1-arm64.dmg") == validHash)
        #expect(GitHubReleaseParser.parseSHA256("\(validHash)  other.dmg\n", expectedFileName: "Maju-0.1.1-arm64.dmg") == nil)
        #expect(GitHubReleaseParser.parseSHA256("not-a-hash  Maju-0.1.1-arm64.dmg", expectedFileName: "Maju-0.1.1-arm64.dmg") == nil)
    }

    @Test("자동 확인 주기 및 배너 표시 정책")
    func checkPolicyAndBanner() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(UpdateCheckPolicy.shouldAutoCheck(enabled: true, isDemo: false, lastCheckedAt: nil, now: now))
        #expect(!UpdateCheckPolicy.shouldAutoCheck(enabled: false, isDemo: false, lastCheckedAt: nil, now: now))
        #expect(!UpdateCheckPolicy.shouldAutoCheck(enabled: true, isDemo: true, lastCheckedAt: nil, now: now))
        #expect(!UpdateCheckPolicy.shouldAutoCheck(
            enabled: true, isDemo: false,
            lastCheckedAt: now.addingTimeInterval(-3600), now: now
        ))
        #expect(UpdateCheckPolicy.shouldAutoCheck(
            enabled: true, isDemo: false,
            lastCheckedAt: now.addingTimeInterval(-UpdateCheckPolicy.automaticCheckInterval - 1), now: now
        ))

        let v011 = SemanticVersion("0.1.1")!
        let v012 = SemanticVersion("0.1.2")!
        let v013 = SemanticVersion("0.1.3")!
        #expect(UpdateCheckPolicy.shouldShowBanner(remote: v012, current: v011, dismissedVersion: nil))
        #expect(!UpdateCheckPolicy.shouldShowBanner(remote: v012, current: v011, dismissedVersion: "0.1.2"))
        #expect(UpdateCheckPolicy.shouldShowBanner(remote: v013, current: v011, dismissedVersion: "0.1.2"))
        #expect(!UpdateCheckPolicy.shouldShowBanner(remote: v011, current: v011, dismissedVersion: nil))
    }

    @Test("서명·번들 검증 규칙")
    func verificationRules() {
        #expect(UpdateVerificationRule.isValidTeamIdentifier("ABC1234567"))
        #expect(!UpdateVerificationRule.isValidTeamIdentifier("short"))
        #expect(!UpdateVerificationRule.isValidTeamIdentifier("abc1234567"))
        #expect(!UpdateVerificationRule.isValidTeamIdentifier("ABC12345\"7"))

        let req = UpdateVerificationRule.designatedRequirement(teamIdentifier: "ABC1234567")
        #expect(req?.contains("app.maju.Maju") == true)
        #expect(req?.contains("ABC1234567") == true)
        #expect(req?.contains("1.2.840.113635.100.6.1.13") == true)
        #expect(req?.contains("1.2.840.113635.100.6.2.6") == true)
        #expect(UpdateVerificationRule.designatedRequirement(teamIdentifier: "bad") == nil)

        let v012 = SemanticVersion("0.1.2")!
        #expect(UpdateVerificationRule.validateStagedBundle(bundleIdentifier: "app.maju.Maju", shortVersion: "0.1.2", expectedVersion: v012))
        #expect(!UpdateVerificationRule.validateStagedBundle(bundleIdentifier: "com.other.App", shortVersion: "0.1.2", expectedVersion: v012))
        #expect(!UpdateVerificationRule.validateStagedBundle(bundleIdentifier: "app.maju.Maju", shortVersion: "0.1.1", expectedVersion: v012))

        #expect(UpdateVerificationRule.isReplaceableBundlePath("/Applications/Maju.app"))
        #expect(!UpdateVerificationRule.isReplaceableBundlePath("/Volumes/Maju/Maju.app"))
        #expect(!UpdateVerificationRule.isReplaceableBundlePath("/private/var/folders/xx/AppTranslocation/abc/d/Maju.app"))
        #expect(!UpdateVerificationRule.isReplaceableBundlePath("/usr/local/bin/Maju"))
    }
}
