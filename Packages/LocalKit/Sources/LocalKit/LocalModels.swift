import CryptoKit
import Foundation
import Synchronization

/// One pinned file of a model: where it goes, how big it is, its SHA-256 and where it comes from.
struct ModelFile: Sendable, Equatable {
    /// Path relative to the model's install location (Whisper: the Models directory itself;
    /// Cohere: the model's own directory).
    let path: String
    let size: Int64
    let sha256: String
    let url: URL
}

/// Pinned catalog entry for one model.
struct ModelSpec: Sendable, Equatable {
    enum Layout: Sendable, Equatable {
        /// One file directly in the Models directory with a `.<file>.verified.json` record next to it
        /// (the Whisper layout every earlier build used; kept as is so existing installs stay valid).
        case singleFile
        /// A directory `Models/<name>` holding the files, with `.maju-verified.json` inside it.
        case directory(String)
    }

    let model: LocalModel
    let layout: Layout
    /// Human-readable origin recorded in the verification record.
    let source: String
    let revision: String
    let files: [ModelFile]

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

/// The pinned model files.
///
/// - Whisper: Hugging Face `ggerganov/whisper.cpp` (the official GGML conversions published by the
///   whisper.cpp author) at commit 5359861c (2024-10-29).
/// - Cohere Transcribe 2.0 Nano / 2.0: Hugging Face `FluidInference/cohere-transcribe-2.0-nano-coreml`
///   at 574e8aac (q8: INT8 encoder + FP16 decoder) and `FluidInference/cohere-transcribe-2.0-coreml`
///   at 7768a33b (f16), the Core ML conversions of `CohereLabs/cohere-transcribe-2.0(-nano)` (Apache-2.0)
///   that FluidAudio 0.18.6 loads. Only the files `CoherePipeline.loadModels(…, decoderVariant: .v3)`
///   reads are fetched: the compiled encoder, the v3 cache-external decoder and `vocab.json`.
///   Large files carry their Git LFS SHA-256; the small JSON/MIL files were hashed after checking
///   their Git blob ids against the Hugging Face tree at the same revision.
enum ModelCatalog {
    static let whisperRevision = "5359861c739e955e79d9a303bcbc70fb988958b1"
    static let cohereNanoRevision = "574e8aaca9e672429a5d55b8239ecc3252714bb0"
    static let cohere2BRevision = "7768a33bc2499392d2b87716cee8c86d0405089b"

