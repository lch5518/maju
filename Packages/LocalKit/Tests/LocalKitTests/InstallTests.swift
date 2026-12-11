import CryptoKit
import Foundation
import Network
import Synchronization
import Testing
@testable import LocalKit

/// Minimal HTTP/1.1 file server on 127.0.0.1 for installer tests (no external network).
/// Supports `Range: bytes=N-`, can cut a response short once per path, can serve wrong bytes,
/// and can pace a body so a test has time to cancel.
final class LoopbackFileServer: @unchecked Sendable {
    struct Request: Sendable { let path: String; let range: Int64? }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "maju.test.http")
    private let files: [String: Data]
    let requests = Mutex<[Request]>([])
    /// path → bytes to send before dropping the connection (applies once).
    let cutOnce = Mutex<[String: Int]>([:])
    /// Bytes per 20 ms tick (0 = all at once).
    let pace = Mutex<Int>(0)
    /// path → replacement body (same length, wrong content).
    let corrupt = Mutex<[String: Data]>([:])
    /// Ignore Range headers (answer 200 with the whole body).
    let ignoreRange = Mutex<Bool>(false)
    private(set) var port: UInt16 = 0

    init(files: [String: Data]) throws {
        self.files = files
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in if case .ready = state { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in self?.serve(c) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    deinit { listener.cancel() }

    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)/\(path)")! }
    func count(_ path: String) -> Int { requests.withLock { $0.filter { $0.path == path }.count } }
    var total: Int { requests.withLock { $0.count } }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        receiveHeader(c, buffer: Data())
    }

    private func receiveHeader(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(c, header: String(decoding: buf[..<end.lowerBound], as: UTF8.self))
            } else if !done, error == nil {
                self.receiveHeader(c, buffer: buf)
            } else {
                c.cancel()
            }
        }
    }

    private func respond(_ c: NWConnection, header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let path = String(lines.first?.split(separator: " ").dropFirst().first?.dropFirst() ?? "")
        var range: Int64?
        for l in lines where l.lowercased().hasPrefix("range:") {
            let v = l.split(separator: "=").last.map(String.init) ?? ""
            range = Int64(v.split(separator: "-").first ?? "")
        }
        requests.withLock { $0.append(Request(path: path, range: range)) }
        guard var body = files[path] else {
            send(c, Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), close: true)
            return
        }
        if let bad = corrupt.withLock({ $0[path] }) { body = bad }
        let total = body.count
        var head: String
        if let start = range, !ignoreRange.withLock({ $0 }), start > 0, start < Int64(total) {
            body = body.subdata(in: Int(start)..<total)
            head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(total - 1)/\(total)\r\n"
        } else {
            head = "HTTP/1.1 200 OK\r\n"
        }
        head += "Content-Length: \(body.count)\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n"
        let cut = cutOnce.withLock { m -> Int? in m.removeValue(forKey: path) }
        send(c, Data(head.utf8), close: false)
        let toSend = cut.map { body.prefix($0) } ?? body
        stream(c, Data(toSend), close: true)
    }

    private func stream(_ c: NWConnection, _ data: Data, close: Bool) {
        let step = pace.withLock { $0 }
        guard step > 0, data.count > step else { send(c, data, close: close); return }
        c.send(content: data.prefix(step), completion: .contentProcessed { [weak self] error in
            guard error == nil else { c.cancel(); return }
            self?.queue.asyncAfter(deadline: .now() + 0.02) { self?.stream(c, Data(data.dropFirst(step)), close: close) }
        })
    }

    private func send(_ c: NWConnection, _ data: Data, close: Bool) {
        c.send(content: data, completion: .contentProcessed { _ in if close { c.cancel() } })
    }
}

enum InstallFixture {
    static func data(_ n: Int, seed: UInt8) -> Data {
        var d = Data(count: n)
        for i in 0..<n { d[i] = UInt8(truncatingIfNeeded: i &* 31 &+ Int(seed)) }
        return d
    }

    static func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    static let files: [String: Data] = [
        "enc/weights/weight.bin": data(3_000_000, seed: 1),
        "enc/model.mil": data(20_000, seed: 2),
        "dec/weights/weight.bin": data(1_500_000, seed: 3),
        "vocab.json": data(4_000, seed: 4),
    ]

    static func spec(_ server: LoopbackFileServer, revision: String = "rev1") -> ModelSpec {
        let order = ["enc/model.mil", "enc/weights/weight.bin", "dec/weights/weight.bin", "vocab.json"]
        return ModelSpec(model: .cohereNano, layout: .directory("test-model-\(revision)"), source: "loopback",
                         revision: revision, files: order.map { p in
                             ModelFile(path: p, size: Int64(files[p]!.count), sha256: sha(files[p]!), url: server.url(p))
                         })
    }

