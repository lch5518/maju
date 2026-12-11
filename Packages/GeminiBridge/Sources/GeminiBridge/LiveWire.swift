import Foundation

// Wire format of the Gemini Live API (BidiGenerateContent, v1beta) as used by Maju.
// Field names follow https://aistudio.google.com/api-reference/live (camelCase JSON, one top-level key
// per client message). See docs/GEMINI.md for the source of every field.

/// Input audio MIME type: raw 16-bit little-endian PCM, mono, 16 kHz.
let liveInputMimeType = "audio/pcm;rate=16000"

/// Options that shape the `setup` message. Defaults are what Maju ships with.
public struct LiveSessionOptions: Sendable, Equatable {
    /// `realtimeInputConfig.activityHandling`. `NO_INTERRUPTION` keeps the previous caption's translation
    /// running while the next speaker starts, which suits quick back-and-forth interpreting.
    public var activityHandling: String?
    /// `realtimeInputConfig.automaticActivityDetection.silenceDurationMs` (nil keeps the server default).
    public var silenceDurationMs: Int?
    /// `realtimeInputConfig.automaticActivityDetection.prefixPaddingMs` (nil keeps the server default).
    public var prefixPaddingMs: Int?
    /// Adds `contextWindowCompression.slidingWindow` so audio sessions are not capped at 15 minutes.
    public var slidingWindowCompression: Bool

    public init(activityHandling: String? = "NO_INTERRUPTION",
                silenceDurationMs: Int? = nil,
                prefixPaddingMs: Int? = nil,
                slidingWindowCompression: Bool = true) {
        self.activityHandling = activityHandling
        self.silenceDurationMs = silenceDurationMs
        self.prefixPaddingMs = prefixPaddingMs
        self.slidingWindowCompression = slidingWindowCompression
    }
}

enum LiveWire {
    struct Empty: Codable, Equatable {}

    struct TextPart: Encodable { let text: String }
    struct Content: Encodable { let parts: [TextPart] }

    struct GenerationConfig: Encodable { let responseModalities: [String] }

    struct AutomaticActivityDetection: Encodable {
        let silenceDurationMs: Int?
        let prefixPaddingMs: Int?
    }

    struct RealtimeInputConfig: Encodable {
        let automaticActivityDetection: AutomaticActivityDetection?
        let activityHandling: String?
    }

    struct SessionResumption: Encodable { let handle: String? }
    struct ContextWindowCompression: Encodable { let slidingWindow: Empty }

    struct Setup: Encodable {
        let model: String
        let generationConfig: GenerationConfig
        let systemInstruction: Content
        let realtimeInputConfig: RealtimeInputConfig?
        let inputAudioTranscription: Empty
        let outputAudioTranscription: Empty
        let sessionResumption: SessionResumption
        let contextWindowCompression: ContextWindowCompression?
    }

    struct SetupMessage: Encodable { let setup: Setup }

    struct ContextUpdate: Encodable { let systemInstruction: Content }
    struct ContextUpdateMessage: Encodable { let contextUpdate: ContextUpdate }

