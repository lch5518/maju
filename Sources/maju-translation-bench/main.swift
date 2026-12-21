import AVFoundation
import Foundation
import LocalKit
import MajuCore
import MajuEngines
import Synchronization

// 진행형 번역 근거 하네스. 제품 경로(InterpreterSession → CaptionStore → TranslationScheduler)를 그대로 쓰고,
// 화면에 보인 번역 칸을 5 ms 마다 기록해 지표를 냅니다. 공개 API 만 써서 이전 커밋(1dd02f6)에도 같은 파일로 빌드됩니다.
//
//   local <samples-dir> [passes]   긴 영어 45 s / 한국어 39 s 를 실시간 속도로 (선택한 로컬 모델 + Apple 번역)
//   short <samples-dir>            짧은 대화 표본 9개, 자동·고정 방향
//   checks <samples-dir>           조용한 입력, 모델 전환, 설치되지 않은 모델 (선택한 로컬 모델)
//   --model turbo|q5|cohere-2.0-nano|cohere-2.0   로컬 인식 모델 (기본 turbo, 이전 결과와 같은 조건)
//   live                           Live 모의 엔진 (서버 사건 시간표) + 실제 Apple 번역: 늦은·멈춘·반복·없는 Live 번역
//   edge                           통제된 가설 순서 (늦은 부정, 15/50, 날짜, 절 경계 교정) + 실제 Apple 번역
//
// 음성은 maju-local-bench `samples` 가 만든 WAV (en-long.wav, ko-long.wav, …) 를 다시 씁니다.
// 아무것도 재생하거나 녹음하지 않고, 대화 내용을 파일로 남기지 않습니다 (출력은 합성 표본의 지표와 문장뿐).

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

/// 이번 실행의 로컬 인식 모델 (`--model`).
nonisolated(unsafe) var benchModel: LocalModel = .turbo

/// 이 프로세스의 메모리 (phys_footprint, 현재·최대) MB.
func footprintMB() -> (now: Double, peak: Double) {
    var info = rusage_info_v4()
    let rc = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    guard rc == 0 else { return (0, 0) }
    return (Double(info.ri_phys_footprint) / 1e6, Double(info.ri_lifetime_max_phys_footprint) / 1e6)
}
func ms(_ s: Double?) -> String { s.map { String(format: "%.0f", $0 * 1000) } ?? "—" }

// MARK: - 표본

struct SampleText: Sendable {
    let id: String
    let language: String
    let text: String
    /// 최종 번역에 있어야 할 핵심어 (하나라도).
    let terms: [[String]]
    /// 원문(전사)과 번역을 따로 보는 항목: 이름 · 원문에 있어야 할 표기들 · 번역에 있어야 할 표기들 (하나라도).
    var checks: [Check] = []
}

struct Check: Sendable {
    let label: String
    let source: [String]
    let target: [String]
}

