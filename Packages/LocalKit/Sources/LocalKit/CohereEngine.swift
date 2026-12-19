import Accelerate
@preconcurrency import CoreML
import FluidAudio
import Foundation
import NaturalLanguage

/// What an automatic (`language: nil`) Cohere transcript is written in. Cohere Transcribe 2.0 detects
/// among 14 languages and reports no language, so the script of its output is the evidence.
enum ScriptGuess: Equatable, Sendable {
    /// Hangul and no other non-Latin script.
    case korean
    /// Only ASCII Latin letters.
    case english
    /// Kana, Han, Cyrillic, Greek, Arabic, or Latin letters with diacritics (fr/de/es/pt/pl/vi …).
    case other
    /// No letters at all (digits/punctuation only, or empty).
    case none

    static func classify(_ text: String) -> ScriptGuess {
        var hangul = 0, ascii = 0, other = 0
        for u in text.unicodeScalars where CharacterSet.letters.contains(u) {
            switch u.value {
            case 0x41...0x5A, 0x61...0x7A: ascii += 1
            case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xD7B0...0xD7FF: hangul += 1
            default: other += 1
            }
        }
        if hangul + ascii + other == 0 { return .none }
        if hangul > 0 { return hangul >= other ? .korean : .other }
        return other == 0 ? .english : .other
    }
}

/// Cohere Transcribe 2.0 / 2.0 Nano on Core ML through FluidAudio's `CoherePipeline`
/// (`.transcribe2` with the FP16 export, `.transcribe2Nano` with the INT8-encoder export; verbatim
/// transcripts; plain greedy decoding as upstream).
///
/// Language: "en"/"ko" are passed as `.english`/`.korean`; automatic detection passes `nil` explicitly
/// (omitting the argument would mean English). Cohere detects among 14 languages; Maju handles only
/// English and Korean, so an automatic transcript in another script (e.g. "で" for an isolated Korean
/// "네", observed on both models) is never shown as is: partials are skipped, and a final is decoded
/// again with English and with Korean fixed by `CohereRecheck`, which keeps the transcript the model
/// itself scores higher (its own token probabilities) and drops both when neither is plausible.
/// Cohere reports no no-speech probability or token confidence through `CoherePipeline`, so
/// `TranscriptResult.whisper` stays nil and Whisper's score-based filters are not applied.
final class CohereEngine: LoadedEngine, @unchecked Sendable {
    let model: LocalModel
    let loadSeconds: Double
    private(set) var warmupSeconds: Double = 0
    let deviceName: String
    let backendLog: [String]

    private let models: CoherePipeline.LoadedModels
    private let pipeline = CoherePipeline()
    private let recheck: CohereRecheck

    /// Automatic detection on at least this much audio is reused for the rest of the utterance (the
    /// upstream model card calls detection "as good as the label" from about 4 s; shorter windows
    /// keep re-detecting each decode).
    static let trustedDetectionSeconds = 2.0
    /// A rechecked transcript is kept only if its mean token probability reaches this.
    static let recheckAcceptProbability: Float = 0.5

    static func variant(_ model: LocalModel) -> CohereAsrConfig.Model {
        model == .cohere2B ? .transcribe2 : .transcribe2Nano
    }