    struct AudioStreamEnd: Encodable { let audioStreamEnd: Bool }
    struct AudioStreamEndMessage: Encodable { let realtimeInput: AudioStreamEnd }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func encode<T: Encodable>(_ value: T) -> String {
        // Encoding these plain structs cannot fail; fall back to an empty object defensively.
        guard let data = try? encoder().encode(value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// First client message. Audio output is requested because Gemini 4 Live only supports the AUDIO
    /// response modality; the audio is dropped on receipt and only `outputTranscription` is used.
    static func setup(systemInstruction: String, resumptionHandle: String?, options: LiveSessionOptions) -> String {
        let detection: AutomaticActivityDetection?
        if options.silenceDurationMs != nil || options.prefixPaddingMs != nil {
            detection = AutomaticActivityDetection(silenceDurationMs: options.silenceDurationMs,
                                                   prefixPaddingMs: options.prefixPaddingMs)
        } else {
            detection = nil
        }
        let realtime: RealtimeInputConfig?
        if detection != nil || options.activityHandling != nil {
            realtime = RealtimeInputConfig(automaticActivityDetection: detection,
                                           activityHandling: options.activityHandling)
        } else {
            realtime = nil
        }
        let handle = resumptionHandle.flatMap { $0.isEmpty ? nil : $0 }
        let setup = Setup(
            model: "models/\(GeminiModel.live)",
            generationConfig: GenerationConfig(responseModalities: ["AUDIO"]),
            systemInstruction: Content(parts: [TextPart(text: systemInstruction)]),
            realtimeInputConfig: realtime,
            inputAudioTranscription: Empty(),
            outputAudioTranscription: Empty(),
            sessionResumption: SessionResumption(handle: handle),
            contextWindowCompression: options.slidingWindowCompression ? ContextWindowCompression(slidingWindow: Empty()) : nil
        )
        return encode(SetupMessage(setup: setup))
    }

    /// `realtimeInput.audio` with base64 little-endian Int16 PCM. Built by hand because it is sent ten
    /// times a second; base64 and the MIME type contain no characters that need JSON escaping.
    static func audio(_ pcm: Data) -> String {
        "{\"realtimeInput\":{\"audio\":{\"data\":\"\(pcm.base64EncodedString())\",\"mimeType\":\"\(liveInputMimeType)\"}}}"
    }

    static func audioStreamEnd() -> String {
        encode(AudioStreamEndMessage(realtimeInput: AudioStreamEnd(audioStreamEnd: true)))
    }

    /// Mid-session system instruction change (Gemini 4 Live `contextUpdate`).
    static func contextUpdate(systemInstruction: String) -> String {
        encode(ContextUpdateMessage(contextUpdate: ContextUpdate(systemInstruction: Content(parts: [TextPart(text: systemInstruction)]))))
    }

    // MARK: Server messages

    struct Transcription: Decodable, Equatable {
        var text: String?
        var languageCode: String?
        var startOffset: String?
        var endOffset: String?
    }

    struct ServerContent: Decodable {
        var turnComplete: Bool?
        var generationComplete: Bool?
        var interrupted: Bool?
        var inputTranscription: Transcription?
        var interimInputTranscription: Transcription?
        var outputTranscription: Transcription?
        // `modelTurn` (24 kHz audio) is deliberately not declared: returned audio is never decoded,
        // stored, or played.
    }

    struct GoAway: Decodable { var timeLeft: String? }
    struct ResumptionUpdate: Decodable { var newHandle: String?; var resumable: Bool? }
    struct VoiceActivity: Decodable { var type: String?; var audioOffset: String? }

    struct ServerError: Decodable {
        var code: FlexibleCode?
        var status: String?
    }

    /// `error.code` is an integer in google.rpc.Status and a string in some newer APIs.
    struct FlexibleCode: Decodable {
        let value: String
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let int = try? container.decode(Int.self) { value = String(int) }
            else { value = try container.decode(String.self) }
        }
    }

    struct ServerMessage: Decodable {
        var setupComplete: Empty?
        var serverContent: ServerContent?
        var goAway: GoAway?
        var sessionResumptionUpdate: ResumptionUpdate?
        var voiceActivity: VoiceActivity?
        var error: ServerError?
    }

    static func decode(_ frame: LiveFrame) -> ServerMessage? {
        let data: Data
        switch frame {
        case .text(let text): data = Data(text.utf8)
        case .binary(let bytes): data = bytes
        }
        return try? JSONDecoder().decode(ServerMessage.self, from: data)
    }

    /// Parses a protobuf-JSON duration such as `"1.5s"` or `"12s"`; plain numbers are read as seconds.
    static func seconds(_ value: String?) -> Double? {
        guard var text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasSuffix("s") { text.removeLast() }
        guard let seconds = Double(text), seconds.isFinite, seconds >= 0 else { return nil }
        return seconds
    }
}

/// Converts the shared microphone stream (mono 16 kHz Float32) into 100 ms Int16 little-endian chunks.
struct PCMChunker {
    static let sampleRate = 16_000
    let samplesPerChunk: Int
    private var pending: [Int16] = []

    init(chunkMilliseconds: Int = 100) {
        samplesPerChunk = max(1, Self.sampleRate * chunkMilliseconds / 1000)
        pending.reserveCapacity(samplesPerChunk * 2)
    }

    /// Appends samples and returns every complete chunk as little-endian PCM bytes, in order.
    mutating func append(_ samples: [Float]) -> [Data] {
        for sample in samples { pending.append(Self.int16(sample)) }
        var chunks: [Data] = []
        while pending.count >= samplesPerChunk {
            chunks.append(Self.littleEndianData(pending[0..<samplesPerChunk]))
            pending.removeFirst(samplesPerChunk)
        }
        return chunks
    }

    /// Returns any partial chunk (used when the stream ends).
    mutating func flush() -> Data? {
        guard !pending.isEmpty else { return nil }
        defer { pending.removeAll(keepingCapacity: true) }
        return Self.littleEndianData(pending[...])
    }

    mutating func reset() { pending.removeAll(keepingCapacity: true) }

    static func int16(_ sample: Float) -> Int16 {
        guard sample.isFinite else { return 0 }
        let clamped = min(1, max(-1, sample))
        return Int16((clamped * 32767).rounded())
    }

    static func littleEndianData(_ samples: ArraySlice<Int16>) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let value = UInt16(bitPattern: sample)
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        return data
    }
}