enum Texts {
    static let longEnglish = SampleText(id: "en-long", language: "en", text: """
        Good morning everyone, thanks for joining the Maju planning call. First, the Orion review moved to Thursday, \
        March fifteenth, at ten a.m. Second, please do not ship the fifteen prototype units until the review is done; \
        after that we only need fifty. Third, Daniel is updating the Gemini Whisper build, and he said it is not ready yet. \
        Yuna will test the Korean captions with the local turbo model, and Min-jun will check the translation quality. \
        If the latency is under one second, we will keep the local engine as the default. \
        If it is slower, we will compare it with the cloud engine on the same samples. \
        The budget for this quarter is twelve thousand dollars, and the deadline is the end of April. \
        Thank you, thank you all for the quick updates, and let's meet again next Monday at nine thirty.
        """, terms: [["3월 15일"], ["목요일"], ["15"], ["50"], ["마세요", "않"], ["4월"], ["월요일"]], checks: [
            Check(label: "date 3/15", source: ["march 15", "march fifteenth"], target: ["3월 15일"]),
            Check(label: "Thursday", source: ["thursday"], target: ["목요일"]),
            Check(label: "10 a.m.", source: ["10 a.m", "ten a.m", "10 am", "10am", "10:00"], target: ["오전 10시", "오전 열 시"]),
            Check(label: "15 units", source: ["15", "fifteen"], target: ["15", "열다섯"]),
            Check(label: "50", source: ["50", "fifty"], target: ["50", "쉰", "오십"]),
            Check(label: "negation (do not ship)", source: ["do not ship", "don't ship"], target: ["마세요", "않", "말"]),
            Check(label: "not ready", source: ["not ready"], target: ["않았", "안 됐", "안됐", "아직"]),
            // Apple 번역은 이름을 라틴 글자 그대로 두기도 함 ("Daniel이").
            Check(label: "Daniel", source: ["daniel"], target: ["다니엘", "daniel"]),
            Check(label: "Yuna", source: ["yuna"], target: ["유나", "yuna"]),
            Check(label: "Min-jun", source: ["min-jun", "minjun", "min jun"], target: ["민준", "minjun", "min-jun"]),
            Check(label: "Orion", source: ["orion"], target: ["오리온", "orion"]),
            Check(label: "$12,000", source: ["12,000", "12000", "twelve thousand"], target: ["12,000", "1만 2천", "만 2천", "1만 2,000", "12000"]),
            Check(label: "April", source: ["april"], target: ["4월"]),
            Check(label: "Monday", source: ["monday"], target: ["월요일"]),
            Check(label: "tail (9:30)", source: ["9:30", "9.30", "9 30", "nine thirty", "930"], target: ["9시 30분", "9:30", "아홉 시 반", "9시 반"]),
        ])
    static let longKorean = SampleText(id: "ko-long", language: "ko", text: """
        안녕하세요, 마주 기획 회의에 참석해 주셔서 감사합니다. 먼저 오리온 검토는 3월 15일 목요일 오전 10시로 옮겼습니다. \
        검토가 끝나기 전에는 시제품 열다섯 개를 보내지 마세요. 검토 후에는 쉰 개만 필요합니다. \
        다니엘이 제미니 위스퍼 빌드를 수정하고 있는데 아직 준비되지 않았다고 했습니다. \
        유나는 로컬 터보 모델로 한국어 자막을 시험하고 민준은 번역 품질을 확인할 예정입니다. \
        지연 시간이 1초 미만이면 로컬 엔진을 기본값으로 유지하겠습니다. \
        이번 분기 예산은 만 이천 달러이고 마감은 4월 말입니다. 네, 네, 모두 감사합니다.
        """, terms: [["march 15"], ["thursday"], ["15", "fifteen"], ["50", "fifty"], ["don't", "do not", "not"], ["april"]], checks: [
            Check(label: "date 3/15", source: ["3월 15일"], target: ["march 15"]),
            Check(label: "Thursday", source: ["목요일"], target: ["thursday"]),
            Check(label: "10 a.m.", source: ["오전 10시", "오전 열 시"], target: ["10 a.m", "10 am", "10:00", "ten a.m"]),
            Check(label: "15 units", source: ["15", "열다섯"], target: ["15", "fifteen"]),
            Check(label: "50 (쉰)", source: ["50", "쉰"], target: ["50", "fifty"]),
            Check(label: "negation (보내지 마세요)", source: ["마세요"], target: ["don't", "do not", "not to"]),
            Check(label: "not ready", source: ["않았", "안 됐"], target: ["not ready", "isn't ready", "wasn't ready", "not yet"]),
            Check(label: "Daniel", source: ["다니엘"], target: ["daniel"]),
            Check(label: "Yuna", source: ["유나"], target: ["yuna"]),
            Check(label: "Min-jun", source: ["민준"], target: ["minjun", "min-jun", "min jun"]),
            Check(label: "Orion", source: ["오리온"], target: ["orion"]),
            Check(label: "$12,000", source: ["만 이천", "12,000", "1만 2천", "만 2천", "12000"], target: ["12,000", "12000", "twelve thousand"]),
            Check(label: "April", source: ["4월", "사월"], target: ["april"]),
            Check(label: "tail (모두 감사합니다)", source: ["모두 감사합니다"], target: ["thank you all", "thank you, everyone", "thanks, everyone", "thank you everyone", "thanks everyone"]),
        ])
    static let short: [SampleText] = [
        SampleText(id: "en-question", language: "en", text: "Hi Yuna, can we move the Maju demo to Thursday, March fifteenth at 10 a.m.?", terms: [["목요일"], ["3월"], ["15일"]]),
        SampleText(id: "ko-yes", language: "ko", text: "네.", terms: [["yes"]]),
        SampleText(id: "ko-reply", language: "ko", text: "네, 3월 15일 목요일 오전 10시에 마주 데모 가능합니다.", terms: [["thursday"], ["march 15", "15th of march"]]),
        SampleText(id: "en-negation", language: "en", text: "Please don't ship fifteen units yet. We only need fifty after the Orion review.", terms: [["15"], ["50"], ["마세요", "말아", "않"]]),
        SampleText(id: "ko-negation", language: "ko", text: "아직 열다섯 개는 보내지 마세요. 오리온 검토 후에 쉰 개만 필요해요.", terms: [["15", "fifteen"], ["50", "fifty"], ["don't", "do not", "not"]]),
        SampleText(id: "en-names", language: "en", text: "Daniel said the Gemini Whisper build is not ready, so let's test it on December 6th.", terms: [["12월"], ["6일"]]),
        SampleText(id: "ko-names", language: "ko", text: "김민준 님이 제미니 위스퍼 빌드는 아직 준비되지 않았다고 했어요.", terms: [["not", "isn't", "hasn't", "wasn't"]]),
        SampleText(id: "en-yes", language: "en", text: "Yes.", terms: [["네", "예"]]),
        SampleText(id: "ko-morning", language: "ko", text: "오전에만 가능해요.", terms: [["morning", "a.m"]]),
    ]
}

