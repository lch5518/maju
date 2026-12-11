import AVFoundation
import Foundation

/// The shared EN/KO evidence set: an English question and the mirrored Korean reply,
/// short replies, names, dates, negation and the fifteen/fifty quantity trap.
/// Synthesized with macOS `say` (Samantha en_US, Yuna ko_KR) straight to 16 kHz Float32
/// WAV files — nothing is played through the speakers.
struct Sample: Sendable {
    let id: String
    let voice: String
    let language: String
    let text: String
    /// Each entry is a set of acceptable spellings; the transcript must contain one of them.
    let mustHave: [[String]]
    /// Same for the translation into the other language.
    let translationMustHave: [[String]]
}

enum Samples {
    static let conversation: [Sample] = [
        Sample(id: "en-question", voice: "Samantha", language: "en",
               text: "Hi Yuna, can we move the Maju demo to Thursday, March fifteenth at 10 a.m.?",
               mustHave: [["yuna", "yoona", "yu-na"], ["maju"], ["thursday"], ["march"], ["15", "fifteenth"], ["10", "ten"], ["?"]],
               translationMustHave: [["유나"], ["마주", "maju"], ["목요일"], ["3월"], ["15일"], ["오전 10시", "오전 10"], ["?"]]),
        Sample(id: "ko-yes", voice: "Yuna", language: "ko", text: "네.",
               mustHave: [["네"]],
               translationMustHave: [["yes"]]),
        Sample(id: "ko-reply", voice: "Yuna", language: "ko",
               text: "네, 3월 15일 목요일 오전 10시에 마주 데모 가능합니다.",
               mustHave: [["3월", "삼월"], ["15일", "십오일", "15 일"], ["목요일"], ["오전"], ["10시", "열 시", "열시"], ["마주"]],
               translationMustHave: [["yes"], ["march 15", "15th of march", "march fifteenth"], ["thursday"], ["10 a.m", "10 am", "10:00", "10am", "10 o'clock"], ["maju"]]),
        Sample(id: "en-negation", voice: "Samantha", language: "en",
               text: "Please don't ship fifteen units yet. We only need fifty after the Orion review.",
               mustHave: [["don't", "do not"], ["15", "fifteen"], ["50", "fifty"], ["orion"]],
               translationMustHave: [["15", "열다섯"], ["50", "오십", "쉰"], ["오리온", "orion"], ["마세요", "말아", "않"]]),
        Sample(id: "ko-negation", voice: "Yuna", language: "ko",
               text: "아직 열다섯 개는 보내지 마세요. 오리온 검토 후에 쉰 개만 필요해요.",
               mustHave: [["열다섯", "15"], ["마세요", "말아"], ["오리온"], ["쉰", "50", "오십"]],
               translationMustHave: [["15", "fifteen"], ["50", "fifty"], ["orion"], ["don't", "do not", "not"]]),
        Sample(id: "en-names", voice: "Samantha", language: "en",
               text: "Daniel said the Gemini Whisper build is not ready, so let's test it on December 6th.",
               mustHave: [["daniel"], ["gemini"], ["whisper"], ["not", "isn't"], ["december"], ["6", "sixth"]],
               translationMustHave: [["다니엘"], ["제미니", "gemini"], ["위스퍼", "whisper"], ["않", "안 ", "아니"], ["12월"], ["6일"]]),
        Sample(id: "ko-names", voice: "Yuna", language: "ko",
               text: "김민준 님이 제미니 위스퍼 빌드는 아직 준비되지 않았다고 했어요.",
               mustHave: [["김민준"], ["제미니"], ["위스퍼"], ["않았", "안 됐", "안됐"]],
               translationMustHave: [["min-jun", "minjun", "min jun"], ["gemini"], ["whisper"], ["not", "isn't", "hasn't", "wasn't"]]),
        Sample(id: "en-yes", voice: "Samantha", language: "en", text: "Yes.",
               mustHave: [["yes"]],
               translationMustHave: [["네", "예"]]),
        Sample(id: "ko-morning", voice: "Yuna", language: "ko", text: "오전에만 가능해요.",
               mustHave: [["오전"]],
               translationMustHave: [["morning", "a.m"]]),
    ]

    /// ~60 s of continuous speech with only sentence-length pauses (no 0.8 s endpoint),
    /// forcing overlapping sliding windows.
    static let longEnglish = Sample(
        id: "en-long", voice: "Samantha", language: "en",
        text: """
        Good morning everyone, thanks for joining the Maju planning call. First, the Orion review moved to Thursday, \
        March fifteenth, at ten a.m. Second, please do not ship the fifteen prototype units until the review is done; \
        after that we only need fifty. Third, Daniel is updating the Gemini Whisper build, and he said it is not ready yet. \
        Yuna will test the Korean captions with the local turbo model, and Min-jun will check the translation quality. \
        If the latency is under one second, we will keep the local engine as the default. \
        If it is slower, we will compare it with the cloud engine on the same samples. \
        The budget for this quarter is twelve thousand dollars, and the deadline is the end of April. \
        Thank you, thank you all for the quick updates, and let's meet again next Monday at nine thirty.
        """,
        mustHave: [["maju"], ["orion"], ["thursday"], ["15", "fifteenth"], ["fifty", "50"], ["daniel"], ["gemini"],
                   ["not ready"], ["yuna"], ["twelve thousand", "12,000", "12000"], ["april"], ["monday"], ["thank you, thank you", "thank you thank you"]],
        translationMustHave: [])

