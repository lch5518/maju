import Foundation

/// Text post-processing for recognizer output (Whisper and Cohere): cleanup, hallucination filtering,
/// sliding-window overlap de-duplication and runaway-loop trimming.
enum TextMerge {
    // MARK: Cleanup

    /// Removes non-speech annotations ("[BLANK_AUDIO]", "(music)", "♪"), collapses whitespace.
    static func clean(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        // Parenthesised/starred stage directions without digits: "(웃음)", "(upbeat music)", "*sighs*".
        s = s.replacingOccurrences(of: #"\((?:[^()\d]{1,40})\)"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\*[^*\d]{1,40}\*"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "[♪♫♬]", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^\s*(?:>>|-)\s*"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing but punctuation is not a caption.
        if s.unicodeScalars.allSatisfy({ CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces).contains($0) }) {
            return ""
        }
        return s
    }

    /// Phrases whisper is known to hallucinate on silence/noise (YouTube/broadcast credits).
    /// They are dropped only when they make up the whole utterance.
    static let creditPhrases: [String] = [
        "시청해주셔서감사합니다", "시청해주셔서고맙습니다", "구독과좋아요", "구독과좋아요부탁드립니다",
        "다음영상에서만나요", "mbc뉴스", "kbs뉴스", "sbs뉴스", "자막제공", "자막by", "한글자막",
        "thanksforwatching", "thankyouforwatching", "pleasesubscribe", "subtitlesby",
        "subtitlesbytheamaraorgcommunity", "transcriptionby", "translatedby",
    ]

    /// Short generic outputs that are hallucinations only if whisper itself thinks there is no speech.
    /// (Real short replies such as "네", "Yes." or "감사합니다" are deliberately not listed.)
    static let weakPhrases: Set<String> = ["thankyou", "you", "bye", "아", "음"]

    static func key(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// True if `text` should be dropped as a non-speech hallucination (Whisper: text + its own scores).
    static func isHallucination(_ text: String, noSpeechProb: Float, meanTokenProb: Float, voicedSeconds: Double) -> Bool {
        if isTextHallucination(text) { return true }
        let k = key(text)
        // Whisper is confident there is no speech and the decode itself is unsure.
        if noSpeechProb > 0.6 && meanTokenProb < 0.6 { return true }
        if weakPhrases.contains(k) && noSpeechProb > 0.35 && voicedSeconds < 0.6 { return true }
        return false
    }

    /// Engine-neutral rules: nothing left after cleanup, or a broadcast-credit phrase making up the
    /// utterance. These need no model scores.
    static func isTextHallucination(_ text: String) -> Bool {
        let k = key(text)
        if k.isEmpty { return true }
        return creditPhrases.contains(where: { k.hasPrefix($0) || (k.contains($0) && k.count < $0.count + 12) })
    }

    /// Whisper results get every rule; results without Whisper scores (Cohere) only the text rules —
    /// no score is assumed for them.
    static func isHallucination(_ text: String, scores: WhisperScores?, voicedSeconds: Double) -> Bool {
        guard let scores else { return isTextHallucination(text) }
        return isHallucination(text, noSpeechProb: scores.noSpeechProb, meanTokenProb: scores.meanTokenProb,
                               voicedSeconds: voicedSeconds)
    }

    // MARK: Overlap de-duplication

    struct Token: Equatable {
        let raw: String
        let key: String
    }

    static func tokens(_ s: String) -> [Token] {
        s.split(whereSeparator: { $0.isWhitespace }).map { Token(raw: String($0), key: key(String($0))) }
    }

    /// Removes from the start of `next` the words that re-transcribe the tail of `previous`
    /// (sliding-window overlap). Only the boundary is examined and at most `maxWords` words can
    /// be removed, so genuinely repeated phrases elsewhere ("no, no, no", "Yes." twice) survive.
    /// When several overlap lengths match (repetition right at the boundary, e.g. "thank you,
    /// thank you"), the one closest to `expectedWords` — overlap duration × speaking rate — wins.
    static func removeOverlap(previous: String, next: String, maxWords: Int, expectedWords: Double? = nil) -> String {
        let prev = tokens(previous).filter { !$0.key.isEmpty }
        let nextTokens = tokens(next)
        guard !prev.isEmpty, !nextTokens.isEmpty, maxWords > 0 else { return next }
        let nk = nextTokens.map(\.key)
        let pk = prev.map(\.key)

        var candidates: [(skip: Int, k: Int)] = []
        // skip = leading tokens of `next` to ignore (a word clipped at the window start may decode as garbage).
        for skip in 0...1 {
            let minK = skip == 0 ? 1 : 2
            let upper = min(maxWords, pk.count, nk.count - skip)
            guard upper >= minK else { continue }
            for k in stride(from: upper, through: minK, by: -1) {
                if matches(Array(pk.suffix(k)), Array(nk[skip..<(skip + k)])) { candidates.append((skip, k)) }
            }
        }
        guard !candidates.isEmpty else { return next }
        let chosen: (skip: Int, k: Int)
        if let expected = expectedWords {
            chosen = candidates.min { a, b in
                let da = abs(Double(a.skip + a.k) - expected), db = abs(Double(b.skip + b.k) - expected)
                return da != db ? da < db : (a.skip == b.skip ? a.k > b.k : a.skip < b.skip)
            }!
        } else {
            chosen = candidates.first { $0.skip == 0 } ?? candidates[0]
        }
        return nextTokens.dropFirst(chosen.skip + chosen.k).map(\.raw).joined(separator: " ")
    }

    /// Joins committed window text and the next window's text.
    static func join(_ a: String, _ b: String, language: String? = nil) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if let language, LanguageCode.writesWithoutSpaces(language) { return a + b }
        return a + " " + b
    }

