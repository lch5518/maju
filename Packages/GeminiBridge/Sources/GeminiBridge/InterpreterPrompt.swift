import Foundation
import NaturalLanguage

/// Language identifiers shared with the app: 25 supported ISO 639-1 codes, or nil for automatic detection.
enum LanguageCode {
    static let supported: Set<String> = [
        "en", "ko", "ja", "zh", "es", "fr", "de", "it", "pt", "nl", "pl", "ar", "vi",
        "ru", "hi", "id", "th", "tr", "uk", "da", "fi", "he", "ms", "no", "sv",
    ]

    /// Normalizes BCP-47-ish input ("en-US", "ko_KR", "zh-Hans", "nb-NO") to a canonical 2-letter code; anything else -> nil.
    static func normalize(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else { return nil }
        var base = String(value.prefix { $0 != "-" && $0 != "_" })
        if base == "nb" || base == "nn" { base = "no" }
        if base == "iw" { base = "he" }
        return supported.contains(base) ? base : nil
    }

    static func target(of source: String, in pair: (String, String) = ("en", "ko")) -> String {
        source == pair.1 ? pair.0 : pair.1
    }

    /// Script/NL-based guess used when the server does not report a language code.
    static func detect(_ text: String, in pair: (String, String) = ("en", "ko")) -> String? {
        if (pair.0 == "en" && pair.1 == "ko") || (pair.0 == "ko" && pair.1 == "en") {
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
        guard text.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [NLLanguage(rawValue: pair.0), NLLanguage(rawValue: pair.1)]
        recognizer.processString(text)
        if let dominant = recognizer.dominantLanguage, let code = normalize(dominant.rawValue),
           code == pair.0 || code == pair.1 {
            return code
        }
        return nil
    }

    static func koreanName(_ code: String) -> String {
        switch code {
        case "en": "영어"
        case "ko": "한국어"
        case "ja": "일본어"
        case "zh": "중국어"
        case "es": "스페인어"
        case "fr": "프랑스어"
        case "de": "독일어"
        case "it": "이탈리아어"
        case "pt": "포르투갈어"
        case "nl": "네덜란드어"
        case "pl": "폴란드어"
        case "ar": "아랍어"
        case "vi": "베트남어"
        case "ru": "러시아어"
        case "hi": "힌디어"
        case "id": "인도네시아어"
        case "th": "태국어"
        case "tr": "튀르키예어"
        case "uk": "우크라이나어"
        case "da": "덴마크어"
        case "fi": "핀란드어"
        case "he": "히브리어"
        case "ms": "말레이어"
        case "no": "노르웨이어"
        case "sv": "스웨덴어"
        default: code.uppercased()
        }
    }

    static func promptName(_ code: String) -> String {
        switch code {
        case "en": "English"
        case "ko": "Korean (한국어)"
        case "ja": "Japanese (日本語)"
        case "zh": "Chinese (中文)"
        case "es": "Spanish (Español)"
        case "fr": "French (Français)"
        case "de": "German (Deutsch)"
        case "it": "Italian (Italiano)"
        case "pt": "Portuguese (Português)"
        case "nl": "Dutch (Nederlands)"
        case "pl": "Polish (Polski)"
        case "ar": "Arabic (العربية)"
        case "vi": "Vietnamese (Tiếng Việt)"
        case "ru": "Russian (Русский)"
        case "hi": "Hindi (हिन्दी)"
        case "id": "Indonesian (Bahasa Indonesia)"
        case "th": "Thai (ไทย)"
        case "tr": "Turkish (Türkçe)"
        case "uk": "Ukrainian (Українська)"
        case "da": "Danish (Dansk)"
        case "fi": "Finnish (Suomi)"
        case "he": "Hebrew (עברית)"
        case "ms": "Malay (Bahasa Melayu)"
        case "no": "Norwegian (Norsk)"
        case "sv": "Swedish (Svenska)"
        default: code
        }
    }

    static func directionLabel(_ direction: String?, pair: (String, String) = ("en", "ko")) -> String {
        guard let direction else { return "자동: \(koreanName(pair.0))↔\(koreanName(pair.1))" }
        return "\(koreanName(direction))→\(koreanName(target(of: direction, in: pair)))"
    }
}

/// System instruction for Gemini 4 Live acting as a silent-text interpreter.
///
/// The model replies in audio (the only modality it supports); Maju discards that audio and shows the
/// model's `outputTranscription` as the translation, so the instruction asks for the translation and
/// nothing else.
enum InterpreterPrompt {
    static func systemInstruction(direction: String?, pair: (String, String) = ("en", "ko")) -> String {
        let a = LanguageCode.normalize(pair.0) ?? "en"
        let bRaw = LanguageCode.normalize(pair.1) ?? "ko"
        let b = bRaw == a ? (a == "ko" ? "en" : "ko") : bRaw
        let nameA = LanguageCode.promptName(a)
        let nameB = LanguageCode.promptName(b)
        let fixed = LanguageCode.normalize(direction)

        let task: String
        if let fixed, fixed == a || fixed == b {
            let sourceName = fixed == a ? nameA : nameB
            let targetName = fixed == a ? nameB : nameA
            task = """
            The speaker is speaking \(sourceName). Translate everything you hear into natural \(targetName). \
            Even if a few words sound like \(targetName), treat the speech as \(sourceName) and output \(targetName) only.
            """
        } else {
            task = """
            Speakers may use \(nameA) or \(nameB), and may switch at any time, in both directions. \
            When you hear \(nameA), translate it into natural \(nameB). \
            When you hear \(nameB), translate it into natural \(nameA). Decide per utterance.
            """
        }
        return """
        You are a professional simultaneous interpreter between \(nameA) and \(nameB) inside a captioning app. \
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