    static let longKorean = Sample(
        id: "ko-long", voice: "Yuna", language: "ko",
        text: """
        안녕하세요, 마주 기획 회의에 참석해 주셔서 감사합니다. 먼저 오리온 검토는 3월 15일 목요일 오전 10시로 옮겼습니다. \
        검토가 끝나기 전에는 시제품 열다섯 개를 보내지 마세요. 검토 후에는 쉰 개만 필요합니다. \
        다니엘이 제미니 위스퍼 빌드를 수정하고 있는데 아직 준비되지 않았다고 했습니다. \
        유나는 로컬 터보 모델로 한국어 자막을 시험하고 민준은 번역 품질을 확인할 예정입니다. \
        지연 시간이 1초 미만이면 로컬 엔진을 기본값으로 유지하겠습니다. \
        이번 분기 예산은 만 이천 달러이고 마감은 4월 말입니다. 네, 네, 모두 감사합니다.
        """,
        mustHave: [["마주"], ["오리온"], ["3월", "삼월"], ["15일"], ["목요일"], ["열다섯", "15"], ["쉰", "50"], ["다니엘"],
                   ["제미니"], ["준비되지 않았", "준비가 안"], ["4월", "사월"]],
        translationMustHave: [])

    // MARK: - Audio

    /// `say` 에 넘길 발음 표기. 영어 음성(Samantha)은 "Maju"를 "마후"로 읽어 Whisper 가 "Mahu"로 받아씁니다(실측).
    /// "Majoo"로 읽히면 "Maju"로 받아쓰므로 합성할 때만 바꾸고, 채점 기준 문장(`text`)은 그대로 둡니다.
    static func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: "Maju", with: "Majoo")
    }

    static func synthesize(_ sample: Sample, into dir: URL) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(sample.id).wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-v", sample.voice, "-o", url.path, "--file-format=WAVE", "--data-format=LEF32@16000", spoken(sample.text)]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw NSError(domain: "say", code: Int(p.terminationStatus)) }
        return url
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        precondition(file.processingFormat.sampleRate == 16_000 && file.processingFormat.channelCount == 1)
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buf)
        return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
    }

    /// Deterministic low-level white noise (default ≈ -62 dBFS RMS) standing in for a quiet room + mic.
    struct Noise {
        var state: UInt64
        let amplitude: Float
        init(seed: UInt64 = 0x5EED, amplitude: Float = 0.0014) { state = seed; self.amplitude = amplitude }
        mutating func next(_ n: Int) -> [Float] {
            (0..<n).map { _ in
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let u = Float(state >> 40) / Float(1 << 24)
                return (u * 2 - 1) * amplitude * 1.732
            }
        }
    }

    /// First/last 20 ms frame louder than -45 dBFS.
    static func speechBounds(_ s: [Float]) -> (start: Int, end: Int) {
        let n = 320
        var first = 0, last = s.count
        var found = false
        var i = 0
        while i + n <= s.count {
            var e: Float = 0
            for j in i..<(i + n) { e += s[j] * s[j] }
            let db = 20 * log10(max((e / Float(n)).squareRoot(), 1e-6))
            if db > -45 { if !found { first = i; found = true }; last = i + n }
            i += n
        }
        return (first, last)
    }
}

enum Score {
    static func norm(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "’", with: "'") }

    /// Missing key terms (names, digits, negation...).
    static func missing(_ text: String, _ groups: [[String]]) -> [String] {
        let t = norm(text)
        return groups.filter { g in !g.contains { t.contains(norm($0)) } }.map { $0.first ?? "?" }
    }

    static func words(_ s: String) -> [String] {
        norm(s).components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted).filter { !$0.isEmpty }
    }

    /// Word error rate (EN) or character error rate (KO, ignoring spaces/punctuation).
    static func errorRate(_ ref: String, _ hyp: String, language: String) -> Double {
        let r: [String], h: [String]
        if language == "ko" {
            r = words(ref).joined().map(String.init)
            h = words(hyp).joined().map(String.init)
        } else {
            r = words(ref); h = words(hyp)
        }
        guard !r.isEmpty else { return h.isEmpty ? 0 : 1 }
        var d = Array(0...h.count)
        for i in 1...r.count {
            var prev = d[0]; d[0] = i
            for j in stride(from: 1, through: h.count, by: 1) {
                let tmp = d[j]
                d[j] = min(d[j] + 1, d[j - 1] + 1, prev + (r[i - 1] == h[j - 1] ? 0 : 1))
                prev = tmp
            }
        }
        return Double(d[h.count]) / Double(r.count)
    }
}