    /// Word-sequence match tolerant of one differing word in sequences of 4+ words
    /// (the overlap region is re-decoded with different context). The first word of the new
    /// window may be the clipped tail of the previous window's word ("1초" → "초", "moved" →
    /// "ved") when at least one more word matches.
    static func matches(_ a: [String], _ b: [String]) -> Bool {
        guard a.count == b.count else { return false }
        var mismatches = 0
        for (i, (x, y)) in zip(a, b).enumerated() where x != y {
            if i == 0, a.count >= 2, !y.isEmpty, x.count > y.count, x.hasSuffix(y) { continue }
            // Allow Korean particles/endings to differ on the last overlapping word ("회의" vs "회의에").
            if hangulRatio(x) > 0.5, hangulRatio(y) > 0.5, x.hasPrefix(y) || y.hasPrefix(x), min(x.count, y.count) >= 2 { continue }
            mismatches += 1
        }
        return a.count >= 4 ? mismatches <= 1 : mismatches == 0
    }

    // MARK: Runaway loops

    /// Trims whisper decode loops: any 1–6 word phrase repeated back-to-back more than
    /// `maxRepeats` times is cut to `maxRepeats`. Natural repetition ("thank you, thank you")
    /// is far below the limit and untouched.
    static func trimLoops(_ s: String, maxRepeats: Int = 4) -> String {
        var words = tokens(s)
        guard words.count > maxRepeats else { return s }
        var changed = true
        while changed {
            changed = false
            outer: for n in 1...6 {
                guard words.count >= n * (maxRepeats + 1) else { continue }
                var i = 0
                while i + n * (maxRepeats + 1) <= words.count {
                    let unit = words[i..<(i + n)].map(\.key)
                    if unit.allSatisfy({ $0.isEmpty }) { i += 1; continue }
                    var reps = 1
                    while i + n * (reps + 1) <= words.count, Array(words[(i + n * reps)..<(i + n * (reps + 1))].map(\.key)) == unit {
                        reps += 1
                    }
                    if reps > maxRepeats {
                        words.removeSubrange((i + n * maxRepeats)..<(i + n * reps))
                        changed = true
                        break outer
                    }
                    i += 1
                }
            }
        }
        return words.map(\.raw).joined(separator: " ")
    }

    /// Script-based language sanity check for EN/KO text.
    static func hangulRatio(_ s: String) -> Double {
        var hangul = 0, letters = 0
        for u in s.unicodeScalars where CharacterSet.letters.contains(u) {
            letters += 1
            if (0xAC00...0xD7A3).contains(u.value) || (0x1100...0x11FF).contains(u.value) || (0x3130...0x318F).contains(u.value) {
                hangul += 1
            }
        }
        return letters == 0 ? 0 : Double(hangul) / Double(letters)
    }

    /// Script plausibility check for all 25 supported languages.
    static func scriptMatches(_ s: String, language: String) -> Bool {
        var total = 0, hangul = 0, kana = 0, han = 0, cyrillic = 0, arabic = 0, hebrew = 0, devanagari = 0, thai = 0, latin = 0
        for u in s.unicodeScalars where CharacterSet.letters.contains(u) {
            total += 1
            let v = u.value
            switch v {
            case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xD7B0...0xD7FF: hangul += 1
            case 0x3040...0x309F, 0x30A0...0x30FF, 0xFF65...0xFF9F: kana += 1
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF: han += 1
            case 0x0400...0x052F: cyrillic += 1
            case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF: arabic += 1
            case 0x0590...0x05FF: hebrew += 1
            case 0x0900...0x097F: devanagari += 1
            case 0x0E00...0x0E7F: thai += 1
            case 0x0041...0x024F, 0x1E00...0x1EFF: latin += 1
            default: break
            }
        }
        guard total > 0 else { return false }
        let t = Double(total)
        switch language {
        case "ko": return Double(hangul) / t >= 0.5
        case "ja": return Double(kana + han) / t >= 0.4
        case "zh": return Double(han) / t >= 0.5 && kana == 0
        case "ru", "uk": return Double(cyrillic) / t >= 0.5
        case "ar": return Double(arabic) / t >= 0.5
        case "he": return Double(hebrew) / t >= 0.5
        case "hi": return Double(devanagari) / t >= 0.5
        case "th": return Double(thai) / t >= 0.5
        default: // Latin-script languages (en, es, fr, de, it, pt, nl, pl, vi, id, ms, tr, da, fi, no, sv)
            return Double(latin) / t >= 0.7 && hangul == 0 && kana == 0 && han == 0 && cyrillic == 0 && arabic == 0 && hebrew == 0 && devanagari == 0 && thai == 0
        }
    }
}
