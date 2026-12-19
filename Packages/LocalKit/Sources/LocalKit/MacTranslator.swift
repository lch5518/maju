import Foundation
import Synchronization
import Translation

/// On-device EN↔KO translation through Apple's Translation framework, using only language
/// packs that are already installed (`TranslationSession(installedSource:target:preferredStrategy:)`).
/// It never triggers a download; the UI does that with SwiftUI
/// `.translationTask(source:target:preferredStrategy: .highFidelity)` + `prepareTranslation()`.
///
/// Strategy is always explicit. Apple's *default* strategy depends on the SDK version recorded in
/// the executable's LC_BUILD_VERSION: `swift build` with the Command Line Tools records SDK 26.0,
/// for which the default is `.lowLatency`, while a binary linked with SDK 27.2 defaults to
/// `.highFidelity`. On this Mac only the `.highFidelity` EN↔KO packs are installed, so relying on
/// the default made every translation throw `notInstalled` in SwiftPM-built binaries.
/// MacTranslator therefore asks for each strategy explicitly (`.highFidelity` first, then
/// `.lowLatency`) and uses whichever is installed, for both `installed` and `translate`.
public enum MacTranslator {
    /// Translates `source` from `from` to `to` ("en"/"ko"). Same-language input is returned as is.
    /// Throws `LocalKitError.translationNotInstalled` when no pack for the pair is installed.
    public static func translate(_ source: String, from: String, to: String) async throws -> String {
        guard let src = LanguageCode.normalize(from) else { throw LocalKitError.unsupportedLanguage(from) }
        guard let dst = LanguageCode.normalize(to) else { throw LocalKitError.unsupportedLanguage(to) }
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || src == dst { return text }

        let box = try await SessionPool.session(from: src, to: dst)
        do {
            // Always go through Apple first, so pack/availability errors surface identically for
            // every input; then correct the verified whole-utterance affirmative quirk.
            let response = try await box.session.translate(text)
            if let fixed = ConversationalReply.translation(of: text, from: src, to: dst) { return fixed }
            return WeekdayGuard.repair(source: text, translation: response.targetText, from: src, to: dst)
        } catch {
            if TranslationError.notInstalled ~= error {
                SessionPool.evict(from: src, to: dst)
                throw LocalKitError.translationNotInstalled(from: src, to: dst)
            }
            throw error
        }
    }

    /// True when an EN↔KO pack for this direction is installed (either strategy).
    public static func installed(from: String, to: String) async -> Bool {
        guard let src = LanguageCode.normalize(from), let dst = LanguageCode.normalize(to) else { return false }
        if src == dst { return true }
        return await PackStrategy.installed(from: src, to: dst) != nil
    }

    /// The pack strategy MacTranslator will use for this direction ("highFidelity", "lowLatency",
    /// "system-default"), or nil when nothing is installed. Diagnostics only.
    package static func strategyName(from: String, to: String) async -> String? {
        guard let src = LanguageCode.normalize(from), let dst = LanguageCode.normalize(to) else { return nil }
        return await PackStrategy.installed(from: src, to: dst)?.rawValue
    }
}

/// Which Apple Translation pack family to use.
enum PackStrategy: String, Sendable {
    case highFidelity
    case lowLatency
    /// macOS < 26.4 (no Strategy API): whatever the system default is.
    case systemDefault = "system-default"

    /// First strategy whose pack for `from`→`to` is installed (`.highFidelity` preferred).
    static func installed(from: String, to: String) async -> PackStrategy? {
        let a = Locale.Language(identifier: from), b = Locale.Language(identifier: to)
        if #available(macOS 26.4, *) {
            if await LanguageAvailability(preferredStrategy: .highFidelity).status(from: a, to: b) == .installed {
                return .highFidelity
            }
            if await LanguageAvailability(preferredStrategy: .lowLatency).status(from: a, to: b) == .installed {
                return .lowLatency
            }
            return nil
        }
        return await LanguageAvailability().status(from: a, to: b) == .installed ? .systemDefault : nil
    }

    func makeSession(from: String, to: String) -> TranslationSession {
        let a = Locale.Language(identifier: from), b = Locale.Language(identifier: to)
        if #available(macOS 26.4, *) {
            switch self {
            case .highFidelity: return TranslationSession(installedSource: a, target: b, preferredStrategy: .highFidelity)
            case .lowLatency: return TranslationSession(installedSource: a, target: b, preferredStrategy: .lowLatency)
            case .systemDefault: break
            }
        }
        return TranslationSession(installedSource: a, target: b)
    }
}

/// Fix for a verified Apple Translation quirk on macOS 27.2 (ko→en, installed packs, both
/// strategies' availability checked): a bare "네" translates to "you" (and a bare "예" to
/// "old times"), while "네." → "Yes." is correct. In conversation an utterance consisting *only*
/// of an affirmative reply token is "Yes", so exactly those whole-utterance forms replace Apple's
/// output. Anything longer ("네, 맞아요.", "네 개만 보내 주세요.", "오전 10시에 만나요.") is Apple's
/// translation unchanged.
enum ConversationalReply {
    static let affirmatives: [String] = ["네", "예", "넵", "넹", "응", "웅"]

    static func translation(of text: String, from: String, to: String) -> String? {
        guard from == "ko", to == "en" else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let question = trimmed.hasSuffix("?") || trimmed.hasSuffix("？")
        let core = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".!?。！？,~…").union(.whitespaces))
        guard !core.isEmpty else { return nil }
        let words = core.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        guard !words.isEmpty, words.count <= 3 else { return nil }
        // Each word must be an affirmative token, allowing doubled forms like "네네" / "예예".
        var count = 0
        for w in words {
            let w = w.trimmingCharacters(in: CharacterSet(charactersIn: ".!~…"))
            guard let unit = affirmatives.first(where: { a in
                !w.isEmpty && w.count % a.count == 0 && String(repeating: a, count: w.count / a.count) == w
            }) else { return nil }
            count += w.count / unit.count
        }
        if question { return "Yes?" }
        return count >= 2 ? "Yes, yes." : "Yes."
    }
}

