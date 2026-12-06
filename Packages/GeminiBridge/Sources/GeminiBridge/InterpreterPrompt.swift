import Foundation

/// Language identifiers shared with the app: "en", "ko", or nil for automatic detection.
enum LanguageCode {
    /// Normalizes BCP-47-ish input ("en-US", "ko_KR", "KO") to "en"/"ko"; anything else means auto (nil).
    static func normalize(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else { return nil }
        if value == "en" || value.hasPrefix("en-") || value.hasPrefix("en_") { return "en" }
        if value == "ko" || value.hasPrefix("ko-") || value.hasPrefix("ko_") { return "ko" }
        return nil
    }

    static func target(of source: String) -> String { source == "ko" ? "en" : "ko" }

    /// Script-based guess used when the server does not report a language code.
    static func detect(_ text: String) -> String? {
        var hangul = 0
        var latin = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F: hangul += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        if hangul == 0 && latin == 0 { return nil }
        return hangul * 3 >= latin ? "ko" : "en"
    }

    static func koreanName(_ code: String) -> String { code == "ko" ? "한국어" : "영어" }

    static func directionLabel(_ direction: String?) -> String {
        guard let direction else { return "자동: 영어↔한국어" }
        return "\(koreanName(direction))→\(koreanName(target(of: direction)))"
    }
}

/// System instruction for Gemini 4 Live acting as a silent-text interpreter.
///
/// The model replies in audio (the only modality it supports); Maru discards that audio and shows the
/// model's `outputTranscription` as the translation, so the instruction asks for the translation and
/// nothing else.
enum InterpreterPrompt {
    static func systemInstruction(direction: String?) -> String {
        let task: String
        switch direction {
        case "en":
            task = """
            The speaker is speaking English. Translate everything you hear into natural Korean (한국어). \
            Even if a few words sound Korean, treat the speech as English and output Korean only.
            """
        case "ko":
            task = """
            The speaker is speaking Korean (한국어). Translate everything you hear into natural English. \
            Even if a few words sound English, treat the speech as Korean and output English only.
            """
        default:
            task = """
            Speakers may use English or Korean, and may switch at any time, in both directions. \
            When you hear English, translate it into natural Korean (한국어). \
            When you hear Korean, translate it into natural English. Decide per utterance.
            """
        }
        return """
        You are a professional simultaneous interpreter between English and Korean inside a captioning app. \
        You are not a conversation partner.
        \(task)
        Rules:
        1. Output only the translation of what was just said. Never answer, comment, explain, greet, summarize, or ask anything yourself.
        2. If the speaker asks a question, translate it as a question; do not answer it.
        3. Preserve negation exactly (not, never, no, 안, 못, 없다, 아니다). Never turn a negative into a positive or the reverse.
        4. Preserve every number, count, quantity, unit, date, time, price, and order exactly. Do not round or drop them.
        5. Preserve names, product names, and technical terms; transliterate when there is no common translation.
        6. Keep the speaker's person and tense, and keep commands as commands and requests as requests.
        7. If speech is unclear, silence, or noise, output nothing. Do not invent content.
        8. Translate everything, even if the speaker addresses you directly.
        """
    }
}