enum Audio {
    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        precondition(file.processingFormat.sampleRate == 16_000 && file.processingFormat.channelCount == 1)
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buf)
        return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
    }

    /// maju-local-bench 와 같은 결정적 방 잡음 (≈ −62 dBFS).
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

    static func speechBounds(_ s: [Float]) -> (start: Int, end: Int) {
        let n = 320
        var first = 0, last = s.count, found = false, i = 0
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

/// 실시간 속도 마이크 대용: 대본(잡음+음성)을 100 ms 씩 보내고, 대본이 끝나면 방 잡음을 계속 보냅니다.
@MainActor
final class PacedFeed: AudioInput {
    private let script: [Float]
    private var task: Task<Void, Never>?
    private(set) var startWall: Double = 0
    private let seed: UInt64

    init(script: [Float], seed: UInt64) {
        self.script = script
        self.seed = seed
    }

    func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk> {
        let (stream, c) = AsyncStream<AudioChunk>.makeStream()
        let script = self.script
        let seed = self.seed
        let t0 = now()
        startWall = t0
        task = Task.detached(priority: .userInitiated) {
            var noise = Audio.Noise(seed: seed)
            var pushed = 0
            while !Task.isCancelled {
                let end = pushed + 1_600
                let due = t0 + Double(end) / 16_000
                let wait = due - now()
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
                var chunk: [Float]
                if pushed < script.count {
                    chunk = Array(script[pushed..<min(script.count, end)])
                    if chunk.count < 1_600 { chunk += noise.next(1_600 - chunk.count) }
                } else {
                    chunk = noise.next(1_600)
                }
                c.yield(AudioChunk(samples: chunk))
                pushed = end
            }
            c.finish()
        }
        return stream
    }

    func stop() { task?.cancel() }
}

/// 번역기 호출 계수 (원문 길이·소요 시간). 실제 Apple 번역을 감쌉니다.
final class CountingTranslator: TextTranslator {
    struct Call: Sendable { let chars: Int; let seconds: Double; let start: Double }
    let calls = Mutex<[Call]>([])
    let inner: TextTranslator
    init(_ inner: TextTranslator) { self.inner = inner }
    func translate(_ text: String, from: String, to: String) async throws -> String {
        let t = now()
        defer { calls.withLock { $0.append(Call(chars: text.count, seconds: now() - t, start: t)) } }
        return try await inner.translate(text, from: from, to: to)
    }
}

// MARK: - 기록과 지표

@MainActor
final class Tape {
    struct Frame: Sendable, Codable {
        let t: Double
        let id: String
        let source: String
        let translation: String
        let isFinal: Bool
        let authoritative: Bool
    }
    private(set) var frames: [Frame] = []
    private var task: Task<Void, Never>?

    func start(_ store: CaptionStore) {
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.record(store)
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
    }

    func stop(_ store: CaptionStore) { record(store); task?.cancel() }

    func record(_ store: CaptionStore) {
        let t = now()
        for c in store.captions {
            let auth = c.isFinal && c.isTranslationCurrent && !c.translation.isEmpty
            let id = c.id.uuidString
            if let last = frames.last(where: { $0.id == id }), last.translation == c.translation,
               last.source == c.source, last.isFinal == c.isFinal, last.authoritative == auth { continue }
            frames.append(Frame(t: t, id: id, source: c.source, translation: c.translation, isFinal: c.isFinal, authoritative: auth))
        }
    }
}

/// 글자·숫자만 (문장부호·공백만 바뀐 것은 같은 번역).
func core(_ s: String) -> String {
    String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
}

struct Metrics: Codable {
    var sample = ""
    var build = ""
    var pass = 0
    var mode = ""
    var rows = 0
    var firstSource: Double?
    var firstTarget: Double?
    var targetChangesDuringSpeech = 0
    var maxGapDuringSpeech: Double?
    var maxGapAfterFirstTarget: Double?
    var gapAtEnd: Double?
    var finalAfterEnd: Double?
    var authoritativeAfterEnd: Double?
    var blanks = 0
    var translatorCalls = 0
    var translatorChars = 0
    var translatorSeconds = 0.0
    var firstCallSeconds: Double?
    var finalSource = ""
    var finalTranslation = ""
    var previewAtEnd = ""
    var finalMatchesDirect: Bool?
    var missingTerms: [String] = []
    var sourceErrorRate: Double?
    var previewSimilarity: Double?
    // 모델 비교 (Cohere 추가)
    var model = ""
    var loadSeconds: Double?
    var warmupSeconds: Double?
    var firstUsefulSource: Double?
    var medianGap: Double?
    var missingSourceChecks: [String] = []
    var missingTargetChecks: [String] = []
    var partialDecodes = 0
    var windowDecodes = 0
    var droppedWindows = 0
    var otherLanguageDecodes = 0
    var languageRechecks = 0
    var maxDecodeSeconds = 0.0
    var footprintMB = 0.0
    var peakFootprintMB = 0.0
}

func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
    if a.isEmpty { return b.count }
    if b.isEmpty { return a.count }
    var d = Array(0...b.count)
    for i in 1...a.count {
        var prev = d[0]; d[0] = i
        for j in 1...b.count {
            let tmp = d[j]
            d[j] = min(d[j] + 1, d[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
            prev = tmp
        }
    }
    return d[b.count]
}

func similarity(_ a: String, _ b: String) -> Double {
    let x = Array(core(a)), y = Array(core(b))
    guard max(x.count, y.count) > 0 else { return 1 }
    return 1 - Double(levenshtein(x, y)) / Double(max(x.count, y.count))
}

func errorRate(_ ref: String, _ hyp: String, language: String) -> Double {
    func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted).filter { !$0.isEmpty }
    }
    let r: [String], h: [String]
    if language == "ko" { r = words(ref).joined().map(String.init); h = words(hyp).joined().map(String.init) }
    else { r = words(ref); h = words(hyp) }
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

func missing(_ text: String, _ groups: [[String]]) -> [String] {
    let t = text.lowercased()
    return groups.filter { g in !g.contains { t.contains($0.lowercased()) } }.map { $0.first ?? "?" }
}

/// 한 발화(구간 onset…end)의 지표. 여러 줄이 생기면 rows 로 셉니다.
func measure(_ frames: [Tape.Frame], onset: Double, end: Double, sample: SampleText) -> Metrics {
    var m = Metrics()
    m.sample = sample.id
    let mine = frames.filter { $0.t >= onset - 0.5 }
    m.rows = Set(mine.map(\.id)).count
    m.firstSource = mine.first { !$0.source.isEmpty }.map { $0.t - onset }
    // 쓸모 있는 첫 원문: 글자가 든 낱말 2개 이상.
    m.firstUsefulSource = mine.first { f in
        f.source.split(separator: " ").filter { $0.unicodeScalars.contains { CharacterSet.letters.contains($0) } }.count >= 2
    }.map { $0.t - onset }
    // 번역 칸이 실제로 바뀐 순간 (문장부호만 바뀐 것 제외, 줄 구분 없이 화면 기준)
    var changes: [Double] = []
    var lastCore: [String: String] = [:]
    var lastNonEmpty: [String: Bool] = [:]
    for f in mine {
        let c = core(f.translation)
        if c != (lastCore[f.id] ?? "") , !c.isEmpty { changes.append(f.t) }
        if lastNonEmpty[f.id] == true && c.isEmpty { m.blanks += 1 }
        lastCore[f.id] = c
        lastNonEmpty[f.id] = !c.isEmpty
    }
    if let first = mine.first(where: { core($0.translation).count >= 2 }) { m.firstTarget = first.t - onset }
    let during = changes.filter { $0 > onset && $0 <= end }
    m.targetChangesDuringSpeech = during.count
    var gaps: [Double] = []
    var prev = onset
    for t in during { gaps.append(t - prev); prev = t }
    gaps.append(end - prev)
    m.gapAtEnd = end - prev
    m.maxGapDuringSpeech = gaps.max()
    if !gaps.isEmpty { let s = gaps.sorted(); m.medianGap = s[s.count / 2] }
    if let first = during.first {
        var g: [Double] = []
        var p = first
        for t in during.dropFirst() { g.append(t - p); p = t }
        g.append(end - p)
        m.maxGapAfterFirstTarget = g.max()
    }
    if let f = mine.first(where: { $0.isFinal }) { m.finalAfterEnd = f.t - end }
    if let a = mine.first(where: { $0.authoritative }) { m.authoritativeAfterEnd = a.t - end }
    let finals = Dictionary(grouping: mine, by: \.id).compactMap { $0.value.last(where: \.authoritative) ?? $0.value.last }
        .sorted { $0.t < $1.t }
    m.finalSource = finals.map(\.source).joined(separator: " ")
    m.finalTranslation = finals.map(\.translation).joined(separator: " ")
    if let lastPreview = mine.last(where: { !$0.isFinal && !$0.translation.isEmpty }) { m.previewAtEnd = lastPreview.translation }
    m.missingTerms = missing(m.finalTranslation, sample.terms)
    let src = m.finalSource.lowercased(), tgt = m.finalTranslation.lowercased()
    m.missingSourceChecks = sample.checks.filter { c in !c.source.contains { src.contains($0.lowercased()) } }.map(\.label)
    m.missingTargetChecks = sample.checks.filter { c in !c.target.contains { tgt.contains($0.lowercased()) } }.map(\.label)
    m.sourceErrorRate = errorRate(sample.text, m.finalSource, language: sample.language)
    if !m.previewAtEnd.isEmpty { m.previewSimilarity = similarity(m.previewAtEnd, m.finalTranslation) }
    return m
}

func row(_ m: Metrics) -> String {
    "| \(m.build) | \(m.mode) | \(m.sample) | \(m.pass) | \(m.rows) | \(ms(m.firstSource)) | \(ms(m.firstTarget)) | \(m.targetChangesDuringSpeech) | \(ms(m.maxGapDuringSpeech)) | \(ms(m.maxGapAfterFirstTarget)) | \(ms(m.gapAtEnd)) | \(ms(m.finalAfterEnd)) | \(ms(m.authoritativeAfterEnd)) | \(m.blanks) | \(m.translatorCalls) / \(m.translatorChars) | \(m.finalMatchesDirect.map { $0 ? "yes" : "NO" } ?? "—") | \(m.previewSimilarity.map { String(format: "%.2f", $0) } ?? "—") | \(m.missingTerms.isEmpty ? "—" : m.missingTerms.joined(separator: ",")) |"
}

/// 모델 비교 표 (Cohere 추가 후): 불러오기·첫 원문·번역 지연·멈춤·간격·끝→최종, 원문/번역 항목 누락, 버린 창, 메모리.
func modelRow(_ m: Metrics) -> String {
    let checks = m.missingSourceChecks.isEmpty ? "—" : m.missingSourceChecks.joined(separator: ", ")
    let tchecks = m.missingTargetChecks.isEmpty ? "—" : m.missingTargetChecks.joined(separator: ", ")
    return "| \(m.model) | \(m.sample) | \(m.pass) | \(m.rows) | \(ms(m.firstSource)) | \(ms(m.firstUsefulSource)) | \(ms(m.firstTarget)) | \(ms(m.maxGapDuringSpeech)) | \(ms(m.maxGapAfterFirstTarget)) | \(ms(m.medianGap)) | \(m.targetChangesDuringSpeech) | \(ms(m.finalAfterEnd)) | \(ms(m.authoritativeAfterEnd)) | \(m.blanks) | \(m.droppedWindows) | \(m.partialDecodes)/\(m.windowDecodes) | \(m.languageRechecks) | \(String(format: "%.2f", m.maxDecodeSeconds)) | \(m.sourceErrorRate.map { String(format: "%.3f", $0) } ?? "—") | \(checks) | \(tchecks) | \(m.finalMatchesDirect.map { $0 ? "yes" : "NO" } ?? "—") | \(String(format: "%.0f", m.peakFootprintMB)) |"
}

let modelHeader = "| model | sample | pass | rows | first src | first useful src | first target | max freeze (incl. onset) | max freeze after 1st target | median update | target changes | end→final src | end→final full tr | blanks | dropped windows | partial/window decodes | EN/KO rechecks | longest decode s | source WER/CER | source misses | translation misses | final = direct | peak MB |\n|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"

let header = "| build | mode | sample | pass | rows | first src | first target | target changes in speech | max gap in speech | max gap after 1st target | gap at end | end→final | end→authoritative | blanks | calls / chars | final = direct full | preview≈final | missing terms |\n|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"

// MARK: - 로컬 (실제 Whisper + Apple 번역)

@MainActor
func runLocal(sample: SampleText, url: URL, pass: Int, direction: Direction, build: String) async throws -> (Metrics, [Tape.Frame]) {
    let speech = try Audio.read(url)
    let b = Audio.speechBounds(speech)
    let lead = 0.8
    var noise = Audio.Noise(seed: 42 &+ UInt64(pass))
    var script = noise.next(Int(lead * 16_000))
    script += zip(speech, noise.next(speech.count)).map { $0 + $1 }
    let feed = PacedFeed(script: script, seed: 7 &+ UInt64(pass))
    let translator = CountingTranslator(MacTranslatorAdapter())
    let gate = NetworkGate()
    let adapter = LocalEngineAdapter(model: benchModel, segmentation: .continuous)
    let deps = InterpreterSession.Dependencies(
        makeEngine: { _ in adapter }, translator: translator, makeDecider: { nil },
        audio: feed, gate: gate)
    let session = InterpreterSession(dependencies: deps, mode: .local, direction: direction)
    let tape = Tape()
    tape.start(session.store)
    await session.start()
    guard session.phase == .running else { throw NSError(domain: session.errorMessage ?? "start failed", code: 1) }
    let onset = feed.startWall + lead + Double(b.start) / 16_000
    let end = feed.startWall + lead + Double(b.end) / 16_000
    // 발화 끝 + 최종 권위 번역까지 (상한 25 s)
    while now() < end + 25 {
        try? await Task.sleep(nanoseconds: 50_000_000)
        if now() > end, session.store.captions.contains(where: { $0.isFinal }),
           session.store.captions.allSatisfy({ !$0.isFinal || $0.isTranslationCurrent || $0.translationStatus != .pending }),
           session.store.captions.allSatisfy(\.isFinal) { break }
    }
    tape.stop(session.store)
    await session.stop()
    var m = measure(tape.frames, onset: onset, end: end, sample: sample)
    m.build = build
    m.pass = pass
    m.mode = "local " + (direction == .auto ? "auto" : "fixed")
    m.model = benchModel.rawValue
    let d = await adapter.diagnostics()
    m.partialDecodes = d.partialDecodes
    m.windowDecodes = d.windowDecodes
    m.droppedWindows = d.droppedWindows
    m.otherLanguageDecodes = d.otherLanguageDecodes
    m.languageRechecks = d.languageRechecks
    m.maxDecodeSeconds = d.maxDecodeSeconds
    (m.footprintMB, m.peakFootprintMB) = footprintMB()
    let calls = translator.calls.withLock { $0 }
    m.translatorCalls = calls.count
    m.translatorChars = calls.reduce(0) { $0 + $1.chars }
    m.translatorSeconds = calls.reduce(0) { $0 + $1.seconds }
    m.firstCallSeconds = calls.first?.seconds
    if let f = session.store.captions.last(where: \.isFinal) {
        let direct = try? await MacTranslatorAdapter().translate(f.source, from: f.sourceLanguage, to: f.targetLanguage)
        m.finalMatchesDirect = direct == f.translation
    }
    return (m, tape.frames)
}

@MainActor
func local(dir: URL, passes: Int, build: String, out: URL?) async throws {
    let load = try await warmUp()
    var all: [Metrics] = []
    var tapes: [String: [Tape.Frame]] = [:]
    for pass in 1...passes {
        for (sample, file) in [(Texts.longEnglish, "en-long.wav"), (Texts.longKorean, "ko-long.wav")] {
            var (m, frames) = try await runLocal(sample: sample, url: dir.appendingPathComponent(file), pass: pass,
                                                 direction: .auto, build: build)
            m.loadSeconds = load.load
            m.warmupSeconds = load.warmup
            all.append(m)
            tapes["\(sample.id)#\(pass)"] = frames
            print(modelHeader.split(separator: "\n").first!)
            print(modelRow(m))
            print("   final: \(m.finalSource)")
            print("   tr   : \(m.finalTranslation)")
        }
    }
    print("\n" + header)
    for m in all { print(row(m)) }
    print(String(format: "\nmodel %@: load %.2f s + warm-up decode %.2f s (before the sessions; not in the latencies) · %@",
                 benchModel.rawValue, load.load, load.warmup, load.device))
    print("\n" + modelHeader)
    for m in all { print(modelRow(m)) }
    if let out {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(["metrics": all.map { AnyCodableMetrics($0) }]).write(to: out)
        try enc.encode(tapes).write(to: out.deletingPathExtension().appendingPathExtension("tape.json"))
        print("wrote", out.path)
    }
}

struct AnyCodableMetrics: Codable { let m: Metrics; init(_ m: Metrics) { self.m = m } }

/// 모델을 프로세스 캐시에 미리 올립니다 (세션 시작 지연이 지표에 섞이지 않게).
/// 불러오기(Core ML·whisper.cpp)와 Cohere 의 첫 예열 디코드를 따로 잽니다.
@discardableResult
func warmUp() async throws -> (load: Double, warmup: Double, wall: Double, device: String) {
    let t0 = now()
    try await LocalModels.prewarm(benchModel)
    let wall = now() - t0
    let info = await LocalModels.residentEngine()
    print(String(format: "%@ ready in %.2f s (load %.2f s, warm-up decode %.2f s) · %@", benchModel.rawValue, wall,
                 info?.loadSeconds ?? 0, info?.warmupSeconds ?? 0, info?.device ?? "?"))
    return (info?.loadSeconds ?? wall, info?.warmupSeconds ?? 0, wall, info?.device ?? "?")
}

// MARK: - 짧은 발화 (자동·고정)

@MainActor
func short(dir: URL, build: String, out: URL?) async throws {
    try await warmUp()
    var all: [Metrics] = []
    for direction in [Direction.auto, .koToEn] {
        for sample in Texts.short {
            let fixed: Direction = direction == .auto ? .auto : (sample.language == "ko" ? .koToEn : .enToKo)
            let (m, _) = try await runLocal(sample: sample, url: dir.appendingPathComponent("\(sample.id).wav"), pass: 1,
                                            direction: fixed, build: build)
            all.append(m)
            print(row(m), "|", m.finalSource, "→", m.finalTranslation)
        }
    }
    print("\n" + header)
    for m in all { print(row(m)) }
    print("\nmodel \(benchModel.rawValue) — sample | direction | final source → final translation | EN/KO rechecks")
    for m in all { print("| \(m.sample) | \(m.mode) | \(m.finalSource) → \(m.finalTranslation) | \(m.languageRechecks) |") }
    if let out {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(all.map { AnyCodableMetrics($0) }).write(to: out)
    }
}

// MARK: - 보고서: 저장한 JSON 에서 원문/번역 항목을 다시 판정 (측정을 다시 하지 않음)

func report(_ files: [URL]) throws {
    var all: [Metrics] = []
    for f in files {
        let data = try Data(contentsOf: f)
        if let wrapped = try? JSONDecoder().decode([String: [AnyCodableMetrics]].self, from: data), let ms = wrapped["metrics"] {
            all += ms.map(\.m)
        } else {
            all += try JSONDecoder().decode([AnyCodableMetrics].self, from: data).map(\.m)
        }
    }
    let samples = [Texts.longEnglish, Texts.longKorean] + Texts.short
    for i in all.indices {
        guard let sample = samples.first(where: { $0.id == all[i].sample }) else { continue }
        let src = all[i].finalSource.lowercased(), tgt = all[i].finalTranslation.lowercased()
        all[i].missingSourceChecks = sample.checks.filter { c in !c.source.contains { src.contains($0.lowercased()) } }.map(\.label)
        all[i].missingTargetChecks = sample.checks.filter { c in !c.target.contains { tgt.contains($0.lowercased()) } }.map(\.label)
        all[i].missingTerms = missing(all[i].finalTranslation, sample.terms)
    }
    print(modelHeader)
    for m in all { print(modelRow(m)) }
}

// MARK: - 점검: 조용한 입력, 모델 전환, 설치되지 않은 모델

@MainActor
func checks(dir: URL) async throws {
    // 0) 설치되지 않은 모델: 시작이 오류로 끝나고 아무것도 받지 않음 (설치는 사용자가 누를 때만).
    if !LocalModels.installed(benchModel) {
        print("absent model: installed=false in \(LocalModels.directory.path)")
        let s = InterpreterSession(dependencies: .init(makeEngine: { _ in LocalEngineAdapter(model: benchModel) }, translator: MacTranslatorAdapter(),
                                                       makeDecider: { nil }, audio: PacedFeed(script: [], seed: 1), gate: NetworkGate()), mode: .local)
        let ok = await s.start()
        let left = (try? FileManager.default.contentsOfDirectory(atPath: LocalModels.directory.path)) ?? []
        print("  start → \(ok), phase \(s.phase), error: \(s.errorMessage ?? "none"), files in models dir: \(left)")
        return
    }
    // 1) 조용한 입력: 방 잡음(−62 dBFS)만 20 s → 자막 0.
    try await warmUp()
    let quiet = PacedFeed(script: [], seed: 99)
    let adapter = LocalEngineAdapter(model: benchModel, segmentation: .continuous)
    let session = InterpreterSession(dependencies: .init(makeEngine: { _ in adapter }, translator: MacTranslatorAdapter(),
                                                         makeDecider: { nil }, audio: quiet, gate: NetworkGate()), mode: .local)
    await session.start()
    try? await Task.sleep(nanoseconds: 20_000_000_000)
    await session.stop()
    let d = await adapter.diagnostics()
    print("quiet 20 s [\(benchModel.rawValue)]: rows \(session.store.captions.count), partial decodes \(d.partialDecodes), window decodes \(d.windowDecodes), discarded \(d.discardedUtterances)")

    // 2) 모델 전환: 같은 세션 객체로 이 모델 → 다른 모델 → 이 모델, 매번 짧은 발화 하나. 캐시에는 한 모델만.
    let other: LocalModel = benchModel == .cohereNano ? .cohere2B : .cohereNano
    var current = benchModel
    let feedScript = try Audio.read(dir.appendingPathComponent("ko-yes.wav"))
    for step in [benchModel, other, benchModel] where LocalModels.installed(step) {
        current = step
        let t0 = now()
        let model = current
        let s = InterpreterSession(dependencies: .init(makeEngine: { _ in LocalEngineAdapter(model: model) }, translator: MacTranslatorAdapter(),
                                                       makeDecider: { nil }, audio: PacedFeed(script: [Float](repeating: 0, count: 8_000) + feedScript, seed: 5),
                                                       gate: NetworkGate()), mode: .local)
        await s.start()
        let started = now() - t0
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        await s.stop()
        let resident = await LocalModels.residentEngine()
        let fp = footprintMB()
        print(String(format: "switch → %@: start %.2f s, captions %@, cached %@, footprint %.0f MB (peak %.0f MB)", model.rawValue, started,
                     s.store.captions.map { "\($0.sourceLanguage):\($0.source)" }.description, resident?.model.rawValue ?? "none", fp.now, fp.peak))
    }

    print("absent model check: run with MAJU_MODELS_DIR=<empty dir>")
}

// MARK: - Live 모의 (서버 사건 시간표 → RecognitionUpdate, 실제 Apple 번역)

/// LiveEngineAdapter 가 내는 것과 같은 업데이트(누적 원문 + 누적 Live 번역)를 시간표대로 보내는 엔진. 네트워크 없음.
final class TimelineLiveEngine: SpeechEngine {
    struct Event: Sendable { let at: Double; let source: String; let translation: String; let isFinal: Bool }
    let mode: ProcessingMode = .live
    let id = UUID()
    let events: [Event]
    let language: String
    private let task = Mutex<Task<Void, Never>?>(nil)
    let started = Mutex<Double>(0)

    init(events: [Event], language: String) { self.events = events; self.language = language }

    func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        let t0 = now()
        started.withLock { $0 = t0 }
        let events = self.events, id = self.id, lang = self.language
        task.withLock {
            $0 = Task.detached {
                for e in events {
                    let wait = t0 + e.at - now()
                    if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
                    if Task.isCancelled { return }
                    onUpdate(RecognitionUpdate(id: id, source: e.source, translation: e.translation, language: lang, isFinal: e.isFinal))
                }
            }
        }
    }
    func push(_ samples: [Float]) async {}
    func setLanguage(_ language: String?) async {}
    func stop() async { task.withLock { $0 }?.cancel() }
}

