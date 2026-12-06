import CryptoKit
import Foundation

/// Pinned catalog entry for an official whisper.cpp GGML model.
struct ModelSpec: Sendable, Equatable {
    let model: LocalModel
    let fileName: String
    let size: Int64
    let sha256: String
    let url: URL
}

/// Hugging Face repository `ggerganov/whisper.cpp` (the official GGML conversions
/// published by the whisper.cpp author) pinned at commit 5359861c (2024-10-29).
enum ModelCatalog {
    static let revision = "5359861c739e955e79d9a303bcbc70fb988958b1"

    static func spec(_ model: LocalModel) -> ModelSpec {
        switch model {
        case .turbo:
            return ModelSpec(
                model: .turbo,
                fileName: "ggml-large-v3-turbo.bin",
                size: 1_624_555_275,
                sha256: "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69",
                url: url("ggml-large-v3-turbo.bin"))
        case .q5:
            return ModelSpec(
                model: .q5,
                fileName: "ggml-large-v3-turbo-q5_0.bin",
                size: 574_041_195,
                sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
                url: url("ggml-large-v3-turbo-q5_0.bin"))
        }
    }

    private static func url(_ file: String) -> URL {
        URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/\(revision)/\(file)")!
    }
}

/// Installation of the local GGML models in `~/Library/Application Support/Maru/Models`.
///
/// The directory is shared by every Maru checkout/build on the machine. A model counts
/// as installed only when the file has the pinned size and a verification record
/// proves its SHA-256 matched the pinned digest (the record is invalidated if the
/// file's size or modification date changes). `install` verifies an existing file
/// before downloading, so a file placed there by another build is adopted, not re-fetched.
public enum LocalModels {
    /// `~/Library/Application Support/Maru/Models` (override with `MARU_MODELS_DIR` for tests).
    public static var directory: URL {
        if let override = ProcessInfo.processInfo.environment["MARU_MODELS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Maru/Models", isDirectory: true)
    }

    /// Absolute path of the model file (whether or not it is installed).
    public static func path(_ model: LocalModel) -> URL {
        directory.appendingPathComponent(ModelCatalog.spec(model).fileName)
    }

    /// Cheap, synchronous check (no hashing): pinned size + valid verification record.
    public static func installed(_ model: LocalModel) -> Bool {
        let spec = ModelCatalog.spec(model)
        guard let attrs = fileAttributes(path(model)), attrs.size == spec.size else { return false }
        guard let record = readRecord(model) else { return false }
        return record.sha256 == spec.sha256 && record.size == attrs.size && record.mtime == attrs.mtime
    }

    /// Installs `model` (download over HTTPS from the pinned URL, SHA-256 verify, atomic move).
    /// Returns immediately if already installed. Never touches the other model.
    public static func install(_ model: LocalModel) async throws {
        try await Installer.shared.install(model)
    }

    /// Loads `model` onto the Metal GPU ahead of time, so the first `LocalRecognizer.start` is
    /// instant. The first load by a new/updated app binary compiles whisper.cpp's embedded Metal
    /// shaders (~7–8 s on an M6; macOS caches them per executable, later loads ~0.7 s), so call
    /// this at launch when the local engine is selected. Throws like `start` (no downgrade).
    /// Only one model stays resident; prewarming the other model releases this one.
    public static func prewarm(_ model: LocalModel) async throws {
        _ = try await EngineCache.shared.engine(for: model)
    }

    // MARK: - Internals

    struct Attrs: Equatable { let size: Int64; let mtime: Double }

    static func fileAttributes(_ url: URL) -> Attrs? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (a[.size] as? NSNumber)?.int64Value,
              let date = a[.modificationDate] as? Date else { return nil }
        return Attrs(size: size, mtime: date.timeIntervalSince1970)
    }

    struct Record: Codable, Equatable {
        let sha256: String
        let size: Int64
        let mtime: Double
        let verifiedAt: Date
        let source: String
    }

    static func recordURL(_ model: LocalModel) -> URL {
        directory.appendingPathComponent(".\(ModelCatalog.spec(model).fileName).verified.json")
    }

    static func readRecord(_ model: LocalModel) -> Record? {
        guard let data = try? Data(contentsOf: recordURL(model)) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    static func writeRecord(_ model: LocalModel, sha256: String, source: String) throws {
        guard let attrs = fileAttributes(path(model)) else { return }
        let record = Record(sha256: sha256, size: attrs.size, mtime: attrs.mtime, verifiedAt: Date(), source: source)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(record).write(to: recordURL(model), options: .atomic)
    }

    /// Streaming SHA-256 of a file (8 MiB reads).
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 8 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Serializes installs so concurrent `install` calls for the same model share one download.
actor Installer {
    static let shared = Installer()
    private var running: [LocalModel: Task<Void, Error>] = [:]

    func install(_ model: LocalModel) async throws {
        if LocalModels.installed(model) { return }
        if let task = running[model] { return try await task.value }
        let task = Task.detached(priority: .utility) { try await Self.performInstall(model) }
        running[model] = task
        defer { running[model] = nil }
        try await task.value
    }

    private static func performInstall(_ model: LocalModel) async throws {
        let spec = ModelCatalog.spec(model)
        let fm = FileManager.default
        try fm.createDirectory(at: LocalModels.directory, withIntermediateDirectories: true)
        let dest = LocalModels.path(model)

        // 1. Adopt an existing file (e.g. installed by another Maru build) if it verifies.
        if let attrs = LocalModels.fileAttributes(dest), attrs.size == spec.size {
            let digest = try LocalModels.sha256(of: dest)
            if digest == spec.sha256 {
                try LocalModels.writeRecord(model, sha256: digest, source: "adopted existing file")
                return
            }
            try? fm.removeItem(at: dest)
        }

        // 2. Download from the pinned URL to a temp file next to the destination.
        let (tmp, response): (URL, URLResponse)
        do {
            (tmp, response) = try await URLSession.shared.download(from: spec.url)
        } catch {
            throw LocalKitError.downloadFailed(model, error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? fm.removeItem(at: tmp)
            throw LocalKitError.downloadFailed(model, "HTTP \(http.statusCode)")
        }
        let staged = LocalModels.directory.appendingPathComponent(spec.fileName + ".download")
        try? fm.removeItem(at: staged)
        try fm.moveItem(at: tmp, to: staged)

        // 3. Verify size + SHA-256, then atomically move into place.
        let size = LocalModels.fileAttributes(staged)?.size ?? -1
        guard size == spec.size else {
            try? fm.removeItem(at: staged)
            throw LocalKitError.sizeMismatch(model, expected: spec.size, actual: size)
        }
        let digest = try LocalModels.sha256(of: staged)
        guard digest == spec.sha256 else {
            try? fm.removeItem(at: staged)
            throw LocalKitError.digestMismatch(model, expected: spec.sha256, actual: digest)
        }
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: staged, to: dest)
        try LocalModels.writeRecord(model, sha256: digest, source: spec.url.absoluteString)
    }
}