/// Narrow safeguard for a verified Apple Translation date error (macOS 27.2, highFidelity):
/// "…hold 15 Navara units until Thursday…" → "수요일까지…" (Wednesday).
///
/// The translation's weekday is replaced by the source's only when ALL of these hold:
/// - the source names exactly one explicit weekday and the translation exactly one *different* one;
/// - the source weekday is directly anchored: in English preceded by until/till/by/on/to/for/
///   this/next/from/every/through or by nothing/punctuation; in Korean followed by a particle
///   (까지, 에, 로, 부터, 은/는, 이/가, 만, 도), whitespace or punctuation;
/// - neither side contains relative-day wording ("the day before", "after", "days", "전날",
///   "다음 날", "하루", "이틀", "~일 전/후"…), where a different weekday can be correct.
/// Anything else — zero or several weekdays, relative arithmetic, abbreviations — is left as Apple
/// translated it.
enum WeekdayGuard {
    static let english = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let korean = ["월요일", "화요일", "수요일", "목요일", "금요일", "토요일", "일요일"]

    static let relativeEnglish = try! NSRegularExpression(
        pattern: #"(?i)\b(before|after|prior|following|preceding|previous|eve|days?|weeks?|fortnight|later|earlier|ago)\b"#)
    static let relativeKorean = try! NSRegularExpression(
        pattern: #"(전날|전 날|다음 ?날|이튿날|하루|이틀|사흘|나흘|다다음|전후|일 ?(전|후|뒤)|주 ?(전|후|뒤)|요일 ?(전|후|뒤|다음))"#)
    static let anchorWordsEN: Set<String> = ["until", "till", "til", "by", "on", "to", "for", "this", "next", "from", "every", "through", "starting"]
    static let particlesKO = ["까지", "에", "로", "으로", "부터", "은", "는", "이", "가", "만", "도", "엔"]

    static func weekdays(in text: String, language: String) -> [(index: Int, range: Range<String.Index>)] {
        var out: [(Int, Range<String.Index>)] = []
        if language == "en" {
            let re = try! NSRegularExpression(pattern: #"(?i)\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday)s?\b"#)
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range(at: 1), in: text), let i = english.firstIndex(of: text[r].lowercased()) else { continue }
                out.append((i, r))
            }
        } else {
            for (i, day) in korean.enumerated() {
                var from = text.startIndex
                while let r = text.range(of: day, range: from..<text.endIndex) {
                    out.append((i, r))
                    from = r.upperBound
                }
            }
        }
        return out
    }

    static func hasRelativeWording(_ text: String, language: String) -> Bool {
        let re = language == "en" ? relativeEnglish : relativeKorean
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Is the weekday at `range` used directly as a date ("until Thursday", "목요일까지")?
    static func isAnchored(_ text: String, _ range: Range<String.Index>, language: String) -> Bool {
        if language == "en" {
            let before = text[..<range.lowerBound]
            let trimmed = before.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.last.map({ ".,;:!?\"(".contains($0) }) == true { return true }
            let previousWord = trimmed.split(whereSeparator: { !$0.isLetter }).last.map { $0.lowercased() } ?? ""
            return anchorWordsEN.contains(previousWord)
        }
        let after = text[range.upperBound...]
        if after.isEmpty || after.first.map({ $0.isWhitespace || $0.isPunctuation }) == true { return true }
        return particlesKO.contains { after.hasPrefix($0) }
    }

    static func repair(source: String, translation: String, from: String, to: String) -> String {
        guard (from == "en" && to == "ko") || (from == "ko" && to == "en") else { return translation }
        let s = weekdays(in: source, language: from)
        let t = weekdays(in: translation, language: to)
        guard s.count == 1, t.count == 1, s[0].index != t[0].index else { return translation }
        guard !hasRelativeWording(source, language: from), !hasRelativeWording(translation, language: to) else { return translation }
        guard isAnchored(source, s[0].range, language: from) else { return translation }
        var day = to == "en" ? english[s[0].index] : korean[s[0].index]
        if to == "en" {
            let original = translation[t[0].range]
            if original.first?.isUppercase == true { day = day.prefix(1).uppercased() + day.dropFirst() }
            if original == original.uppercased() { day = day.uppercased() }
        }
        var fixed = translation
        fixed.replaceSubrange(t[0].range, with: day)
        return fixed
    }
}

/// Caches one installed-only TranslationSession per direction.
final class SessionBox: @unchecked Sendable {
    let session: TranslationSession
    let strategy: PackStrategy
    init(_ session: TranslationSession, strategy: PackStrategy) { self.session = session; self.strategy = strategy }
}

enum SessionPool {
    private static let pool = Mutex<[String: SessionBox]>([:])

    static func session(from: String, to: String) async throws -> SessionBox {
        let key = "\(from)>\(to)"
        if let box = pool.withLock({ $0[key] }) { return box }
        guard let strategy = await PackStrategy.installed(from: from, to: to) else {
            throw LocalKitError.translationNotInstalled(from: from, to: to)
        }
        return pool.withLock { p in
            if let box = p[key] { return box }
            let box = SessionBox(strategy.makeSession(from: from, to: to), strategy: strategy)
            p[key] = box
            return box
        }
    }

    static func evict(from: String, to: String) {
        _ = pool.withLock { $0.removeValue(forKey: "\(from)>\(to)") }
    }
}