    static func load(_ model: LocalModel) async throws -> CohereEngine {
        guard model.family == .cohere else { throw LocalKitError.modelLoadFailed(model, "not a Cohere model") }
        guard LocalModels.installed(model) else { throw LocalKitError.modelNotInstalled(model) }
        // FluidAudio logs no transcript text; keep its info/debug lines out of the unified log anyway.
        AppLogger.minimumLevel = .warning
        AppLogger.mirrorsToConsole = false
        let dir = LocalModels.path(model)
        let t0 = DispatchTime.now()
        let models: CoherePipeline.LoadedModels
        do {
            models = try await CoherePipeline.loadModels(encoderDir: dir, decoderDir: dir, vocabDir: dir,
                                                         model: variant(model), decoderVariant: .v3)
        } catch {
            throw LocalKitError.modelLoadFailed(model, error.localizedDescription)
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
        let engine = CohereEngine(model: model, models: models, loadSeconds: seconds)
        try await engine.warmUp()
        return engine
    }

    private init(model: LocalModel, models: CoherePipeline.LoadedModels, loadSeconds: Double) {
        self.model = model
        self.models = models
        self.loadSeconds = loadSeconds
        self.recheck = CohereRecheck(models: models)
        deviceName = "Core ML (encoder \(CoherePipeline.describe(models.encoderComputeUnits)), decoder \(CoherePipeline.describe(models.decoderComputeUnits)))"
        backendLog = [
            "FluidAudio 0.18.6 CoherePipeline \(models.model.rawValue)",
            "decoder v3: \(models.numDecoderLayers) layers, \(models.numKVHeads) KV heads, \(models.cacheLength)-slot cache, \(models.cacheDataType == .float16 ? "fp16" : "fp32")",
        ]
    }

    /// The first prediction after loading specializes the graphs for the device (8 s on the 2B model
    /// in the earlier probe). Run it now, on 1 s of quiet noise, so the first caption is not delayed.
    private func warmUp() async throws {
        var seed: UInt64 = 0x5EED
        let noise = (0..<16_000).map { _ -> Float in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Float(seed >> 40) / Float(1 << 24) * 2 - 1) * 0.002
        }
        let t0 = DispatchTime.now()
        _ = try? await pipeline.transcribe(audio: noise, models: models, language: .english, transcriptMode: .verbatim)
        _ = try? recheck.decode(noise, languages: [.korean])
        warmupSeconds = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
    }

    static func cohereLanguage(_ code: String) -> CohereAsrConfig.Language {
        CohereAsrConfig.Language(rawValue: code) ?? .english
    }