    static func tempRoot() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("maju-install-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

final class ProgressLog: Sendable {
    let items = Mutex<[InstallProgress]>([])
    func record(_ p: InstallProgress) { items.withLock { $0.append(p) } }
    var all: [InstallProgress] { items.withLock { $0 } }
}

@Suite("Model installer (loopback HTTP)", .serialized)
struct InstallTests {
    @Test func multiFileInstallIsVerifiedAtomicAndOffline() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        let installer = Installer(allowInsecureLoopback: true)
        let progress = ProgressLog()
        #expect(!LocalModels.installed(spec, in: root))
        try await installer.install(spec, in: root) { progress.record($0) }
        #expect(LocalModels.installed(spec, in: root))
        let dir = LocalModels.location(spec, in: root)
        for f in spec.files {
            #expect(try Data(contentsOf: dir.appendingPathComponent(f.path)) == InstallFixture.files[f.path])
        }
        // Only the final directory remains: no staging, no .part files.
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(names == ["test-model-rev1"], "\(names)")
        let record = try #require(LocalModels.readDirectoryRecord(dir.appendingPathComponent(LocalModels.directoryRecordName)))
        #expect(record.revision == "rev1" && record.files.map(\.path) == spec.files.map(\.path))
        // Progress: monotonic, ends complete.
        let bytes = progress.all.map(\.completedBytes)
        #expect(bytes == bytes.sorted())
        #expect(progress.all.last?.phase == .finishing && progress.all.last?.completedBytes == spec.totalBytes)
        // Installed → no request at all (no hashing, no network).
        let before = server.total
        try await installer.install(spec, in: root, progress: nil)
        #expect(server.total == before)
        #expect(server.total == spec.files.count)
    }

    @Test func interruptedTransferResumesWithRange() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        server.cutOnce.withLock { $0["enc/weights/weight.bin"] = 2_000_000 }
        let installer = Installer(allowInsecureLoopback: true)
        await #expect(throws: LocalKitError.self) { try await installer.install(spec, in: root, progress: nil) }
        #expect(!LocalModels.installed(spec, in: root))
        // The verified first file and the partial second one are kept.
        let resumable = Installer.resumableBytes(spec, in: root)
        // (How much arrives before the cut varies: URLSession drops the bytes still in flight.)
        #expect(resumable > 20_000 && resumable <= 20_000 + 2_000_000, "\(resumable)")
        try await installer.install(spec, in: root, progress: nil)
        #expect(LocalModels.installed(spec, in: root))
        let ranges = server.requests.withLock { $0.filter { $0.path == "enc/weights/weight.bin" }.map(\.range) }
        #expect(ranges.count == 2 && ranges[0] == nil && ranges[1] == resumable - 20_000 && (ranges[1] ?? 0) > 0, "\(ranges)")
        // The first file was not fetched again.
        #expect(server.count("enc/model.mil") == 1)
    }