    static func spec(_ model: LocalModel) -> ModelSpec {
        switch model {
        case .turbo:
            return whisper(.turbo, "ggml-large-v3-turbo.bin", 1_624_555_275,
                           "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69")
        case .q5:
            return whisper(.q5, "ggml-large-v3-turbo-q5_0.bin", 574_041_195,
                           "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2")
        case .cohereNano:
            return cohere(.cohereNano, repo: "cohere-transcribe-2.0-nano-coreml", revision: cohereNanoRevision,
                          subfolder: "q8", directory: "cohere-transcribe-2.0-nano-coreml-q8-574e8aa", files: [
                ("cohere_encoder.mlmodelc/analytics/coremldata.bin", 243, "c150fc09c261bf8463ba41155267c03c19dbf2be7312077f32c618e26aee574d"),
                ("cohere_encoder.mlmodelc/coremldata.bin", 540, "576fc238202d7677759121887a2fc97c904a330cafc08d40dbf77b4d83608769"),
                ("cohere_encoder.mlmodelc/metadata.json", 2_869, "f8514a5765b65fcb6851df62365d1d93b1f2399b587834039532d6e4bf3ee5de"),
                ("cohere_encoder.mlmodelc/model.mil", 1_301_280, "2b6bcd7b39131ff3b87268781fdcaa14a8c13cef2fd6cb8b48500e23be20c5b8"),
                ("cohere_encoder.mlmodelc/weights/weight.bin", 359_977_728, "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
                ("cohere_decoder_cache_external_v3.mlmodelc/analytics/coremldata.bin", 243, "59e1059c7766ca10b1bb9117628781d57bbce5109e99dd43a8bef008ddcc62ad"),
                ("cohere_decoder_cache_external_v3.mlmodelc/coremldata.bin", 1_127, "4aee9019bf9be03b38543480feb7a76e01a415762bd96474f8f2f591705dd277"),
                ("cohere_decoder_cache_external_v3.mlmodelc/metadata.json", 8_727, "2b0cea92a591f7870656c67c443da500fd7fcaae1cdb9988f09d077533e8cf45"),
                ("cohere_decoder_cache_external_v3.mlmodelc/model.mil", 198_499, "664cb97f69c9385d15f3fec2d14dea3fb67bd0d69fed42cbcc83d88182a34d4f"),
                ("cohere_decoder_cache_external_v3.mlmodelc/weights/weight.bin", 167_981_120, "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
                ("vocab.json", 322_131, "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
            ])
        case .cohere2B:
            return cohere(.cohere2B, repo: "cohere-transcribe-2.0-coreml", revision: cohere2BRevision,
                          subfolder: "f16", directory: "cohere-transcribe-2.0-coreml-f16-7768a33", files: [
                ("cohere_encoder.mlmodelc/analytics/coremldata.bin", 243, "36d7fd4ffdf65c7ce919526544c90c3f3676b511b2bc64fd28105de67568f1d2"),
                ("cohere_encoder.mlmodelc/coremldata.bin", 540, "fa871747683994d31cb6458a4a0a3628a33cf24ce6d8dedc61475d2d63d2f1e3"),
                ("cohere_encoder.mlmodelc/metadata.json", 2_813, "f51096fb5eac61672ab66a69614ec5eef7f1b31ce706b42f40f61d44e1df08c9"),
                ("cohere_encoder.mlmodelc/model.mil", 2_321_010, "2d40435845772c5c5295200276528a98d0e86517376208648fd9e43792c91953"),
                ("cohere_encoder.mlmodelc/weights/weight.bin", 3_949_896_320, "60d281eac35b82692881902d0bdb6cb2eeadd0ccd9d56268f69a350f764fac25"),
                ("cohere_decoder_cache_external_v3.mlmodelc/analytics/coremldata.bin", 243, "ceee88110bdce7450ccb21e0f7286af986c5acb8f6e7721488776845c14e947f"),
                ("cohere_decoder_cache_external_v3.mlmodelc/coremldata.bin", 1_623, "d9a0aa9779e24b34c2ea1b26b6dd64aad71794c0f5ae46ddc7e7f212e601555d"),
                ("cohere_decoder_cache_external_v3.mlmodelc/metadata.json", 13_820, "b6129b912736a3bdfe623f6250a867bdf6f195b462bbcbdd73dcc5ca61738fc5"),
                ("cohere_decoder_cache_external_v3.mlmodelc/model.mil", 384_935, "55ba0e3730db1446d0fe64ec5bebc6e747acb13643ef199c10b97399cd9b588e"),
                ("cohere_decoder_cache_external_v3.mlmodelc/weights/weight.bin", 302_232_128, "d71006f19f7e9cd97f866df295583a691e7613a2de032f30d108628291e433b0"),
                ("vocab.json", 322_131, "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
            ])
        }
    }

    private static func whisper(_ model: LocalModel, _ file: String, _ size: Int64, _ sha: String) -> ModelSpec {
        let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/\(whisperRevision)/\(file)")!
        return ModelSpec(model: model, layout: .singleFile, source: "huggingface.co/ggerganov/whisper.cpp",
                         revision: whisperRevision, files: [ModelFile(path: file, size: size, sha256: sha, url: url)])
    }

    private static func cohere(_ model: LocalModel, repo: String, revision: String, subfolder: String, directory: String,
                               files: [(String, Int64, String)]) -> ModelSpec {
        ModelSpec(model: model, layout: .directory(directory), source: "huggingface.co/FluidInference/\(repo)/\(subfolder)",
                  revision: revision, files: files.map { path, size, sha in
                      ModelFile(path: path, size: size, sha256: sha, url: URL(string:
                          "https://huggingface.co/FluidInference/\(repo)/resolve/\(revision)/\(subfolder)/\(path)")!)
                  })
    }
}

/// Installation of the local models in `~/Library/Application Support/Maju/Models`.
///
/// The directory is shared by every Maju build on the machine. A model counts as installed only when
/// every pinned file has its pinned size and a verification record proves its SHA-256 matched the
/// pinned digest when it was installed; the record is invalidated if a file's size or modification
/// date changes. `installed` never hashes and never touches the network (a few `stat` calls), so it is
/// safe on the main thread and on every UI refresh. Hashing happens once, while the bytes stream in.
public enum LocalModels {
    /// `~/Library/Application Support/Maju/Models` (override with `MAJU_MODELS_DIR` in DEBUG builds for tests).
    public static var directory: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["MAJU_MODELS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Maju/Models", isDirectory: true)
    }

    /// Installed location: the GGML file (Whisper) or the model directory (Cohere), installed or not.
    public static func path(_ model: LocalModel) -> URL {
        location(ModelCatalog.spec(model), in: directory)
    }

    /// Cheap, synchronous check (no hashing, no network): pinned sizes + valid verification record.
    public static func installed(_ model: LocalModel) -> Bool {
        installed(ModelCatalog.spec(model), in: directory)
    }

    /// Installs `model`: downloads each pinned file over HTTPS, hashing while it streams to disk, and
    /// moves the verified files into place in one rename. Returns immediately (no network) if already
    /// installed. Concurrent calls for the same model share one download; a caller that is cancelled
    /// stops waiting, and the download itself stops when no caller is left. Interrupted or cancelled
    /// downloads keep their verified files and partial bytes, so the next call resumes (HTTP Range)
    /// instead of starting over. Never touches another model.
    public static func install(_ model: LocalModel,
                               progress: (@Sendable (InstallProgress) -> Void)? = nil) async throws {
        try await Installer.shared.install(ModelCatalog.spec(model), in: directory, progress: progress)
    }

    /// Bytes of an unfinished earlier download that `install` would reuse (cheap: `stat` calls only).
    public static func resumableBytes(_ model: LocalModel) -> Int64 {
        Installer.resumableBytes(ModelCatalog.spec(model), in: directory)
    }

    /// Loads `model` ahead of time, so the first `LocalRecognizer.start` is quick.
    /// Whisper: the first load by a new/updated app binary compiles whisper.cpp's embedded Metal shaders
    /// (~7–8 s on an M6; later loads ~0.7 s). Cohere: Core ML loads (and on first use specializes) the
    /// encoder and decoder for the Neural Engine and runs one warm-up decode. Throws like `start`
    /// (no downgrade). Only one model stays resident; prewarming another model releases this one.
    public static func prewarm(_ model: LocalModel) async throws {
        _ = try await EngineCache.shared.engine(for: model)
    }

    /// What the process-wide cache holds (diagnostics/benchmarks; no transcript content).
    public struct EngineInfo: Sendable, Equatable {
        public let model: LocalModel
        /// Model load (whisper.cpp context / Core ML encoder + decoder + vocabulary).
        public let loadSeconds: Double
        /// Cohere: the one warm-up decode after loading (device specialization); Whisper: 0.
        public let warmupSeconds: Double
        public let device: String
    }

    /// The loaded model in the cache, if any.
    public static func residentEngine() async -> EngineInfo? {
        guard let e = await EngineCache.shared.residentEngine else { return nil }
        return EngineInfo(model: e.model, loadSeconds: e.loadSeconds, warmupSeconds: e.warmupSeconds, device: e.deviceName)
    }

    /// Drops the cached model (it is freed once no running recognizer holds it).
    public static func unloadCached() async { await EngineCache.shared.unload() }

    // MARK: - Internals

    static func location(_ spec: ModelSpec, in root: URL) -> URL {
        switch spec.layout {
        case .singleFile: root.appendingPathComponent(spec.files[0].path)
        case .directory(let name): root.appendingPathComponent(name, isDirectory: true)
        }
    }

    static func installed(_ spec: ModelSpec, in root: URL) -> Bool {
        switch spec.layout {
        case .singleFile:
            let file = spec.files[0]
            let url = root.appendingPathComponent(file.path)
            guard let attrs = fileAttributes(url), attrs.size == file.size,
                  let record = readRecord(recordURL(file, in: root)) else { return false }
            return record.sha256 == file.sha256 && record.size == attrs.size && record.mtime == attrs.mtime
        case .directory:
            let dir = location(spec, in: root)
            guard let record = readDirectoryRecord(dir.appendingPathComponent(directoryRecordName)),
                  record.revision == spec.revision, record.model == spec.model.rawValue,
                  record.files.count == spec.files.count else { return false }
            for file in spec.files {
                guard let r = record.files.first(where: { $0.path == file.path }), r.sha256 == file.sha256,
                      r.size == file.size, let attrs = fileAttributes(dir.appendingPathComponent(file.path)),
                      attrs.size == file.size, attrs.mtime == r.mtime else { return false }
            }
            return true
        }
    }

    struct Attrs: Equatable { let size: Int64; let mtime: Double }

    static func fileAttributes(_ url: URL) -> Attrs? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              (a[.type] as? FileAttributeType) == .typeRegular,
              let size = (a[.size] as? NSNumber)?.int64Value,
              let date = a[.modificationDate] as? Date else { return nil }
        return Attrs(size: size, mtime: date.timeIntervalSince1970)
    }

    /// Single-file (Whisper) verification record — format unchanged since the first build.
    struct Record: Codable, Equatable {
        let sha256: String
        let size: Int64
        let mtime: Double
        let verifiedAt: Date
        let source: String
    }

    /// Directory (Cohere) verification record: every file's digest as verified while downloading.
    struct DirectoryRecord: Codable, Equatable {
        struct File: Codable, Equatable {
            let path: String
            let size: Int64
            let sha256: String
            let mtime: Double
        }
        let model: String
        let source: String
        let revision: String
        let files: [File]
        let verifiedAt: Date
    }

    static let directoryRecordName = ".maju-verified.json"

    static func recordURL(_ file: ModelFile, in root: URL) -> URL {
        root.appendingPathComponent(".\(file.path).verified.json")
    }

    /// Record location for a Whisper model in the real Models directory (bench diagnostics).
    static func recordURL(_ model: LocalModel) -> URL {
        let spec = ModelCatalog.spec(model)
        switch spec.layout {
        case .singleFile: return recordURL(spec.files[0], in: directory)
        case .directory: return location(spec, in: directory).appendingPathComponent(directoryRecordName)
        }
    }

    static func readRecord(_ url: URL) -> Record? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    static func readDirectoryRecord(_ url: URL) -> DirectoryRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(DirectoryRecord.self, from: data)
    }

    static func write<T: Encodable>(_ value: T, to url: URL, iso8601: Bool = false) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if iso8601 { enc.dateEncodingStrategy = .iso8601 }
        try enc.encode(value).write(to: url, options: .atomic)
    }