    func transcribe(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult? {
        try await transcribe(samples, language: language, pair: ("en", "ko"), partial: partial, abort: abort)
    }

    func transcribe(_ samples: [Float], language: String?, pair: (String, String), partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult? {
        guard !samples.isEmpty, abort?.isSet != true else { return nil }
        let fixed = LanguageCode.normalize(language)
        let seconds = Double(samples.count) / 16_000
        let t0 = DispatchTime.now()
        // Explicit nil = Cohere's own detection; fixed code = that language.
        let requested: CohereAsrConfig.Language? = fixed.map(Self.cohereLanguage)
        guard let raw = try await run(samples, language: requested, abort: abort) else { return nil }
        var elapsed: Double { Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9 }
        let text = raw.text

        if let fixed {
            return TranscriptResult(text: text, language: fixed, decodeSeconds: elapsed, detectionTrusted: true)
        }
        let isDefaultEnKo = (pair.0 == "en" && pair.1 == "ko") || (pair.0 == "ko" && pair.1 == "en")
        if isDefaultEnKo {
            switch ScriptGuess.classify(text) {
            case .korean:
                return TranscriptResult(text: text, language: "ko", decodeSeconds: elapsed,
                                        detectionTrusted: seconds >= Self.trustedDetectionSeconds)
            case .english:
                return TranscriptResult(text: text, language: "en", decodeSeconds: elapsed,
                                        detectionTrusted: seconds >= Self.trustedDetectionSeconds)
            case .none:
                return TranscriptResult(text: text, language: pair.0, decodeSeconds: elapsed)
            case .other:
                if partial {
                    return TranscriptResult(text: "", language: pair.0, decodeSeconds: elapsed, otherLanguage: true)
                }
                if abort?.isSet == true { return nil }
                let d0 = DispatchTime.now()
                let choice = try recheck.choose(samples)
                let detect = Double(DispatchTime.now().uptimeNanoseconds - d0.uptimeNanoseconds) / 1e9
                if ProcessInfo.processInfo.environment["MAJU_LANG_DEBUG"] == "1" {
                    FileHandle.standardError.write(Data("cohere recheck: \(choice.debugDescription)\n".utf8))
                }
                return TranscriptResult(text: choice.accepted?.text ?? "", language: choice.accepted?.language ?? pair.0,
                                        decodeSeconds: elapsed - detect, detectSeconds: detect,
                                        dualDecoded: true, otherLanguage: true)
            }
        }
        // Arbitrary Cohere-supported pair (a, b): classify using script + on-device NLLanguageRecognizer.
        switch Self.classifyAuto(text, pair: pair) {
        case .matched(let code):
            return TranscriptResult(text: text, language: code, decodeSeconds: elapsed,
                                    detectionTrusted: seconds >= Self.trustedDetectionSeconds)
        case .none:
            return TranscriptResult(text: text, language: pair.0, decodeSeconds: elapsed)
        case .other:
            if partial {
                return TranscriptResult(text: "", language: pair.0, decodeSeconds: elapsed, otherLanguage: true)
            }
            if abort?.isSet == true { return nil }
            let d0 = DispatchTime.now()
            let choice = try recheck.choosePair(samples, pair: pair)
            let detect = Double(DispatchTime.now().uptimeNanoseconds - d0.uptimeNanoseconds) / 1e9
            return TranscriptResult(text: choice.accepted?.text ?? "", language: choice.accepted?.language ?? pair.0,
                                    decodeSeconds: elapsed - detect, detectSeconds: detect,
                                    dualDecoded: true, otherLanguage: true)
        }
    }

    enum PairGuess: Equatable { case matched(String), none, other }

    static func classifyAuto(_ text: String, pair: (String, String)) -> PairGuess {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return .none }
        let matchA = TextMerge.scriptMatches(text, language: pair.0)
        let matchB = TextMerge.scriptMatches(text, language: pair.1)
        if matchA && !matchB { return .matched(pair.0) }
        if matchB && !matchA { return .matched(pair.1) }
        if !matchA && !matchB { return .other }
        // Both languages share a script (e.g. Latin: en/es, fr/de, or CJK: zh/ja without kana): use NLLanguageRecognizer.
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [NLLanguage(rawValue: pair.0), NLLanguage(rawValue: pair.1)]
        recognizer.processString(text)
        if let dominant = recognizer.dominantLanguage {
            let code = LanguageCode.normalize(dominant.rawValue)
            if code == pair.0 { return .matched(pair.0) }
            if code == pair.1 { return .matched(pair.1) }
        }
        return .matched(pair.0)
    }

    /// Bench: both recheck transcripts with their probabilities, plus `CoherePipeline`'s own fixed-language
    /// transcripts for comparison (the recheck's greedy loop must reproduce them).
    func recheckDescription(_ samples: [Float]) async throws -> String {
        let raw = try await pipeline.transcribe(audio: samples, models: models, language: nil, transcriptMode: .verbatim)
        let c = try recheck.choose(samples)
        return "raw auto: \(raw.text) [\(ScriptGuess.classify(raw.text))]\n"
            + "en: \(c.english.text) [\(c.english.debugDescription)]\nko: \(c.korean.text) [\(c.korean.debugDescription)]\n→ \(c.accepted?.language ?? "rejected")"
    }

    func recheckForTests(_ samples: [Float]) throws -> CohereRecheck.Choice { try recheck.choose(samples) }

    /// One `CoherePipeline.transcribe` call, cancellable between decoder steps through `abort`.
    private func run(_ samples: [Float], language: CohereAsrConfig.Language?, abort: AbortFlag?) async throws
        -> CoherePipeline.TranscriptionResult?
    {
        let pipeline = self.pipeline, models = self.models
        let task = Task<CoherePipeline.TranscriptionResult, Error> {
            if samples.count > CohereAsrConfig.maxSamples {
                return try await pipeline.transcribeLong(audio: samples, models: models, language: language,
                                                         transcriptMode: .verbatim)
            }
            return try await pipeline.transcribe(audio: samples, models: models, language: language,
                                                 transcriptMode: .verbatim)
        }
        abort?.onSet { task.cancel() }
        do {
            let r = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            return abort?.isSet == true ? nil : r
        } catch is CancellationError {
            return nil
        } catch {
            if abort?.isSet == true { return nil }
            throw error
        }
    }
}

/// EN/KO recheck for an automatic Cohere transcript in neither language.
///
/// Runs the encoder once and greedy-decodes the same audio twice, with `<|en|>` and with `<|ko|>` in the
/// 2.0 prompt, recording the model's own probability of every token it emits (softmax of the decoder
/// logits). The decode is the same plain greedy loop `CoherePipeline` runs for the 2.0 models (no
/// repetition penalty, no n-gram block, v3 static cache), so its tokens match `transcribe` with that
/// language; the probabilities are what `CoherePipeline` does not expose. Nothing here is hard-coded per
/// transcript: the language whose transcript the model scores higher wins, a transcript in the wrong
/// script for its language is penalized, and if the winner's mean token probability stays below
/// `CohereEngine.recheckAcceptProbability` both are dropped (speech in neither language, or noise).
final class CohereRecheck: @unchecked Sendable {
    struct Decoded: Sendable, CustomDebugStringConvertible {
        let language: String
        let text: String
        let tokens: Int
        /// Mean probability of the emitted tokens (0...1).
        let meanProbability: Float
        /// Lowest single-token probability.
        let minProbability: Float