    @Test func serverIgnoringRangeRestartsThatFile() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        server.cutOnce.withLock { $0["dec/weights/weight.bin"] = 700_000 }
        let installer = Installer(allowInsecureLoopback: true)
        _ = try? await installer.install(spec, in: root, progress: nil)
        server.ignoreRange.withLock { $0 = true }
        try await installer.install(spec, in: root, progress: nil)
        #expect(LocalModels.installed(spec, in: root))
    }

    @Test func cancelKeepsPartialAndRetryCompletes() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        server.pace.withLock { $0 = 32_000 }   // ~1.6 MB/s: the 3 MB file takes ~2 s
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        let installer = Installer(allowInsecureLoopback: true)
        let progress = ProgressLog()
        let task = Task { try await installer.install(spec, in: root) { progress.record($0) } }
        while (progress.all.last?.completedBytes ?? 0) < 300_000 { try await Task.sleep(nanoseconds: 20_000_000) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // The job really stopped (no waiter left) and kept the bytes.
        for _ in 0..<100 where !(await installer.isIdle) { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(await installer.isIdle)
        #expect(Installer.resumableBytes(spec, in: root) > 0)
        #expect(!LocalModels.installed(spec, in: root))
        server.pace.withLock { $0 = 0 }
        try await installer.install(spec, in: root, progress: nil)
        #expect(LocalModels.installed(spec, in: root))
    }

    /// Regression: the last waiter cancels, and a caller retries at once — while the cancelled job is still
    /// winding down. The retry must not join the dying job (it used to fail with CancellationError); it gets a
    /// fresh job that starts only after the old writer stopped, and resumes from the kept partial bytes.
    @Test func immediateRetryAfterLastWaiterCancelsStartsFreshAfterOldWriterStops() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        server.pace.withLock { $0 = 32_000 }
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        // The cancelled job takes 0.4 s more to end, holding the cancel → retry window open deterministically.
        let hooks = Installer.TestHooks(windDown: 0.4)
        let installer = Installer(allowInsecureLoopback: true, testHooks: hooks)
        let progress = ProgressLog()
        let first = Task { try await installer.install(spec, in: root) { progress.record($0) } }
        while (progress.all.last?.completedBytes ?? 0) < 300_000 { try await Task.sleep(nanoseconds: 20_000_000) }
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(!(await installer.isIdle))            // the cancelled writer is still winding down
        // Retry right away, from two callers (they share one fresh job); no waiting for idle.
        server.pace.withLock { $0 = 0 }
        let retryProgress = ProgressLog()
        async let a: Void = installer.install(spec, in: root) { retryProgress.record($0) }
        async let b: Void = installer.install(spec, in: root, progress: nil)
        _ = try await (a, b)
        #expect(LocalModels.installed(spec, in: root))
        #expect(hooks.peakWriters == 1)   // never two writers in the staging directory
        // Partial bytes were kept: the interrupted file resumed with a Range; verified files were not fetched again.
        let ranges = server.requests.withLock { $0.filter { $0.path == "enc/weights/weight.bin" }.map(\.range) }
        #expect(ranges.count == 2 && ranges[0] == nil && (ranges[1] ?? 0) > 0, "\(ranges)")
        #expect(server.count("enc/model.mil") == 1)
        #expect(server.count("dec/weights/weight.bin") == 1 && server.count("vocab.json") == 1)
        #expect((retryProgress.all.first?.completedBytes ?? 0) > 20_000)   // retry starts from the kept bytes
        #expect(await installer.isIdle)
    }

    /// A retry that comes before the cancelled caller's abandonment is processed simply keeps the running job.
    @Test func retryWhileAnotherCallerStillWaitsKeepsTheSameJob() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        server.pace.withLock { $0 = 64_000 }
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        let hooks = Installer.TestHooks(windDown: 0.4)
        let installer = Installer(allowInsecureLoopback: true, testHooks: hooks)
        let keeper = Task { try await installer.install(spec, in: root, progress: nil) }
        let leaver = Task { try await installer.install(spec, in: root, progress: nil) }
        try await Task.sleep(nanoseconds: 150_000_000)
        leaver.cancel()
        await #expect(throws: CancellationError.self) { try await leaver.value }
        let rejoin = Task { try await installer.install(spec, in: root, progress: nil) }
        server.pace.withLock { $0 = 0 }
        try await keeper.value
        try await rejoin.value
        #expect(LocalModels.installed(spec, in: root))
        for f in spec.files { #expect(server.count(f.path) == 1, "\(f.path)") }   // one download, never restarted
        #expect(hooks.peakWriters == 1)
    }

    @Test func concurrentCallersShareOneDownload() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        server.pace.withLock { $0 = 200_000 }
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        let installer = Installer(allowInsecureLoopback: true)
        let a = ProgressLog(), b = ProgressLog()
        async let one: Void = installer.install(spec, in: root) { a.record($0) }
        async let two: Void = installer.install(spec, in: root) { b.record($0) }
        _ = try await (one, two)
        #expect(LocalModels.installed(spec, in: root))
        for f in spec.files { #expect(server.count(f.path) == 1, "\(f.path)") }
        #expect(!a.all.isEmpty && !b.all.isEmpty)
    }

    @Test func oneCancelledCallerDoesNotStopTheOther() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        server.pace.withLock { $0 = 64_000 }
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        let installer = Installer(allowInsecureLoopback: true)
        let first = Task { try await installer.install(spec, in: root, progress: nil) }
        try await Task.sleep(nanoseconds: 100_000_000)
        let second = Task { try await installer.install(spec, in: root, progress: nil) }
        try await Task.sleep(nanoseconds: 100_000_000)
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        server.pace.withLock { $0 = 0 }
        try await second.value
        #expect(LocalModels.installed(spec, in: root))
    }

    @Test func digestMismatchInstallsNothing() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        server.corrupt.withLock { $0["vocab.json"] = InstallFixture.data(4_000, seed: 99) }
        let installer = Installer(allowInsecureLoopback: true)
        do {
            try await installer.install(spec, in: root, progress: nil)
            Issue.record("expected a digest mismatch")
        } catch let e as LocalKitError {
            if case .digestMismatch = e {} else { Issue.record("\(e)") }
        }
        #expect(!LocalModels.installed(spec, in: root))
        #expect(!FileManager.default.fileExists(atPath: LocalModels.location(spec, in: root).path))
        // Retry after the server is fixed re-fetches only the bad file.
        server.corrupt.withLock { $0 = [:] }
        try await installer.install(spec, in: root, progress: nil)
        #expect(LocalModels.installed(spec, in: root))
        #expect(server.count("enc/weights/weight.bin") == 1 && server.count("vocab.json") == 2)
    }

    @Test func missingFileFailsWithHTTPStatus() async throws {
        var files = InstallFixture.files
        files["dec/weights/weight.bin"] = nil
        let server = try LoopbackFileServer(files: files)
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        do {
            try await Installer(allowInsecureLoopback: true).install(spec, in: root, progress: nil)
            Issue.record("expected failure")
        } catch let e as LocalKitError {
            #expect(e.errorDescription?.contains("HTTP 404") == true, "\(e)")
        }
    }

    @Test func modifiedFileInvalidatesInstallWithoutHashing() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        let root = InstallFixture.tempRoot()
        let spec = InstallFixture.spec(server)
        try await Installer(allowInsecureLoopback: true).install(spec, in: root, progress: nil)
        let weight = LocalModels.location(spec, in: root).appendingPathComponent("dec/weights/weight.bin")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: weight.path)
        #expect(!LocalModels.installed(spec, in: root))
    }

    @Test func newRevisionReplacesOldDirectoryAtomically() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        let root = InstallFixture.tempRoot()
        let old = InstallFixture.spec(server, revision: "rev1")
        try await Installer(allowInsecureLoopback: true).install(old, in: root, progress: nil)
        // Same directory name, newer pinned revision: the record no longer matches.
        let new = ModelSpec(model: old.model, layout: old.layout, source: old.source, revision: "rev2", files: old.files)
        #expect(!LocalModels.installed(new, in: root))
        try await Installer(allowInsecureLoopback: true).install(new, in: root, progress: nil)
        #expect(LocalModels.installed(new, in: root))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(names == ["test-model-rev1"], "\(names)")  // the layout name; old copy and staging removed
    }

    @Test func plainHTTPIsRefusedOutsideTests() async throws {
        let server = try LoopbackFileServer(files: InstallFixture.files)
        let root = InstallFixture.tempRoot()
        do {
            try await Installer().install(InstallFixture.spec(server), in: root, progress: nil)
            Issue.record("expected refusal")
        } catch let e as LocalKitError {
            #expect(e.errorDescription?.contains("HTTPS") == true)
        }
        #expect(server.total == 0)
    }

    @Test func pinnedCatalog() {
        // Whisper: unchanged files (existing installs and records stay valid).
        let turbo = ModelCatalog.spec(.turbo)
        #expect(turbo.layout == .singleFile && turbo.files.map(\.path) == ["ggml-large-v3-turbo.bin"])
        #expect(turbo.totalBytes == 1_624_555_275)
        #expect(ModelCatalog.spec(.q5).files.map(\.path) == ["ggml-large-v3-turbo-q5_0.bin"])
        // Cohere: only encoder, v3 decoder and vocab at the pinned revisions, all HTTPS.
        for (m, rev, sub, total) in [(LocalModel.cohereNano, ModelCatalog.cohereNanoRevision, "q8", Int64(529_794_507)),
                                     (.cohere2B, ModelCatalog.cohere2BRevision, "f16", Int64(4_255_175_806))] {
            let spec = ModelCatalog.spec(m)
            #expect(spec.totalBytes == total)
            #expect(m.downloadBytes == total)
            #expect(spec.files.count == 11)
            #expect(Set(spec.files.map { $0.path.split(separator: "/").first! }) ==
                    ["cohere_encoder.mlmodelc", "cohere_decoder_cache_external_v3.mlmodelc", "vocab.json"])
            for f in spec.files {
                #expect(f.url.scheme == "https" && f.url.host == "huggingface.co")
                #expect(f.url.path.contains("/resolve/\(rev)/\(sub)/\(f.path)"))
                #expect(f.sha256.count == 64)
            }
        }
        #expect(LocalModel.default == .turbo)
        #expect(LocalModel(rawValue: "turbo") == .turbo && LocalModel(rawValue: "q5") == .q5)
    }

    @Test func legacyWhisperRecordStillCounts() throws {
        let root = InstallFixture.tempRoot()
        let body = InstallFixture.data(10_000, seed: 7)
        let file = ModelFile(path: "ggml-test.bin", size: 10_000, sha256: InstallFixture.sha(body), url: URL(string: "https://example.invalid/x")!)
        let spec = ModelSpec(model: .turbo, layout: .singleFile, source: "x", revision: "r", files: [file])
        try body.write(to: root.appendingPathComponent("ggml-test.bin"))
        #expect(!LocalModels.installed(spec, in: root))
        let attrs = try #require(LocalModels.fileAttributes(root.appendingPathComponent("ggml-test.bin")))
        // The exact JSON shape earlier builds wrote.
        let json = """
        {"mtime":\(attrs.mtime),"sha256":"\(file.sha256)","size":10000,"source":"old build","verifiedAt":786000000}
        """
        try Data(json.utf8).write(to: root.appendingPathComponent(".ggml-test.bin.verified.json"))
        #expect(LocalModels.installed(spec, in: root))
    }
}