@MainActor
final class SilentFeed: AudioInput {
    func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk> { AsyncStream { _ in } }
    func stop() {}
}

enum LiveScenario: String, CaseIterable {
    /// Gemini 처럼 말이 끝난 뒤에야 번역이 흘러나옴.
    case afterEnd = "native-after-end"
    /// 첫 문장 번역만 오고 멈춤 (오래된 누적 번역), 끝난 뒤 나머지.
    case stalled = "native-stalled"
    /// 멈춘 번역을 서버가 200 ms 마다 그대로 다시 보냄 (같은 이벤트 반복).
    case duplicate = "native-duplicated"
    /// 번역이 끝내 없음 → 최종은 로컬 보완.
    case none = "native-none"
    /// 번역이 원문을 꾸준히 따라옴 (대조군: 미리보기 없어야 함).
    case steady = "native-steady"
}

func sentences(_ text: String) -> [String] {
    var out: [String] = []
    var cur = ""
    for w in text.split(separator: " ") {
        cur += (cur.isEmpty ? "" : " ") + w
        if let l = w.last, ".?!".contains(l) { out.append(cur); cur = "" }
    }
    if !cur.isEmpty { out.append(cur) }
    return out
}

/// 원문 낱말은 발화 시간에 고르게, 입력 전사는 1.2 s 마다 누적으로. Live 번역 조각은 미리 Apple 로 번역한 문장.
func liveTimeline(_ sample: SampleText, speech: Double, lead: Double, scenario: LiveScenario,
                  nativeSentences: [String]) -> (events: [TimelineLiveEngine.Event], onset: Double, end: Double) {
    let words = sample.text.split(separator: " ").map(String.init)
    let srcSentences = sentences(sample.text)
    var sentenceEndWord: [Int] = []
    var acc = 0
    for s in srcSentences { acc += s.split(separator: " ").count; sentenceEndWord.append(acc) }
    let onset = lead, end = lead + speech
    let perWord = speech / Double(words.count)
    func spokenWords(at t: Double) -> Int { max(0, min(words.count, Int(((t - onset) / perWord).rounded(.down)))) }
    func source(_ n: Int) -> String { words.prefix(n).joined(separator: " ") }
    func native(sentencesDone k: Int) -> String { nativeSentences.prefix(k).joined(separator: " ") }
    var events: [TimelineLiveEngine.Event] = []
    var t = onset + 1.2
    var nativeNow = ""
    while t <= end + 0.01 {
        let n = spokenWords(at: t)
        switch scenario {
        case .steady:
            // 번역은 1.5 s 늦게, 끝난 문장 단위로
            let lagged = spokenWords(at: t - 1.5)
            nativeNow = native(sentencesDone: sentenceEndWord.filter { $0 <= lagged }.count)
        case .stalled, .duplicate:
            if spokenWords(at: t - 1.5) >= (sentenceEndWord.first ?? 0) { nativeNow = native(sentencesDone: 1) }
        case .afterEnd, .none:
            nativeNow = ""
        }
        events.append(.init(at: t, source: source(n), translation: nativeNow, isFinal: false))
        if scenario == .duplicate, !nativeNow.isEmpty {
            var d = t + 0.2
            while d < t + 1.2 && d <= end { events.append(.init(at: d, source: source(n), translation: nativeNow, isFinal: false)); d += 0.2 }
        }
        t += 1.2
    }
    // 끝: 마지막 입력 전사, 그다음 Live 번역이 흘러나옴 (0.8 s 뒤 시작, 문장마다 0.5 s), turnComplete + 0.7 s 에 최종.
    let full = sample.text
    events.append(.init(at: end + 0.3, source: full, translation: nativeNow, isFinal: false))
    var tail = end + 0.8
    if scenario != .none {
        let startK = nativeNow.isEmpty ? 0 : (scenario == .steady ? nativeSentences.firstIndex { !nativeNow.contains($0) } ?? nativeSentences.count : 1)
        for k in max(1, startK)...nativeSentences.count {
            let text = native(sentencesDone: k)
            if text != nativeNow { events.append(.init(at: tail, source: full, translation: text, isFinal: false)); tail += 0.5 }
            nativeNow = text
        }
    }
    events.append(.init(at: tail + 0.7, source: full, translation: scenario == .none ? "" : nativeNow, isFinal: true))
    return (events.sorted { $0.at < $1.at }, onset, end)
}