    /// Streaming SHA-256 of a file (8 MiB reads). Only used during install (never on the main thread).
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 8 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
}

// MARK: - Installer

/// Serializes installs: concurrent `install` calls for the same model share one download.
actor Installer {
    static let shared = Installer()

    /// One running install and the callers waiting for it.
    final class Job: Sendable {
        let observers = Mutex<[UUID: @Sendable (InstallProgress) -> Void]>([:])
        let task = Mutex<Task<Void, Error>?>(nil)

        func report(_ p: InstallProgress) {
            for o in observers.withLock({ Array($0.values) }) { o(p) }
        }
    }

    /// The current job for one key and the callers waiting for *that* job. An entry whose last waiter
    /// cancelled is `abandoned`: its task is cancelled but may still be winding down (closing its
    /// transfer, keeping its partial bytes). Nobody joins an abandoned entry; a new caller gets a fresh
    /// entry whose task first waits for the abandoned task to end, so two writers never share a
    /// staging directory.
    private final class Entry {
        let id = UUID()
        let job = Job()
        var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
        var abandoned = false
    }

    private var entries: [String: Entry] = [:]
    /// Tests serve files over plain HTTP from 127.0.0.1; the app only ever uses HTTPS.
    let allowInsecureLoopback: Bool
    /// Tests only (nil in the app): observes writers and can stretch a cancelled job's wind-down.
    let testHooks: TestHooks?

    /// Test-local probe for one installer instance; the shared production installer has none.
    final class TestHooks: Sendable {
        /// Extra time a cancelled job takes to end, holding the cancel → retry window open.
        let windDown: Double
        private let writers = Mutex<(active: Int, peak: Int)>((0, 0))

        init(windDown: Double = 0) { self.windDown = windDown }

        func entered() { writers.withLock { $0.active += 1; $0.peak = max($0.peak, $0.active) } }
        func left() { writers.withLock { $0.active -= 1 } }
        /// Most install bodies that ever ran at once on this installer.
        var peakWriters: Int { writers.withLock { $0.peak } }
    }

    init(allowInsecureLoopback: Bool = false, testHooks: TestHooks? = nil) {
        self.allowInsecureLoopback = allowInsecureLoopback
        self.testHooks = testHooks
    }

    func install(_ spec: ModelSpec, in root: URL, progress: (@Sendable (InstallProgress) -> Void)?) async throws {
        if LocalModels.installed(spec, in: root) { return }
        let key = Self.key(spec, root)
        let id = UUID()
        let entry: Entry
        if let current = entries[key], !current.abandoned {
            entry = current                       // share the running download
        } else {
            entry = Entry()
            let previous = entries[key]?.job.task.withLock { $0 }   // a cancelled writer still winding down
            entries[key] = entry
            let job = entry.job, insecure = allowInsecureLoopback, hooks = testHooks
            let task = Task.detached(priority: .utility) {
                _ = await previous?.result        // never two writers in one staging directory
                try Task.checkCancellation()
                hooks?.entered()
                defer { hooks?.left() }
                do {
                    try await Self.perform(spec, in: root, job: job, allowInsecureLoopback: insecure)
                } catch {
                    if let hooks, hooks.windDown > 0, error is CancellationError { await Self.uncancellableSleep(hooks.windDown) }
                    throw error
                }
            }
            entry.job.task.withLock { $0 = task }
            let entryID = entry.id
            Task { await self.finish(key, entryID: entryID, result: await task.result) }
        }
        if let progress { entry.job.observers.withLock { $0[id] = progress } }
        let entryID = entry.id
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                entry.waiters[id] = c
            }
        } onCancel: {
            Task { await self.abandon(key, entryID: entryID, id: id) }
        }
    }

    /// No job is running or winding down.
    var isIdle: Bool { entries.isEmpty }

    private static func key(_ spec: ModelSpec, _ root: URL) -> String {
        "\(root.standardizedFileURL.path)#\(spec.model.rawValue)#\(spec.revision)"
    }

    private func finish(_ key: String, entryID: UUID, result: Result<Void, Error>) {
        // A replaced (abandoned) entry has no waiters left; only the current entry is removed.
        guard let entry = entries[key], entry.id == entryID else { return }
        entries[key] = nil
        let waiting = entry.waiters
        entry.waiters.removeAll()
        for (_, c) in waiting { c.resume(with: result) }
    }

    /// A waiting caller was cancelled: it stops waiting now; the download stops if nobody else waits.
    private func abandon(_ key: String, entryID: UUID, id: UUID) {
        guard let entry = entries[key], entry.id == entryID, let c = entry.waiters.removeValue(forKey: id) else { return }
        entry.job.observers.withLock { _ = $0.removeValue(forKey: id) }
        c.resume(throwing: CancellationError())
        if entry.waiters.isEmpty {
            entry.abandoned = true
            entry.job.task.withLock { $0 }?.cancel()
        }
    }

    private static func uncancellableSleep(_ seconds: Double) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { c.resume() }
        }
    }

    // MARK: Work (off the actor)

    /// Staging location for an unfinished install of a directory model.
    static func staging(_ spec: ModelSpec, in root: URL) -> URL {
        switch spec.layout {
        case .singleFile: root
        case .directory(let name): root.appendingPathComponent(".\(name).partial", isDirectory: true)
        }
    }

    static func partURL(_ file: ModelFile, staging: URL) -> URL {
        staging.appendingPathComponent(file.path + ".part")
    }

    static let progressName = ".progress.json"

    static func resumableBytes(_ spec: ModelSpec, in root: URL) -> Int64 {
        if LocalModels.installed(spec, in: root) { return 0 }
        let staging = staging(spec, in: root)
        let done = Set(readProgress(staging).filter { verified($0, spec: spec, staging: staging) }.map(\.path))
        var bytes: Int64 = 0
        for file in spec.files {
            if done.contains(file.path) { bytes += file.size; continue }
            if let a = LocalModels.fileAttributes(partURL(file, staging: staging)), a.size <= file.size { bytes += a.size }
        }
        return bytes
    }

    static func readProgress(_ staging: URL) -> [LocalModels.DirectoryRecord.File] {
        guard let data = try? Data(contentsOf: staging.appendingPathComponent(progressName)) else { return [] }
        return (try? JSONDecoder().decode([LocalModels.DirectoryRecord.File].self, from: data)) ?? []
    }

    /// A file of a directory install verified in an earlier attempt and untouched since.
    static func verified(_ r: LocalModels.DirectoryRecord.File, spec: ModelSpec, staging: URL) -> Bool {
        guard let file = spec.files.first(where: { $0.path == r.path }), file.sha256 == r.sha256, file.size == r.size,
              let a = LocalModels.fileAttributes(staging.appendingPathComponent(file.path)) else { return false }
        return a.size == file.size && a.mtime == r.mtime
    }

    private static func perform(_ spec: ModelSpec, in root: URL, job: Job, allowInsecureLoopback: Bool) async throws {
        // A job that waited for a cancelled one may find the model already complete (the cancel came too late).
        if LocalModels.installed(spec, in: root) { return }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        switch spec.layout {
        case .singleFile:
            try await performSingle(spec, in: root, job: job, insecure: allowInsecureLoopback)
        case .directory(let name):
            try await performDirectory(spec, name: name, in: root, job: job, insecure: allowInsecureLoopback)
        }
    }

    private static func ensureSpace(_ spec: ModelSpec, root: URL, remaining: Int64) throws {
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage else { return }
        let needed = remaining + 256 << 20
        if available < needed {
            throw LocalKitError.insufficientDiskSpace(spec.model, needed: needed, available: available)
        }
    }

    /// Whisper: one file in the Models directory. An existing file with the pinned size (e.g. placed by
    /// another build) is hashed once and adopted; otherwise the file is downloaded (resuming a `.part`).
    private static func performSingle(_ spec: ModelSpec, in root: URL, job: Job, insecure: Bool) async throws {
        let fm = FileManager.default
        let file = spec.files[0]
        let dest = root.appendingPathComponent(file.path)
        let total = spec.totalBytes
        if let attrs = LocalModels.fileAttributes(dest), attrs.size == file.size {
            job.report(InstallProgress(phase: .checking, completedBytes: 0, totalBytes: total, completedFiles: 0, totalFiles: 1))
            if try LocalModels.sha256(of: dest) == file.sha256 {
                try writeSingleRecord(file, root: root, source: "adopted existing file")
                return
            }
            try? fm.removeItem(at: dest)
        }
        let part = partURL(file, staging: root)
        try ensureSpace(spec, root: root, remaining: file.size - (LocalModels.fileAttributes(part)?.size ?? 0))
        let reporter = ProgressThrottle(job: job, total: total, files: 1)
        let digest = try await FileFetch(file: file, model: spec.model, part: part, insecureLoopback: insecure) { bytes in
            reporter.update(bytes, files: 0)
        }.run()
        guard digest == file.sha256 else {
            try? fm.removeItem(at: part)
            throw LocalKitError.digestMismatch(spec.model, expected: file.sha256, actual: digest)
        }
        reporter.finishing(files: 1)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: part, to: dest)
        try writeSingleRecord(file, root: root, source: file.url.absoluteString)
    }

    private static func writeSingleRecord(_ file: ModelFile, root: URL, source: String) throws {
        guard let attrs = LocalModels.fileAttributes(root.appendingPathComponent(file.path)) else { return }
        let record = LocalModels.Record(sha256: file.sha256, size: attrs.size, mtime: attrs.mtime, verifiedAt: Date(), source: source)
        try LocalModels.write(record, to: LocalModels.recordURL(file, in: root))
    }

    /// Cohere: every file downloads into a hidden staging directory (`.name.partial`), each verified
    /// (size + SHA-256 while streaming) and remembered in `.progress.json`; when all are verified the
    /// record is written and the whole directory is renamed into place in one step, so the model
    /// directory is either the old complete one or the new complete one, never a mix.
    private static func performDirectory(_ spec: ModelSpec, name: String, in root: URL, job: Job, insecure: Bool) async throws {
        let fm = FileManager.default
        let staging = staging(spec, in: root)
        let final = LocalModels.location(spec, in: root)
        // Leftovers of an interrupted swap.
        if let items = try? fm.contentsOfDirectory(atPath: root.path) {
            for item in items where item.hasPrefix(".\(name).old-") { try? fm.removeItem(at: root.appendingPathComponent(item)) }
        }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var done = readProgress(staging).filter { verified($0, spec: spec, staging: staging) }
        let doneBytes = done.reduce(Int64(0)) { $0 + $1.size }
        let partialBytes = spec.files.filter { f in !done.contains { $0.path == f.path } }
            .reduce(Int64(0)) { $0 + (LocalModels.fileAttributes(partURL($1, staging: staging))?.size ?? 0) }
        try ensureSpace(spec, root: root, remaining: spec.totalBytes - doneBytes - partialBytes)

        let reporter = ProgressThrottle(job: job, total: spec.totalBytes, files: spec.files.count)
        var completed = doneBytes
        // Kept bytes count from the start (a partial file is re-hashed before its transfer resumes).
        reporter.update(completed + partialBytes, files: done.count, force: true,
                        phase: partialBytes > 0 ? .checking : .downloading)
        for file in spec.files where !done.contains(where: { $0.path == file.path }) {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(file.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let part = partURL(file, staging: staging)
            let base = completed, finished = done.count
            let digest = try await FileFetch(file: file, model: spec.model, part: part, insecureLoopback: insecure) { bytes in
                reporter.update(base + bytes, files: finished)
            }.run()
            guard digest == file.sha256 else {
                try? fm.removeItem(at: part)
                throw LocalKitError.digestMismatch(spec.model, expected: file.sha256, actual: digest)
            }
            try? fm.removeItem(at: target)
            try fm.moveItem(at: part, to: target)
            guard let attrs = LocalModels.fileAttributes(target) else {
                throw LocalKitError.downloadFailed(spec.model, "\(file.path) 를 옮기지 못했습니다")
            }
            done.append(.init(path: file.path, size: attrs.size, sha256: digest, mtime: attrs.mtime))
            try LocalModels.write(done, to: staging.appendingPathComponent(progressName))
            completed += file.size
            reporter.update(completed, files: done.count, force: true)
        }

        reporter.finishing(files: done.count)
        let ordered = spec.files.compactMap { f in done.first { $0.path == f.path } }
        let record = LocalModels.DirectoryRecord(model: spec.model.rawValue, source: spec.source, revision: spec.revision,
                                                 files: ordered, verifiedAt: Date())
        try LocalModels.write(record, to: staging.appendingPathComponent(LocalModels.directoryRecordName), iso8601: true)
        try? fm.removeItem(at: staging.appendingPathComponent(progressName))
        // Atomic swap: rename the old directory aside (if any), rename staging into place, delete the old one.
        var old: URL?
        if fm.fileExists(atPath: final.path) {
            let aside = root.appendingPathComponent(".\(name).old-\(UUID().uuidString)")
            try fm.moveItem(at: final, to: aside)
            old = aside
        }
        try fm.moveItem(at: staging, to: final)
        if let old { try? fm.removeItem(at: old) }
        guard LocalModels.installed(spec, in: root) else {
            throw LocalKitError.downloadFailed(spec.model, "설치를 확인하지 못했습니다")
        }
    }
}

