import Foundation

/// Tunables for voice activity detection and utterance segmentation (16 kHz mono Float32).
struct SegmenterConfig: Sendable {
    var sampleRate = 16_000
    /// 20 ms analysis frames.
    var frameSamples = 320
    /// Speech onset: frame energy must exceed the adaptive noise floor by this many dB...
    var onsetAboveFloorDB: Float = 10
    /// ...and continuing speech by this many dB (hysteresis).
    var sustainAboveFloorDB: Float = 6
    /// Absolute floor: frames quieter than this are never speech.
    var minSpeechDBFS: Float = -55
    /// Consecutive voiced frames required to open an utterance (60 ms).
    var onsetFrames = 3
    /// Conservative endpoint: this much trailing silence closes an utterance (800 ms).
    var endpointSilenceSeconds: Double = 0.8
    /// Adaptive endpoint: once an utterance has at least this much new audio (0 = disabled),
    /// a shorter pause (`softEndpointSilenceSeconds`) closes the turn cleanly.
    var softEndpointAfterSeconds: Double = 0
    var softEndpointSilenceSeconds: Double = 0
    /// Audio kept from before the detected onset (400 ms) so the first phoneme is never clipped.
    var preRollSeconds: Double = 0.4
    /// Silence kept after the last voiced frame of a closed utterance.
    var postRollSeconds: Double = 0.25
    /// Utterances with less voiced audio than this are discarded as clicks/noise.
    var minVoicedSeconds: Double = 0.12
    /// First partial after this much audio since onset, then every `partialIntervalSeconds`.
    var firstPartialSeconds: Double = 0.45
    var partialIntervalSeconds: Double = 0.5
    /// Sliding window: an utterance longer than this is split at the quietest point in the
    /// last `splitSearchSeconds`, and the next window re-includes `overlapSeconds` of audio.
    var maxUtteranceSeconds: Double = 18
    var splitSearchSeconds: Double = 4
    var overlapSeconds: Double = 1.0
    /// Stationary-noise rejection: if the last `flatWindowSeconds` of an open utterance vary by
    /// less than `flatRangeDB`, it is steady noise (fan, hum, AC), not speech — speech energy is
    /// modulated by syllables (> 15 dB range over 1.5 s in practice).
    var flatWindowSeconds: Double = 1.5
    var flatRangeDB: Float = 6

    func samples(_ seconds: Double) -> Int { Int(seconds * Double(sampleRate)) }
    func frames(_ seconds: Double) -> Int { max(1, Int((seconds * Double(sampleRate) / Double(frameSamples)).rounded())) }
}

/// Energy VAD with an adaptive noise floor and onset/sustain hysteresis.
struct VoiceActivityDetector: Sendable {
    let config: SegmenterConfig
    private(set) var noiseFloorDB: Float = -70

    init(config: SegmenterConfig) { self.config = config }

    static func levelDB(_ frame: ArraySlice<Float>) -> Float {
        guard !frame.isEmpty else { return -100 }
        var sum: Float = 0
        for s in frame { sum += s * s }
        let rms = (sum / Float(frame.count)).squareRoot()
        return max(-100, 20 * log10(max(rms, 1e-6)))
    }

    /// Classifies one frame. `inSpeech` selects the (lower) sustain threshold.
    mutating func isVoiced(levelDB db: Float, inSpeech: Bool) -> Bool {
        let margin = inSpeech ? config.sustainAboveFloorDB : config.onsetAboveFloorDB
        let voiced = db > config.minSpeechDBFS && db > noiseFloorDB + margin
        // Track the floor: fall fast toward quieter frames, rise slowly during non-speech.
        if db < noiseFloorDB {
            noiseFloorDB = 0.7 * noiseFloorDB + 0.3 * db
        } else if !voiced {
            noiseFloorDB = 0.98 * noiseFloorDB + 0.02 * db
        } else {
            noiseFloorDB += 0.002 // very slow creep while speaking (handles rising background noise)
        }
        noiseFloorDB = min(-30, max(-90, noiseFloorDB))
        return voiced
    }

    /// Re-bases the floor on steady background noise that was mistaken for speech.
    mutating func adoptFloor(_ db: Float) {
        noiseFloorDB = min(-30, max(noiseFloorDB, db))
    }
}