@MainActor
func live(build: String, dir: URL?, out: URL?) async throws {
    var all: [Metrics] = []
    for (sample, file) in [(Texts.longEnglish, "en-long.wav"), (Texts.longKorean, "ko-long.wav")] {
        var duration = sample.language == "en" ? 45.4 : 39.0
        if let dir, let s = try? Audio.read(dir.appendingPathComponent(file)) {
            let b = Audio.speechBounds(s)
            duration = Double(b.end - b.start) / 16_000
        }
        let to = sample.language == "en" ? "ko" : "en"
        var native: [String] = []
        for s in sentences(sample.text) { native.append(try await MacTranslatorAdapter().translate(s, from: sample.language, to: to)) }
        for scenario in LiveScenario.allCases {
            let (events, onsetOffset, endOffset) = liveTimeline(sample, speech: duration, lead: 0.8, scenario: scenario,
                                                                 nativeSentences: native)
            let engine = TimelineLiveEngine(events: events, language: sample.language)
            let translator = CountingTranslator(MacTranslatorAdapter())
            let deps = InterpreterSession.Dependencies(makeEngine: { _ in engine }, translator: translator,
                                                       makeDecider: { nil }, audio: SilentFeed(), gate: NetworkGate())
            let session = InterpreterSession(dependencies: deps, mode: .live)
            let tape = Tape()
            tape.start(session.store)
            await session.start()
            let t0 = engine.started.withLock { $0 }
            let end = t0 + endOffset
            while now() < end + 20 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if let c = session.store.captions.first, c.isFinal, c.isTranslationCurrent { try? await Task.sleep(nanoseconds: 200_000_000); break }
            }
            tape.stop(session.store)
            await session.stop()
            var m = measure(tape.frames, onset: t0 + onsetOffset, end: end, sample: sample)
            m.build = build
            m.mode = "live-sim " + scenario.rawValue
            let calls = translator.calls.withLock { $0 }
            m.translatorCalls = calls.count
            m.translatorChars = calls.reduce(0) { $0 + $1.chars }
            print(row(m))
            all.append(m)
        }
    }
    print("\n" + header)
    for m in all { print(row(m)) }
    if let out {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(all.map { AnyCodableMetrics($0) }).write(to: out)
    }
}