        /// Script matches the target language (for en/ko keeps the exact strict ScriptGuess rules).
        var scriptMatches: Bool {
            if language == "ko" { return ScriptGuess.classify(text) == .korean && TextMerge.hangulRatio(text) >= 0.5 }
            if language == "en" { return ScriptGuess.classify(text) == .english }
            return TextMerge.scriptMatches(text, language: language)
        }

        var score: Float {
            guard !TextMerge.clean(text).isEmpty else { return -1 }
            return meanProbability * (scriptMatches ? 1 : 0.5)
        }

        var debugDescription: String {
            "\(language) p̄=\(String(format: "%.3f", meanProbability)) min=\(String(format: "%.3f", minProbability)) n=\(tokens) script=\(scriptMatches)"
        }
    }

    struct Choice: Sendable, CustomDebugStringConvertible {
        let english: Decoded
        let korean: Decoded
        let accepted: Decoded?
        var debugDescription: String {
            "\(english.debugDescription) | \(korean.debugDescription) → \(accepted?.language ?? "none")"
        }
    }

    private let models: CoherePipeline.LoadedModels

    init(models: CoherePipeline.LoadedModels) { self.models = models }

    func choose(_ samples: [Float]) throws -> Choice {
        let both = try decode(samples, languages: [.english, .korean])
        return Choice(english: both[0], korean: both[1], accepted: Self.decide(english: both[0], korean: both[1]))
    }

    func choosePair(_ samples: [Float], pair: (String, String)) throws -> (first: Decoded, second: Decoded, accepted: Decoded?) {
        let langA = CohereEngine.cohereLanguage(pair.0)
        let langB = CohereEngine.cohereLanguage(pair.1)
        let both = try decode(samples, languages: [langA, langB])
        return (both[0], both[1], Self.decide(english: both[0], korean: both[1]))
    }

    /// The higher-scoring transcript, kept only when it is written in its own language's script (a
    /// forced decode that stays in kana, Han or accented Latin means the speech is in neither language)
    /// and the model's mean token probability reaches `CohereEngine.recheckAcceptProbability`.
    static func decide(english en: Decoded, korean ko: Decoded) -> Decoded? {
        let best = en.score >= ko.score ? en : ko
        return best.scriptMatches && best.meanProbability >= CohereEngine.recheckAcceptProbability ? best : nil
    }

    /// One encoder pass, then one greedy decode per language.
    func decode(_ samples: [Float], languages: [CohereAsrConfig.Language]) throws -> [Decoded] {
        let (hidden, valid) = try encode(samples)
        return try languages.map { lang in
            let prompt = try models.model.promptSequence(language: lang, mode: .verbatim)
            let (tokens, probs) = try greedy(hidden: hidden, valid: valid, prompt: prompt)
            let text = Self.detokenize(tokens, vocabulary: models.vocabulary)
            let mean = probs.isEmpty ? 0 : probs.reduce(0, +) / Float(probs.count)
            return Decoded(language: lang.rawValue, text: text, tokens: tokens.count,
                           meanProbability: mean, minProbability: probs.min() ?? 0)
        }
    }