/// Rate-limits progress reports to ~4 per second (plus forced ones at file boundaries).
final class ProgressThrottle: Sendable {
    private let job: Installer.Job
    private let total: Int64
    private let files: Int
    private let last = Mutex<Double>(0)

    init(job: Installer.Job, total: Int64, files: Int) {
        self.job = job
        self.total = total
        self.files = files
    }

    func update(_ bytes: Int64, files done: Int, force: Bool = false, phase: InstallProgress.Phase = .downloading) {
        let now = ProcessInfo.processInfo.systemUptime
        let due = last.withLock { t -> Bool in
            guard force || now - t >= 0.25 else { return false }
            t = now
            return true
        }
        if due {
            job.report(InstallProgress(phase: phase, completedBytes: bytes, totalBytes: total,
                                       completedFiles: done, totalFiles: files))
        }
    }

    func finishing(files done: Int) {
        job.report(InstallProgress(phase: .finishing, completedBytes: total, totalBytes: total, completedFiles: done, totalFiles: files))
    }
}

/// Downloads one file to `part`, resuming from the bytes already there (HTTP Range), hashing the bytes
/// as they are written (no second pass over gigabytes). Returns the hex SHA-256 of the whole file.
/// Runs on a private serial delegate queue; cancelling the calling task cancels the transfer and keeps
/// the partial file for the next attempt.
final class FileFetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: ModelFile
    private let model: LocalModel
    private let part: URL
    private let insecureLoopback: Bool
    private let onBytes: @Sendable (Int64) -> Void
    private let queue: OperationQueue

    // Delegate-queue state.
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var received: Int64 = 0
    private var continuation: CheckedContinuation<String, Error>?
    private var failure: Error?
    private var cancelRequested = false

    init(file: ModelFile, model: LocalModel, part: URL, insecureLoopback: Bool, onBytes: @escaping @Sendable (Int64) -> Void) {
        self.file = file
        self.model = model
        self.part = part
        self.insecureLoopback = insecureLoopback
        self.onBytes = onBytes
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "app.maju.localkit.download"
        queue.qualityOfService = .utility
    }

    func run() async throws -> String {
        guard file.url.scheme == "https" || (insecureLoopback && file.url.host == "127.0.0.1") else {
            throw LocalKitError.downloadFailed(model, "HTTPS 가 아닌 주소: \(file.url.absoluteString)")
        }
        // Resume: hash the bytes already on disk (only after an interrupted attempt).
        let fm = FileManager.default
        if let size = LocalModels.fileAttributes(part)?.size {
            if size > file.size {
                try? fm.removeItem(at: part)
            } else {
                let h = try FileHandle(forReadingFrom: part)
                defer { try? h.close() }
                while true {
                    try Task.checkCancellation()
                    let chunk = try autoreleasepool { try h.read(upToCount: 8 << 20) }
                    guard let chunk, !chunk.isEmpty else { break }
                    hasher.update(data: chunk)
                    received += Int64(chunk.count)
                }
            }
        }
        if received == file.size { return LocalModels.hex(hasher.finalize()) }
        if !fm.fileExists(atPath: part.path) { fm.createFile(atPath: part.path, contents: nil) }
        onBytes(received)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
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
        do {
            let h = try FileHandle(forWritingTo: part)
            try h.seek(toOffset: UInt64(received))
            try h.truncate(atOffset: UInt64(received))
            handle = h
        } catch {
            complete(LocalKitError.downloadFailed(model, "임시 파일을 열지 못했습니다: \(error.localizedDescription)"))
            return
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 6 * 3600
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        self.session = session
        var request = URLRequest(url: file.url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if received > 0 { request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            failure = LocalKitError.downloadFailed(model, "HTTP 응답이 아닙니다")
            completionHandler(.cancel)
            return
        }
        switch http.statusCode {
        case 206 where received > 0:
            // Content-Range: bytes <start>-<end>/<total>
            let range = http.value(forHTTPHeaderField: "Content-Range") ?? ""
            let start = range.split(separator: " ").last?.split(separator: "-").first.flatMap { Int64($0) }
            guard start == received else {
                failure = LocalKitError.downloadFailed(model, "이어받기 범위가 맞지 않습니다 (\(range))")
                completionHandler(.cancel)
                return
            }
        case 200, 206:
            if received > 0 {
                // The server ignored the range: start this file over.
                do {
                    try handle?.truncate(atOffset: 0)
                    try handle?.seek(toOffset: 0)
                } catch {
                    failure = error
                    completionHandler(.cancel)
                    return
                }
                hasher = SHA256()
                received = 0
            }
            let expected = http.expectedContentLength
            if expected >= 0, expected != file.size {
                failure = LocalKitError.sizeMismatch(model, expected: file.size, actual: expected)
                completionHandler(.cancel)
                return
            }
        default:
            failure = LocalKitError.downloadFailed(model, "HTTP \(http.statusCode)")
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        if received + Int64(data.count) > file.size {
            failure = LocalKitError.sizeMismatch(model, expected: file.size, actual: received + Int64(data.count))
            dataTask.cancel()
            return
        }
        do {
            try handle?.write(contentsOf: data)
        } catch {
            failure = LocalKitError.downloadFailed(model, "디스크에 쓰지 못했습니다: \(error.localizedDescription)")
            dataTask.cancel()
            return
        }
        hasher.update(data: data)
        received += Int64(data.count)
        onBytes(received)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let failure {
            complete(failure)
        } else if let error {
            if cancelRequested || (error as? URLError)?.code == .cancelled {
                complete(CancellationError())
            } else {
                complete(LocalKitError.downloadFailed(model, error.localizedDescription))
            }
        } else if received != file.size {
            complete(LocalKitError.sizeMismatch(model, expected: file.size, actual: received))
        } else {
            complete(nil)
        }
    }

    private func complete(_ error: Error?) {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        session?.finishTasksAndInvalidate()
        session = nil
        task = nil
        guard let c = continuation else { return }
        continuation = nil
        if let error { c.resume(throwing: error) } else { c.resume(returning: LocalModels.hex(hasher.finalize())) }
    }
}