/// An utterance (or sliding-window piece of one) ready for a final decode.
struct Utterance: Sendable {
    let id: UUID
    let samples: [Float]
    /// When this utterance continues a split one: the previous piece's id and how many
    /// leading samples are re-transcribed overlap.
    let continuationOf: UUID?
    let overlapSamples: Int
    let voicedSeconds: Double
    /// Global sample index (since start) of the first sample in `samples`.
    let startSample: Int
    /// Why it was closed.
    let reason: Reason

    enum Reason: String, Sendable { case endpoint, split, flush }
}

enum SegmenterEvent: Sendable {
    /// Speech opened a new utterance.
    case started(UUID, continuationOf: UUID?)
    /// Enough new audio for another partial decode of the current utterance.
    case partial(id: UUID, samples: [Float], continuationOf: UUID?, overlapSamples: Int)
    /// The utterance is complete.
    case final(Utterance)
    /// The opened utterance turned out to be too short to be speech.
    case discarded(UUID)
}

/// Pure, synchronous streaming segmenter: VAD + pre-roll + conservative endpointing +
/// overlapping sliding windows. Feed it audio in order; it returns events.
struct Segmenter: Sendable {
    let config: SegmenterConfig
    private var vad: VoiceActivityDetector
    private var remainder: [Float] = []
    private var preRoll: [Float] = []
    private var onsetRun = 0
    private var totalSamples = 0

    private struct Current {
        var id: UUID
        var samples: [Float]
        var frameDB: [Float]
        var voicedFrames: Int
        var trailingSilenceFrames: Int
        var startSample: Int
        var nextPartialAt: Int
        var continuationOf: UUID?
        var overlapSamples: Int
    }
    private var current: Current?

    init(config: SegmenterConfig = SegmenterConfig()) {
        self.config = config
        self.vad = VoiceActivityDetector(config: config)
    }

    var isInSpeech: Bool { current != nil }
    var currentID: UUID? { current?.id }
    var noiseFloorDB: Float { vad.noiseFloorDB }
    var processedSamples: Int { totalSamples }

    mutating func push(_ samples: [Float]) -> [SegmenterEvent] {
        var events: [SegmenterEvent] = []
        remainder.append(contentsOf: samples)
        let n = config.frameSamples
        var offset = 0
        while remainder.count - offset >= n {
            processFrame(remainder[offset..<(offset + n)], into: &events)
            offset += n
        }
        if offset > 0 { remainder.removeFirst(offset) }
        return events
    }

    /// Closes any open utterance (used by stop()).
    mutating func flush() -> [SegmenterEvent] {
        var events: [SegmenterEvent] = []
        if var cur = current, !remainder.isEmpty {
            cur.samples.append(contentsOf: remainder)
            current = cur
        }
        remainder.removeAll()
        if let cur = current {
            close(cur, trimTrailing: false, reason: .flush, into: &events)
        }
        current = nil
        preRoll.removeAll()
        onsetRun = 0
        return events
    }

    /// Forces a quiet-valley split on the currently open utterance when it has at least `minSeconds`
    /// of new audio (used when live transcript text grows long during rapid continuous speech).
    mutating func splitCurrentIfLongerThan(_ minSeconds: Double, searchSeconds: Double? = nil) -> [SegmenterEvent] {
        guard let cur = current else { return [] }
        let newSeconds = Double(cur.samples.count - cur.overlapSamples) / Double(config.sampleRate)
        guard newSeconds >= minSeconds else { return [] }
        var events: [SegmenterEvent] = []
        split(searchSeconds: searchSeconds ?? min(config.splitSearchSeconds, max(1.2, newSeconds * 0.35)), into: &events)
        return events
    }

    // MARK: - Frame processing