// MARK: - 통제된 가설 (실제 Apple 번역)

final class ScriptedLocal: SpeechEngine {
    let mode: ProcessingMode = .local
    private let sink = Mutex<(@Sendable (RecognitionUpdate) -> Void)?>(nil)
    func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws { sink.withLock { $0 = onUpdate } }
    func push(_ samples: [Float]) async {}
    func setLanguage(_ language: String?) async {}
    func stop() async {}
    func emit(_ u: RecognitionUpdate) { sink.withLock { $0 }?(u) }
}

@MainActor
func edge(build: String) async throws {
    let cases: [(String, String, [String])] = [
        ("late negation (ko)", "ko", [
            "아직 열다섯 개는", "아직 열다섯 개는 보내", "아직 열다섯 개는 보내지", "아직 열다섯 개는 보내지 마세요.",
            "아직 열다섯 개는 보내지 마세요. 오리온 검토 후에", "아직 열다섯 개는 보내지 마세요. 오리온 검토 후에 쉰 개만 필요해요.",
        ]),
        ("15/50 revision + negation (en)", "en", [
            "Please ship fifteen", "Please ship fifteen units yet. We", "Please don't ship fifteen units yet. We only",
            "Please don't ship fifteen units yet. We only need fifteen", "Please don't ship fifteen units yet. We only need fifty after the",
            "Please don't ship fifteen units yet. We only need fifty after the Orion review.",
        ]),
        ("date (en)", "en", [
            "Can we move the demo to Thursday,", "Can we move the demo to Thursday, March", "Can we move the demo to Thursday, March 15th",
            "Can we move the demo to Thursday, March 15th at 10 a.m.?",
        ]),
        ("clause-boundary revisions (en)", "en", [
            "First the review moved, so we wait", "First, the review moved. So we wait for Daniel",
            "First, the review was moved. So we wait for Daniel and", "First, the review was moved, so we will wait for Daniel and Yuna.",
        ]),
    ]
    for (title, lang, hyps) in cases {
        let engine = ScriptedLocal()
        let translator = CountingTranslator(MacTranslatorAdapter())
        let deps = InterpreterSession.Dependencies(makeEngine: { _ in engine }, translator: translator, makeDecider: { nil },
                                                   audio: SilentFeed(), gate: NetworkGate())
        let session = InterpreterSession(dependencies: deps, mode: .local)
        await session.start()
        let id = UUID()
        print("== \(title) [\(build)]")
        for (i, h) in hyps.enumerated() {
            let final = i == hyps.count - 1
            engine.emit(RecognitionUpdate(id: id, source: h, language: lang, isFinal: false))
            try? await Task.sleep(nanoseconds: 900_000_000)
            print("  hyp: \(h)\n   → \(session.store.captions.first?.translation ?? "")")
            if final {
                engine.emit(RecognitionUpdate(id: id, source: h, language: lang, isFinal: true))
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let c = session.store.captions.first
                print("  FINAL (same text as last hypothesis) → \(c?.translation ?? "") [authoritative: \(c.map { $0.isFinal && $0.isTranslationCurrent } ?? false)]")
            }
        }
        print("  translator calls \(translator.calls.withLock { $0.count }), chars \(translator.calls.withLock { $0.reduce(0) { $0 + $1.chars } })")
        await session.stop()
    }
}

