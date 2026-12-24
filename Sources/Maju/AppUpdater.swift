import AppKit
import CryptoKit
import Foundation
import MajuCore
import Observation
import Security
import Synchronization

/// GitHub Releases 기반 원클릭 앱 자동 업데이터.
///
/// 보안 보증:
/// 1. GitHub Releases API(`api.github.com`)와 HTTPS 내려받기만 허용(리다이렉트도 HTTPS 강제).
/// 2. 릴리스에 첨부된 `.sha256` 파일로 전체 DMG SHA-256 검증(누락·불일치 시 거부).
/// 3. 마운트한 `Maju.app` 의 Apple Developer ID 코드 서명과 Team ID 가 현재 실행 중인 앱과
///    정확히 일치하는지 `SecStaticCodeCheckValidityWithErrors` 로 검증(심볼릭 링크·다운그레이드 거부).
/// 4. 같은 볼륨 내 임시 경로로 복사한 뒤 원자적으로 교체하고 실패 시 자동 롤백.
@MainActor
@Observable
final class AppUpdater {
    enum State: Equatable {
        case idle
        case checking
        case upToDate(checkedAt: Date)
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, UpdateDownloadProgress)
        case verifying(ReleaseInfo)
        case installing(ReleaseInfo)
        /// 쓰기 권한이 없는 위치(DMG 직접 실행·읽기 전용 `/Applications`)에서 검증된 DMG 를 열어 준 경우.
        case openedVerifiedDMG(ReleaseInfo)
        case failed(String, release: ReleaseInfo?)

        var release: ReleaseInfo? {
            switch self {
            case .available(let r), .downloading(let r, _), .verifying(let r),
                 .installing(let r), .openedVerifiedDMG(let r):
                r
            case .failed(_, let r):
                r
            case .idle, .checking, .upToDate:
                nil
            }
        }