    private mutating func processFrame(_ frame: ArraySlice<Float>, into events: inout [SegmenterEvent]) {
        let db = VoiceActivityDetector.levelDB(frame)
        let voiced = vad.isVoiced(levelDB: db, inSpeech: current != nil)
        defer { totalSamples += frame.count }

        guard var cur = current else {
            preRoll.append(contentsOf: frame)
            let maxPre = config.samples(config.preRollSeconds)
            if preRoll.count > maxPre { preRoll.removeFirst(preRoll.count - maxPre) }
            onsetRun = voiced ? onsetRun + 1 : 0
            if onsetRun >= config.onsetFrames {
                open(startSample: totalSamples + frame.count - preRoll.count, into: &events)
            }
            return
        }

        cur.samples.append(contentsOf: frame)
        cur.frameDB.append(db)
        if voiced {
            cur.voicedFrames += 1
            cur.trailingSilenceFrames = 0
        } else {
            cur.trailingSilenceFrames += 1
        }

        let newSeconds = Double(cur.samples.count - cur.overlapSamples) / Double(config.sampleRate)
        let silenceLimit: Double = (config.softEndpointAfterSeconds > 0
                                    && config.softEndpointSilenceSeconds > 0
                                    && newSeconds >= config.softEndpointAfterSeconds)
            ? min(config.endpointSilenceSeconds, config.softEndpointSilenceSeconds)
            : config.endpointSilenceSeconds
        if cur.trailingSilenceFrames >= config.frames(silenceLimit) {
            close(cur, trimTrailing: true, reason: .endpoint, into: &events)
            current = nil
            // The trailing silence becomes the next utterance's pre-roll.
            let maxPre = config.samples(config.preRollSeconds)
            preRoll = Array(cur.samples.suffix(maxPre))
            onsetRun = 0
            return
        }

        if let flat = flatTail(cur), cur.frameDB.count % 5 == 0 {
            rejectStationaryNoise(cur, flatFrames: flat, into: &events)
            return
        }

        if cur.samples.count >= config.samples(config.maxUtteranceSeconds) {
            current = cur
            split(into: &events)
            return
        }

        if cur.samples.count >= cur.nextPartialAt, cur.trailingSilenceFrames < config.frames(0.3) {
            cur.nextPartialAt = cur.samples.count + config.samples(config.partialIntervalSeconds)
            events.append(.partial(id: cur.id, samples: cur.samples, continuationOf: cur.continuationOf,
                                   overlapSamples: cur.overlapSamples))
        }
        current = cur
    }

    /// Number of trailing frames that form a flat (stationary-noise) region, if any.
    private func flatTail(_ cur: Current) -> Int? {
        let n = config.frames(config.flatWindowSeconds)
        guard cur.frameDB.count >= n else { return nil }
        let recent = cur.frameDB.suffix(n)
        guard let hi = recent.max(), let lo = recent.min(), hi - lo < config.flatRangeDB, hi > config.minSpeechDBFS else { return nil }
        return n
    }

    /// Steady noise kept the VAD open: adopt it as the new floor, keep any real speech before it
    /// (as an endpointed utterance), and discard the rest.
    private mutating func rejectStationaryNoise(_ cur: Current, flatFrames: Int, into events: inout [SegmenterEvent]) {
        let recent = cur.frameDB.suffix(flatFrames)
        vad.adoptFloor(recent.reduce(0, +) / Float(recent.count) + 1)
        let speechFrames = cur.frameDB.count - flatFrames
        let before = cur.frameDB.prefix(max(0, speechFrames))
        let modulated = (before.max() ?? -100) - (before.min() ?? -100) >= config.flatRangeDB + 4
        let voicedBefore = before.filter { $0 > config.minSpeechDBFS }.count
        var trimmed = cur
        let keep = min(cur.samples.count, speechFrames * config.frameSamples + config.samples(config.postRollSeconds))
        trimmed.samples = Array(cur.samples.prefix(keep))
        trimmed.frameDB = Array(before)
        trimmed.voicedFrames = voicedBefore
        trimmed.trailingSilenceFrames = 0
        if modulated, voicedSeconds(voicedBefore) >= config.minVoicedSeconds, speechFrames > config.frames(config.preRollSeconds) {
            close(trimmed, trimTrailing: false, reason: .endpoint, into: &events)
        } else {
            events.append(.discarded(cur.id))
        }
        current = nil
        preRoll = Array(cur.samples.suffix(config.samples(config.preRollSeconds)))
        onsetRun = 0
    }