// MARK: - main

@MainActor
func main() async {
    let args = Array(CommandLine.arguments.dropFirst())
    let build = ProcessInfo.processInfo.environment["MAJU_BENCH_BUILD"] ?? "after"
    let outArg = args.firstIndex(of: "--out").map { URL(fileURLWithPath: args[$0 + 1]) }
    if let i = args.firstIndex(of: "--model") {
        guard i + 1 < args.count, let m = LocalModel(rawValue: args[i + 1]) else {
            print("unknown --model; one of \(LocalModel.allCases.map(\.rawValue))")
            exit(2)
        }
        benchModel = m
    }
    do {
        switch args.first {
        case "local":
            try await local(dir: URL(fileURLWithPath: args[1]), passes: args.count > 2 ? Int(args[2]) ?? 2 : 2, build: build, out: outArg)
        case "short":
            try await short(dir: URL(fileURLWithPath: args[1]), build: build, out: outArg)
        case "live":
            try await live(build: build, dir: args.count > 1 && !args[1].hasPrefix("--") ? URL(fileURLWithPath: args[1]) : nil, out: outArg)
        case "edge":
            try await edge(build: build)
        case "checks":
            try await checks(dir: URL(fileURLWithPath: args[1]))
        case "report":
            try report(args.dropFirst().filter { $0.hasSuffix(".json") }.map { URL(fileURLWithPath: $0) })
        default:
            print("usage: maju-translation-bench local <samples-dir> [passes] | short <samples-dir> | checks <samples-dir> | live [samples-dir] | edge  [--out file.json] [--model turbo|q5|cohere-2.0-nano|cohere-2.0]")
            exit(2)
        }
    } catch {
        print("ERROR:", error)
        exit(1)
    }
    exit(0)
}

await main()