        var isBusy: Bool {
            switch self {
            case .checking, .downloading, .verifying, .installing: true
            default: false
            }
        }
    }

    enum ReadOnlyReason: Equatable, Sendable {
        case mountedVolume
        case appTranslocation
        case notWritable
    }

    enum InstallCapability: Equatable, Sendable {
        /// 현재 앱 번들을 원클릭으로 원자적 교체 후 자동 재시작 가능.
        case automatic(destination: URL, teamID: String)
        /// 서명·무결성 검증 후 DMG 를 열어 드래그 설치 안내.
        case openVerifiedDMG(teamID: String, reason: ReadOnlyReason)
        /// 개발자 서명 없는 로컬 빌드 또는 `swift run`: GitHub 릴리스 페이지로 안내.
        case manualOnly
    }

    let isDemo: Bool
    let currentVersion: SemanticVersion
    let currentBuild: String
    let capability: InstallCapability

    private(set) var state: State = .idle
    private(set) var lastCheckedAt: Date?

    /// 앱 시작 시 하루 한 번 자동으로 업데이트를 확인할지 (기본 켬).
    var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            Preferences.autoCheckUpdates = automaticallyChecksForUpdates
        }
    }

    /// 사용자가 메인 창 배너에서 '나중에'로 닫은 버전 (설정·메뉴에서는 계속 보임).
    private(set) var dismissedBannerVersion: String?

    /// 설치 직전 호출할 정리 훅 (실행 중인 통역 세션을 안전하게 종료).
    @ObservationIgnored var onBeforeRelaunch: (@MainActor () async -> Void)?

    @ObservationIgnored private var activeTask: Task<Void, Never>?

    init(options: LaunchOptions = .current) {
        self.isDemo = options.isDemo
        let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        self.currentVersion = SemanticVersion(bundleVersion) ?? SemanticVersion(major: 0, minor: 0, patch: 0)
        self.currentBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "dev"
        self.automaticallyChecksForUpdates = Preferences.autoCheckUpdates
        self.lastCheckedAt = Preferences.lastUpdateCheck
        self.dismissedBannerVersion = Preferences.dismissedUpdateVersion

        if let demo = options.demo {
            self.capability = .automatic(destination: URL(fileURLWithPath: "/Applications/Maju.app"),
                                         teamID: "DEMOTEAM01")
            if let demoVersionText = demo.updateVersion, let demoVersion = SemanticVersion(demoVersionText) {
                let release = ReleaseInfo(
                    version: demoVersion,
                    tagName: demoVersion.displayTag,
                    releasePageURL: GitHubReleaseParser.releasesPageURL,
                    dmgURL: URL(string: "https://github.com/lch5518/maju/releases/download/\(demoVersion.displayTag)/Maju-\(demoVersion.description)-arm64.dmg")!,
                    dmgName: "Maju-\(demoVersion.description)-arm64.dmg",
                    dmgSize: 8_400_000,
                    sha256URL: URL(string: "https://github.com/lch5518/maju/releases/download/\(demoVersion.displayTag)/Maju-\(demoVersion.description)-arm64.dmg.sha256")!,
                    notes: "Preview update release."
                )
                self.state = .available(release)
            }
        } else {
            self.capability = Self.detectInstallCapability()
        }
    }

    /// 메인 창 상단에 업데이트 배너를 표시할지.
    var showsBanner: Bool {
        switch state {
        case .available(let release):
            return UpdateCheckPolicy.shouldShowBanner(
                remote: release.version,
                current: currentVersion,
                dismissedVersion: dismissedBannerVersion
            )
        case .downloading, .verifying, .installing, .openedVerifiedDMG:
            return true
        case .failed(_, let release):
            return release != nil
        case .idle, .checking, .upToDate:
            return false
        }
    }

    /// 새 버전이 있거나 설치 진행 중인지 (메뉴 막대 팝업 표시용).
    var availableRelease: ReleaseInfo? {
        state.release
    }

    /// 앱 시작 후 조용히 한 번 확인 (자동 확인이 켜져 있고 마지막 확인 후 24시간 이상 지났을 때만).
    func checkAutomaticallyIfNeeded() {
        guard UpdateCheckPolicy.shouldAutoCheck(
            enabled: automaticallyChecksForUpdates,
            isDemo: isDemo,
            lastCheckedAt: lastCheckedAt
        ) else { return }
        checkForUpdates(userInitiated: false)
    }

    /// GitHub Releases 최신 판 확인.
    func checkForUpdates(userInitiated: Bool) {
        if isDemo {
            if case .available = state { return }
            state = .upToDate(checkedAt: Date())
            return
        }
        guard !state.isBusy else { return }
        state = .checking
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            do {
                let release = try await Self.fetchLatestRelease(currentVersion: self?.currentVersion)
                guard let self, !Task.isCancelled else { return }
                let now = Date()
                self.lastCheckedAt = now
                Preferences.lastUpdateCheck = now
                if UpdateCheckPolicy.isUpdateAvailable(remote: release.version, current: self.currentVersion) {
                    if userInitiated {
                        // 사용자가 직접 확인을 눌렀으면 이전에 닫았던 배너도 다시 표시합니다.
                        self.dismissedBannerVersion = nil
                        Preferences.dismissedUpdateVersion = nil
                    }
                    self.state = .available(release)
                } else {
                    self.state = .upToDate(checkedAt: now)
                }
            } catch is CancellationError {
                self?.state = .idle
            } catch {
                guard let self else { return }
                if userInitiated {
                    self.state = .failed(Self.describeError(error, lang: AppLanguage.active), release: nil)
                } else {
                    // 백그라운드 자동 확인 실패는 오프라인 환경에서 방해하지 않도록 조용히 무시합니다.
                    self.state = .idle
                }
            }
            self?.activeTask = nil
        }
    }

    /// 원클릭 업데이트 실행: 내려받기 → SHA-256 + Developer ID 서명 검증 → 원자적 교체 → 재시작.
    func installUpdate(_ release: ReleaseInfo) {
        if isDemo { return }
        guard !state.isBusy else { return }

        switch capability {
        case .manualOnly:
            NSWorkspace.shared.open(release.releasePageURL)
            return
        case .automatic(let destination, let teamID):
            runDownloadVerifyAndInstall(release: release, teamID: teamID, destination: destination)
        case .openVerifiedDMG(let teamID, _):
            runDownloadVerifyAndInstall(release: release, teamID: teamID, destination: nil)
        }
    }

    /// 진행 중인 내려받기 또는 확인 취소.
    func cancel() {
        let existingRelease = state.release
        activeTask?.cancel()
        activeTask = nil
        if let existingRelease {
            state = .available(existingRelease)
        } else {
            state = .idle
        }
    }

    /// 메인 창 배너를 현재 새 버전에 대해 닫습니다 (설정·메뉴에서는 계속 업데이트 가능).
    func dismissBanner() {
        if let release = state.release {
            if case .failed = state {
                state = .available(release)
            }
            dismissedBannerVersion = release.version.description
            Preferences.dismissedUpdateVersion = release.version.description
        } else if case .failed = state {
            state = .idle
        }
    }

    func openReleasePage(_ release: ReleaseInfo? = nil) {
        guard !isDemo else { return }
        NSWorkspace.shared.open(release?.releasePageURL ?? GitHubReleaseParser.releasesPageURL)
    }

    // MARK: - 내려받기 · 검증 · 설치 파이프라인

    private func runDownloadVerifyAndInstall(release: ReleaseInfo, teamID: String, destination: URL?) {
        state = .downloading(release, UpdateDownloadProgress(receivedBytes: 0, totalBytes: release.dmgSize))
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            var keepWorkDir = false
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("maju-update-\(UUID().uuidString)", isDirectory: true)
            defer {
                if !keepWorkDir { try? FileManager.default.removeItem(at: workDir) }
            }
            do {
                try FileManager.default.createDirectory(
                    at: workDir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                guard let shaURL = release.sha256URL else {
                    throw UpdaterError.missingChecksumAsset
                }
                let expectedSHA = try await Self.fetchExpectedSHA256(from: shaURL, expectedFileName: release.dmgName)
                try Task.checkCancellation()

                let dmgPath = workDir.appendingPathComponent(release.dmgName, isDirectory: false)
                let actualSHA = try await UpdateDownloader(
                    url: release.dmgURL,
                    destination: dmgPath,
                    expectedSize: release.dmgSize,
                    maxBytes: GitHubReleaseParser.maxDownloadBytes
                ) { received, total in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let self, case .downloading(let current, _) = self.state,
                                  current.version == release.version else { return }
                            self.state = .downloading(
                                release,
                                UpdateDownloadProgress(receivedBytes: received, totalBytes: total)
                            )
                        }
                    }
                }.run()

                guard actualSHA == expectedSHA else {
                    throw UpdaterError.checksumMismatch
                }
                try Task.checkCancellation()

                self?.state = .verifying(release)
                let stagedApp = try await Task.detached(priority: .userInitiated) {
                    try Self.extractAndVerifyApp(
                        dmgURL: dmgPath,
                        workDir: workDir,
                        expectedTeamID: teamID,
                        expectedVersion: release.version
                    )
                }.value
                try Task.checkCancellation()

                if let destination {
                    self?.state = .installing(release)
                    if let onBeforeRelaunch = self?.onBeforeRelaunch {
                        await onBeforeRelaunch()
                    }
                    try Self.launchSwapAndRelaunchHelper(
                        stagedApp: stagedApp,
                        destinationApp: destination,
                        workDir: workDir
                    )
                    keepWorkDir = true
                    NSApp.terminate(nil)
                } else {
                    // 쓰기 권한이 없는 위치: 서명·무결성이 검증된 DMG 를 열어 사용자가 드래그해 설치할 수 있게 합니다.
                    keepWorkDir = true
                    NSWorkspace.shared.open(dmgPath)
                    self?.state = .openedVerifiedDMG(release)
                }
            } catch is CancellationError {
                self?.state = .available(release)
            } catch {
                self?.state = .failed(Self.describeError(error, lang: AppLanguage.active), release: release)
            }
            self?.activeTask = nil
        }
    }

    // MARK: - 네트워크

    private nonisolated static func makeEphemeralSession(delegate: (any URLSessionTaskDelegate)? = nil,
                                                         queue: OperationQueue? = nil) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 15 * 60
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
    }

    private nonisolated static func fetchLatestRelease(currentVersion: SemanticVersion?) async throws -> ReleaseInfo {
        let redirectGuard = HTTPSRedirectDelegate()
        let session = makeEphemeralSession(delegate: redirectGuard)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: GitHubReleaseParser.latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Maju/\(currentVersion?.description ?? "0.0.0")", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdaterError.network("HTTP 응답이 아닙니다")
        }
        guard http.statusCode == 200 else {
            throw UpdaterError.httpStatus(http.statusCode)
        }
        return try GitHubReleaseParser.parseLatestRelease(data)
    }

    private nonisolated static func fetchExpectedSHA256(from url: URL, expectedFileName: String) async throws -> String {
        guard GitHubReleaseParser.isAllowedDownloadURL(url) else {
            throw UpdaterError.untrustedURL
        }
        let redirectGuard = HTTPSRedirectDelegate()
        let session = makeEphemeralSession(delegate: redirectGuard)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.setValue("Maju-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdaterError.missingChecksumAsset
        }
        guard data.count <= 4096,
              let text = String(data: data, encoding: .utf8),
              let hash = GitHubReleaseParser.parseSHA256(text, expectedFileName: expectedFileName) else {
            throw UpdaterError.invalidChecksumFormat
        }
        return hash
    }

    // MARK: - 번들 환경 및 서명 검증

    private static func detectInstallCapability() -> InstallCapability {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        guard bundleURL.pathExtension == "app",
              let teamID = currentAppTeamIdentifier(),
              UpdateVerificationRule.isValidTeamIdentifier(teamID) else {
            return .manualOnly
        }
        let path = bundleURL.path
        if path.contains("/AppTranslocation/") {
            return .openVerifiedDMG(teamID: teamID, reason: .appTranslocation)
        }
        if path.hasPrefix("/Volumes/") {
            return .openVerifiedDMG(teamID: teamID, reason: .mountedVolume)
        }
        let fm = FileManager.default
        let parent = bundleURL.deletingLastPathComponent()
        guard UpdateVerificationRule.isReplaceableBundlePath(path),
              fm.isWritableFile(atPath: path),
              fm.isWritableFile(atPath: parent.path) else {
            return .openVerifiedDMG(teamID: teamID, reason: .notWritable)
        }
        return .automatic(destination: bundleURL, teamID: teamID)
    }

    /// 현재 실행 중인 Maju 바이너리의 Apple Developer Team ID 를 Security 프레임워크로 읽습니다.
    /// ad-hoc 서명 또는 `swift run` 이면 `nil`.
    static func currentAppTeamIdentifier() -> String? {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any],
              let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String,
              UpdateVerificationRule.isValidTeamIdentifier(teamID) else {
            return nil
        }
        return teamID
    }

    /// DMG 를 읽기 전용으로 마운트하고 `Maju.app` 을 스테이징한 뒤,
    /// Apple Developer ID 서명·Team ID·번들 ID·버전 일치를 검증합니다.
    private nonisolated static func extractAndVerifyApp(dmgURL: URL,
                                                        workDir: URL,
                                                        expectedTeamID: String,
                                                        expectedVersion: SemanticVersion) throws -> URL {
        let mountPoint = try mountDMG(dmgURL)
        defer { detachDMG(mountPoint) }

        let mountedApp = mountPoint.appendingPathComponent("Maju.app", isDirectory: true)
        let values = try? mountedApp.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink != true else {
            throw UpdaterError.missingAppInDMG
        }

        let stagedDir = workDir.appendingPathComponent("staged", isDirectory: true)
        try FileManager.default.createDirectory(at: stagedDir, withIntermediateDirectories: true)
        let stagedApp = stagedDir.appendingPathComponent("Maju.app", isDirectory: true)

        try runTool("/usr/bin/ditto", arguments: ["--norsrc", mountedApp.path, stagedApp.path])
        try verifyCodeSignature(appURL: stagedApp, expectedTeamID: expectedTeamID)
        try verifyBundleMetadata(appURL: stagedApp, expectedVersion: expectedVersion)
        return stagedApp
    }

    private nonisolated static func mountDMG(_ dmgURL: URL) throws -> URL {
        let output = try runTool(
            "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-noautoopen", "-readonly", "-plist", dmgURL.path]
        )
        guard let plist = try PropertyListSerialization.propertyList(from: output, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let path = entities.compactMap({ $0["mount-point"] as? String }).first,
              !path.isEmpty else {
            throw UpdaterError.mountFailed
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private nonisolated static func detachDMG(_ mountPoint: URL) {
        _ = try? runTool("/usr/bin/hdiutil", arguments: ["detach", mountPoint.path, "-force"])
    }

    private nonisolated static func verifyCodeSignature(appURL: URL, expectedTeamID: String) throws {
        guard let reqString = UpdateVerificationRule.designatedRequirement(teamIdentifier: expectedTeamID) else {
            throw UpdaterError.signatureVerificationFailed
        }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(reqString as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            throw UpdaterError.signatureVerificationFailed
        }
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else {
            throw UpdaterError.signatureVerificationFailed
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        var errorCF: Unmanaged<CFError>?
        let status = SecStaticCodeCheckValidityWithErrors(staticCode, flags, requirement, &errorCF)
        errorCF?.release()
        guard status == errSecSuccess else {
            throw UpdaterError.signatureVerificationFailed
        }
    }

    private nonisolated static func verifyBundleMetadata(appURL: URL, expectedVersion: SemanticVersion) throws {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        let data = try Data(contentsOf: plistURL)
        guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UpdaterError.versionMismatch
        }
        let bundleID = dict["CFBundleIdentifier"] as? String
        let shortVersion = dict["CFBundleShortVersionString"] as? String
        guard UpdateVerificationRule.validateStagedBundle(
            bundleIdentifier: bundleID,
            shortVersion: shortVersion,
            expectedVersion: expectedVersion
        ) else {
            throw UpdaterError.versionMismatch
        }
    }

    /// 현재 프로세스가 종료되길 기다린 뒤 같은 볼륨에서 원자적으로 교체하고 새 Maju 를 여는 독립 도우미를 띄웁니다.
    private static func launchSwapAndRelaunchHelper(stagedApp: URL,
                                                    destinationApp: URL,
                                                    workDir: URL) throws {
        // 모든 경로는 셸 문자열 보간 없이 위치 인자($1..$4)로만 전달합니다.
        let script = #"""
        set -eu
        PID="$1"
        STAGED="$2"
        DEST="$3"
        WORKDIR="$4"
        NEW="${DEST}.maju-update-new"
        OLD="${DEST}.maju-update-old"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
          if [ "$i" -ge 150 ]; then
            break
          fi
          /bin/sleep 0.1
          i=$((i + 1))
        done

        /bin/rm -rf "$NEW" "$OLD"
        /usr/bin/ditto --norsrc "$STAGED" "$NEW"
        /usr/bin/xattr -dr com.apple.quarantine "$NEW" 2>/dev/null || true

        if /bin/mv "$DEST" "$OLD"; then
          if /bin/mv "$NEW" "$DEST"; then
            /bin/rm -rf "$OLD" "$WORKDIR"
          else
            /bin/mv "$OLD" "$DEST" 2>/dev/null || true
            /bin/rm -rf "$NEW" "$WORKDIR"
            exit 1
          fi
        else
          /bin/rm -rf "$NEW" "$WORKDIR"
          exit 1
        fi

        /usr/bin/open "$DEST"
        """#

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "_",
            String(ProcessInfo.processInfo.processIdentifier),
            stagedApp.path,
            destinationApp.path,
            workDir.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    @discardableResult
    private nonisolated static func runTool(_ path: String, arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdaterError.toolFailed(URL(fileURLWithPath: path).lastPathComponent, process.terminationStatus)
        }
        return data
    }

    // MARK: - 오류 문구

    enum UpdaterError: Error {
        case untrustedURL
        case httpStatus(Int)
        case network(String)
        case downloadTooLarge
        case missingChecksumAsset
        case invalidChecksumFormat
        case checksumMismatch
        case mountFailed
        case missingAppInDMG
        case signatureVerificationFailed
        case versionMismatch
        case toolFailed(String, Int32)
    }

    static func describeError(_ error: Error, lang: AppLanguage) -> String {
        if let e = error as? UpdaterError {
            switch e {
            case .untrustedURL:
                return L("허용되지 않은 업데이트 주소입니다.", "Untrusted update URL.", lang: lang)
            case .httpStatus(403):
                return L("GitHub API 요청 한도에 도달했습니다. 잠시 후 다시 시도하세요.",
                         "GitHub API rate limit reached. Please try again later.", lang: lang)
            case .httpStatus(let code):
                return L("업데이트 서버 오류 (HTTP \(code)).", "Update server error (HTTP \(code)).", lang: lang)
            case .network(let detail):
                return detail
            case .downloadTooLarge:
                return L("업데이트 파일 크기가 허용 범위를 넘습니다.", "Update file exceeds maximum allowed size.", lang: lang)
            case .missingChecksumAsset, .invalidChecksumFormat:
                return L("릴리스의 SHA-256 검증 파일을 찾을 수 없습니다. GitHub에서 직접 확인하세요.",
                         "Could not verify the release SHA-256 checksum file. Please check GitHub Releases.", lang: lang)
            case .checksumMismatch:
                return L("내려받은 파일의 SHA-256 체크섬이 일치하지 않아 설치를 중단했습니다.",
                         "Downloaded file SHA-256 mismatch. Installation aborted.", lang: lang)
            case .mountFailed, .missingAppInDMG:
                return L("업데이트 디스크 이미지를 열지 못했습니다.", "Could not open the downloaded update disk image.", lang: lang)
            case .signatureVerificationFailed:
                return L("앱의 Apple Developer ID 서명이 일치하지 않아 설치를 중단했습니다.",
                         "Apple Developer ID signature verification failed. Installation aborted.", lang: lang)
            case .versionMismatch:
                return L("업데이트 번들의 버전 정보가 일치하지 않아 설치를 중단했습니다.",
                         "Update bundle version mismatch. Installation aborted.", lang: lang)
            case .toolFailed(let name, let status):
                return L("업데이트 준비 중 오류 (\(name), 코드 \(status)).",
                         "Update preparation failed (\(name), exit \(status)).", lang: lang)
            }
        }
        if let parse = error as? GitHubReleaseParser.ParseError {
            switch parse {
            case .ignoredRelease, .missingDMGAsset:
                return L("설치 가능한 새 macOS 릴리스가 아직 없습니다.",
                         "No installable macOS release found yet.", lang: lang)
            case .invalidJSON, .invalidVersion, .untrustedURL:
                return L("릴리스 정보를 읽지 못했습니다.", "Could not parse release metadata.", lang: lang)
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return L("인터넷에 연결되어 있지 않습니다.", "No internet connection.", lang: lang)
            case .timedOut:
                return L("업데이트 확인 시간이 초과되었습니다.", "Update request timed out.", lang: lang)
            default:
                return L("네트워크 오류로 업데이트를 확인하지 못했습니다.", "Network error while checking for updates.", lang: lang)
            }
        }
        return L("업데이트를 완료하지 못했습니다.", "Update could not be completed.", lang: lang)
    }
}

/// 모든 HTTP 리다이렉트에서 HTTPS 만 허용하는 델리게이트.
private final class HTTPSRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if request.url?.scheme?.lowercased() == "https" {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}

/// 스트리밍으로 DMG 를 내려받으며 실시간으로 SHA-256 을 계산하는 다운로더.
private final class UpdateDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let destination: URL
    private let expectedSize: Int64
    private let maxBytes: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let queue: OperationQueue

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var continuation: CheckedContinuation<String, Error>?
    private var hasher = SHA256()
    private var received: Int64 = 0
    private var total: Int64
    private var lastReport = ContinuousClock.now - .seconds(1)
    private var failure: Error?
    private var cancelRequested = false

    init(url: URL,
         destination: URL,
         expectedSize: Int64,
         maxBytes: Int64,
         onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.url = url
        self.destination = destination
        self.expectedSize = expectedSize
        self.maxBytes = maxBytes
        self.total = expectedSize
        self.onProgress = onProgress
        self.queue = OperationQueue()
        self.queue.maxConcurrentOperationCount = 1
        self.queue.name = "app.maju.updater.download"
        self.queue.qualityOfService = .userInitiated
    }

    func run() async throws -> String {
        guard GitHubReleaseParser.isAllowedDownloadURL(url) else {
            throw AppUpdater.UpdaterError.untrustedURL
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                queue.addOperation { self.begin(c) }
            }
        } onCancel: {
            queue.addOperation {
                self.cancelRequested = true
                self.task?.cancel()
                if self.task == nil, let c = self.continuation {
                    self.continuation = nil
                    c.resume(throwing: CancellationError())
                }
            }
        }
    }

    private func begin(_ c: CheckedContinuation<String, Error>) {
        if cancelRequested { c.resume(throwing: CancellationError()); return }
        continuation = c
        let fm = FileManager.default
        fm.createFile(atPath: destination.path, contents: nil)
        do {
            handle = try FileHandle(forWritingTo: destination)
        } catch {
            complete(error)
            return
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 30 * 60
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        self.session = session
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("Maju-Updater", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if request.url?.scheme?.lowercased() == "https" {
            completionHandler(request)
        } else {
            failure = AppUpdater.UpdaterError.untrustedURL
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            failure = AppUpdater.UpdaterError.network("HTTP 응답이 아닙니다")
            completionHandler(.cancel)
            return
        }
        guard http.statusCode == 200 else {
            failure = AppUpdater.UpdaterError.httpStatus(http.statusCode)
            completionHandler(.cancel)
            return
        }
        let expected = http.expectedContentLength
        if expected > maxBytes {
            failure = AppUpdater.UpdaterError.downloadTooLarge
            completionHandler(.cancel)
            return
        }
        if expected > 0 {
            total = expected
        }
        onProgress(0, total)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        if received + Int64(data.count) > maxBytes {
            failure = AppUpdater.UpdaterError.downloadTooLarge
            dataTask.cancel()
            return
        }
        do {
            try handle?.write(contentsOf: data)
        } catch {
            failure = error
            dataTask.cancel()
            return
        }
        hasher.update(data: data)
        received += Int64(data.count)
        let now = ContinuousClock.now
        if now - lastReport >= .milliseconds(180) || (total > 0 && received >= total) {
            lastReport = now
            onProgress(received, total)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if cancelRequested {
            complete(CancellationError())
            return
        }
        if let failure {
            complete(failure)
            return
        }
        if let error {
            complete(error)
            return
        }
        onProgress(received, max(total, received))
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        complete(nil, digest: digest)
    }

    private func complete(_ error: Error?, digest: String? = nil) {
        try? handle?.close()
        handle = nil
        session?.finishTasksAndInvalidate()
        session = nil
        task = nil
        guard let c = continuation else { return }
        continuation = nil
        if let error {
            c.resume(throwing: error)
        } else if let digest {
            c.resume(returning: digest)
        } else {
            c.resume(throwing: CancellationError())
        }
    }
}