    private func encode(_ samples: [Float]) throws -> (MLMultiArray, Int) {
        let window = Array(samples.prefix(CohereAsrConfig.maxSamples))
        let melOut = CohereMelSpectrogram().compute(audio: window)
        let frames = 3_500
        let (mel, featureLength) = CohereMelSpectrogram.padOrTruncate(mel: melOut.mel, validFrames: melOut.validFrames,
                                                                      fixedFrames: frames)
        guard featureLength > 0 else { throw LocalKitError.modelLoadFailed(.cohereNano, "audio too short") }
        let nMels = CohereAsrConfig.numMelBins
        let input = try MLMultiArray(shape: [1, NSNumber(value: nMels), NSNumber(value: frames)], dataType: .float32)
        let ptr = input.dataPointer.bindMemory(to: Float.self, capacity: nMels * frames)
        for m in 0..<nMels {
            mel[m].withUnsafeBufferPointer { row in
                (ptr + m * frames).update(from: row.baseAddress!, count: frames)
            }
        }
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = NSNumber(value: featureLength)
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "input_features": MLFeatureValue(multiArray: input),
            "feature_length": MLFeatureValue(multiArray: length),
        ])
        let out = try autoreleasepool { try models.encoder.prediction(from: provider) }
        guard let hidden = out.featureValue(for: "hidden_states")?.multiArrayValue else {
            throw LocalKitError.modelLoadFailed(.cohereNano, "encoder output missing hidden_states")
        }
        let valid = models.model.encoderValidFrames(featureLength: featureLength, encoderSeqLen: hidden.shape[1].intValue)
        return (hidden, valid)
    }

    private static let masked: Float = -1.0e4

    private func greedy(hidden: MLMultiArray, valid: Int, prompt: [Int]) throws -> (tokens: [Int], probs: [Float]) {
        let slots = models.cacheLength
        let dtype = models.cacheDataType
        let layers = models.numDecoderLayers
        let cacheShape: [NSNumber] = [1, NSNumber(value: models.numKVHeads), NSNumber(value: slots), NSNumber(value: models.headDim)]
        var k: [MLMultiArray] = [], v: [MLMultiArray] = []
        for _ in 0..<layers {
            let a = try MLMultiArray(shape: cacheShape, dataType: dtype), b = try MLMultiArray(shape: cacheShape, dataType: dtype)
            Self.fill(a, 0..<a.count, 0)
            Self.fill(b, 0..<b.count, 0)
            k.append(a)
            v.append(b)
        }
        let encLen = hidden.shape[1].intValue
        let cross = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: encLen)], dataType: dtype)
        Self.fill(cross, 0..<encLen, 0)
        Self.fill(cross, min(valid, encLen)..<encLen, Self.masked)
        let selfMask = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: slots)], dataType: dtype)
        Self.fill(selfMask, 0..<slots, Self.masked)
        let inputID = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let position = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let idPtr = inputID.dataPointer.bindMemory(to: Int32.self, capacity: 1)
        let posPtr = position.dataPointer.bindMemory(to: Int32.self, capacity: 1)

        let budget = max(0, slots - prompt.count + 1)
        let steps = max(0, min(budget + prompt.count - 1, slots))
        var tokens: [Int] = [], probs: [Float] = []
        var current = prompt[0]
        var logits = [Float]()
        for step in 0..<steps {
            if step < prompt.count { current = prompt[step] }
            idPtr[0] = Int32(current)
            posPtr[0] = Int32(step)
            Self.fill(selfMask, step..<(step + 1), 0)
            var inputs: [String: MLFeatureValue] = [
                "input_id": MLFeatureValue(multiArray: inputID),
                "position_id": MLFeatureValue(multiArray: position),
                "encoder_hidden_states": MLFeatureValue(multiArray: hidden),
                "cross_attention_mask": MLFeatureValue(multiArray: cross),
                "attention_mask": MLFeatureValue(multiArray: selfMask),
            ]
            for i in 0..<layers {
                inputs["k_cache_\(i)"] = MLFeatureValue(multiArray: k[i])
                inputs["v_cache_\(i)"] = MLFeatureValue(multiArray: v[i])
            }
            let out = try autoreleasepool { try models.decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs)) }
            var next: Int
            if step < prompt.count - 1 {
                next = prompt[step + 1]
            } else {
                guard let l = out.featureValue(for: "logits")?.multiArrayValue else {
                    throw LocalKitError.modelLoadFailed(.cohereNano, "decoder output missing logits")
                }
                Self.copy(l, into: &logits)
                let (index, p) = Self.argmaxProbability(logits)
                next = index
                if next == CohereAsrConfig.SpecialTokens.eosToken { break }
                tokens.append(next)
                probs.append(p)
            }
            for i in 0..<layers {
                guard let ko = out.featureValue(for: "k_cache_\(i)_out")?.multiArrayValue,
                      let vo = out.featureValue(for: "v_cache_\(i)_out")?.multiArrayValue else {
                    throw LocalKitError.modelLoadFailed(.cohereNano, "decoder output missing cache \(i)")
                }
                k[i] = ko
                v[i] = vo
            }
            current = next
        }
        return (tokens, probs)
    }

    static func fill(_ a: MLMultiArray, _ range: Range<Int>, _ value: Float) {
        guard !range.isEmpty else { return }
        switch a.dataType {
        case .float16:
            let p = a.dataPointer.bindMemory(to: UInt16.self, capacity: range.upperBound)
            let bits = Float16(value).bitPattern
            for i in range { p[i] = bits }
        case .float32:
            let p = a.dataPointer.bindMemory(to: Float.self, capacity: range.upperBound)
            for i in range { p[i] = value }
        default:
            for i in range { a[i] = NSNumber(value: value) }
        }
    }

    static func copy(_ a: MLMultiArray, into out: inout [Float]) {
        let n = a.count
        if out.count != n { out = [Float](repeating: 0, count: n) }
        switch a.dataType {
        case .float32:
            let p = a.dataPointer.bindMemory(to: Float.self, capacity: n)
            out.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: p, count: n) }
        case .float16:
            let p = a.dataPointer.bindMemory(to: Float16.self, capacity: n)
            for i in 0..<n { out[i] = Float(p[i]) }
        default:
            for i in 0..<n { out[i] = a[i].floatValue }
        }
    }

    /// Index of the first maximum (vDSP, as `CoherePipeline`) and its softmax probability.
    static func argmaxProbability(_ logits: [Float]) -> (Int, Float) {
        var maxValue: Float = 0
        var maxIndex: vDSP_Length = 0
        vDSP_maxvi(logits, 1, &maxValue, &maxIndex, vDSP_Length(logits.count))
        var shifted = [Float](repeating: 0, count: logits.count)
        var negMax = -maxValue
        vDSP_vsadd(logits, 1, &negMax, &shifted, 1, vDSP_Length(logits.count))
        var n = Int32(logits.count)
        vvexpf(&shifted, shifted, &n)
        var sum: Float = 0
        vDSP_sve(shifted, 1, &sum, vDSP_Length(logits.count))
        return (Int(maxIndex), sum > 0 ? 1 / sum : 0)
    }

    /// SentencePiece pieces → text with byte fallback (same rules as `CoherePipeline`).
    static func detokenize(_ ids: [Int], vocabulary: [Int: String]) -> String {
        var out = ""
        var bytes: [UInt8] = []
        func flush() {
            if !bytes.isEmpty { out += String(decoding: bytes, as: UTF8.self); bytes.removeAll() }
        }
        for id in ids {
            if id <= 4 { continue }
            guard let piece = vocabulary[id], !piece.isEmpty, !piece.hasPrefix("<|") else { continue }
            if piece.count == 6, piece.hasPrefix("<0x"), piece.hasSuffix(">"),
               let b = UInt8(piece.dropFirst(3).dropLast(), radix: 16) {
                bytes.append(b)
                continue
            }
            flush()
            out += piece
        }
        flush()
        return out.replacingOccurrences(of: "\u{2581}", with: " ").trimmingCharacters(in: .whitespaces)
    }
}