    private mutating func open(startSample: Int, into events: inout [SegmenterEvent]) {
        let id = UUID()
        let frameCount = preRoll.count / config.frameSamples
        let onset = min(onsetRun, frameCount)
        let levels = (0..<frameCount).map { k in
            VoiceActivityDetector.levelDB(preRoll[(k * config.frameSamples)..<((k + 1) * config.frameSamples)])
        }
        current = Current(
            id: id, samples: preRoll,
            frameDB: levels,
            voicedFrames: onset, trailingSilenceFrames: 0, startSample: startSample,
            nextPartialAt: preRoll.count + config.samples(config.firstPartialSeconds) - config.samples(Double(onset * config.frameSamples) / Double(config.sampleRate)),
            continuationOf: nil, overlapSamples: 0)
        preRoll.removeAll()
        onsetRun = 0
        events.append(.started(id, continuationOf: nil))
    }

    private func voicedSeconds(_ frames: Int) -> Double {
        Double(frames * config.frameSamples) / Double(config.sampleRate)
    }

    private func close(_ cur: Current, trimTrailing: Bool, reason: Utterance.Reason, into events: inout [SegmenterEvent]) {
        guard voicedSeconds(cur.voicedFrames) >= config.minVoicedSeconds else {
            events.append(.discarded(cur.id))
            return
        }
        var samples = cur.samples
        if trimTrailing {
            let silence = cur.trailingSilenceFrames * config.frameSamples
            let keep = min(silence, config.samples(config.postRollSeconds))
            samples.removeLast(max(0, silence - keep))
        }
        events.append(.final(Utterance(
            id: cur.id, samples: samples, continuationOf: cur.continuationOf,
            overlapSamples: cur.overlapSamples, voicedSeconds: voicedSeconds(cur.voicedFrames),
            startSample: cur.startSample, reason: reason)))
    }

    /// Sliding window: finalize the current piece at its quietest recent point and continue
    /// in a new utterance that re-includes `overlapSeconds` of audio before the cut.
    private mutating func split(searchSeconds: Double? = nil, into events: inout [SegmenterEvent]) {
        guard let cur = current else { return }
        let n = config.frameSamples
        let frames = cur.frameDB.count
        let search = searchSeconds ?? config.splitSearchSeconds
        let minCutFrame = max(1, (cur.overlapSamples / n) + config.frames(0.5))
        let lo = max(minCutFrame, frames - config.frames(search))
        let hi = max(lo + 1, frames - config.frames(0.4))
        guard lo < frames - 1, hi <= frames else { return }
        // Quietest 100 ms (5-frame moving average) inside the search region.
        var best = hi - 1
        var bestLevel = Float.greatestFiniteMagnitude
        for k in lo..<hi {
            let a = max(0, k - 2), b = min(frames - 1, k + 2)
            var s: Float = 0
            for j in a...b { s += cur.frameDB[j] }
            let avg = s / Float(b - a + 1)
            if avg < bestLevel { bestLevel = avg; best = k }
        }
        let cut = min(cur.samples.count, best * n + n / 2)
        guard cut > cur.overlapSamples else { return }
        let pieceFrames = cut / n
        let voicedBefore = cur.frameDB.prefix(pieceFrames).filter { $0 > config.minSpeechDBFS }.count
        let first = Utterance(
            id: cur.id, samples: Array(cur.samples[0..<cut]), continuationOf: cur.continuationOf,
            overlapSamples: cur.overlapSamples, voicedSeconds: voicedSeconds(max(voicedBefore, cur.voicedFrames / 2)),
            startSample: cur.startSample, reason: .split)
        events.append(.final(first))

        let overlap = min(cut, config.samples(config.overlapSeconds))
        let restStart = cut - overlap
        let nextID = UUID()
        let restSamples = Array(cur.samples[restStart...])
        let restFrames = Array(cur.frameDB[(restStart / n)...])
        current = Current(
            id: nextID, samples: restSamples, frameDB: restFrames,
            voicedFrames: restFrames.filter { $0 > config.minSpeechDBFS }.count,
            trailingSilenceFrames: cur.trailingSilenceFrames, startSample: cur.startSample + restStart,
            nextPartialAt: restSamples.count + config.samples(config.partialIntervalSeconds),
            continuationOf: cur.id, overlapSamples: overlap)
        events.append(.started(nextID, continuationOf: cur.id))
    }
}
