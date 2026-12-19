import Foundation
import Testing
@testable import LocalKit

@Suite("Text post-processing")
struct TextMergeTests {
    @Test func cleanRemovesAnnotationsAndPunctuationOnly() {
        #expect(TextMerge.clean(" [BLANK_AUDIO] ") == "")
        #expect(TextMerge.clean("(upbeat music) Hello  there ♪") == "Hello there")
        #expect(TextMerge.clean("(웃음) 네, 좋아요.") == "네, 좋아요.")
        #expect(TextMerge.clean("We need (15) units") == "We need (15) units")
        #expect(TextMerge.clean(" ... ") == "")
    }

    @Test func hallucinationsDroppedButRealShortRepliesKept() {
        #expect(TextMerge.isHallucination("시청해주셔서 감사합니다.", noSpeechProb: 0.1, meanTokenProb: 0.9, voicedSeconds: 2))
        #expect(TextMerge.isHallucination("Thanks for watching!", noSpeechProb: 0.1, meanTokenProb: 0.9, voicedSeconds: 2))
        #expect(TextMerge.isHallucination("you", noSpeechProb: 0.5, meanTokenProb: 0.7, voicedSeconds: 0.3))
        #expect(!TextMerge.isHallucination("네.", noSpeechProb: 0.5, meanTokenProb: 0.7, voicedSeconds: 0.25))
        #expect(!TextMerge.isHallucination("Yes.", noSpeechProb: 0.5, meanTokenProb: 0.7, voicedSeconds: 0.3))
        #expect(!TextMerge.isHallucination("감사합니다.", noSpeechProb: 0.4, meanTokenProb: 0.8, voicedSeconds: 0.5))
        #expect(!TextMerge.isHallucination("Thank you, thank you all.", noSpeechProb: 0.1, meanTokenProb: 0.9, voicedSeconds: 1.5))
    }

    @Test func overlapRemovedAtBoundaryOnly() {
        let prev = "the Orion review moved to Thursday"
        #expect(TextMerge.removeOverlap(previous: prev, next: "to Thursday, March fifteenth", maxWords: 6) == "March fifteenth")
        // Clipped first word decoded as garbage, then the overlap.
        #expect(TextMerge.removeOverlap(previous: prev, next: "ved to Thursday, March", maxWords: 6) == "March")
        // No overlap → untouched.
        #expect(TextMerge.removeOverlap(previous: prev, next: "March fifteenth at ten", maxWords: 6) == "March fifteenth at ten")
        // Clipped first word of the new window ("1초" heard as "초") — real case from the 39 s Korean run.
        #expect(TextMerge.removeOverlap(previous: "지연 시간이 1초 미만이면", next: "초 미만이면 로컬 엔진을 기본값으로", maxWords: 5)
                == "로컬 엔진을 기본값으로")
        // A lone matching suffix is not enough evidence on its own.
        #expect(TextMerge.removeOverlap(previous: "we meet today", next: "day one starts", maxWords: 5) == "day one starts")
        // Korean eojeol with a different particle on the overlapping word.
        #expect(TextMerge.removeOverlap(previous: "오리온 검토는 목요일로", next: "목요일로 옮겼습니다", maxWords: 5) == "옮겼습니다")
    }

    @Test func naturalRepetitionPreservedAcrossBoundary() {
        // Speaker said "thank you, thank you all"; the overlap only covers the second "thank you".
        let r = TextMerge.removeOverlap(previous: "updates and thank you, thank you", next: "thank you all for the updates",
                                        maxWords: 6, expectedWords: 2)
        #expect(r == "all for the updates")
        // Overlap covered both "no"s: expected word count picks the longer match.
        let r2 = TextMerge.removeOverlap(previous: "I said no no no", next: "no no no more today", maxWords: 6, expectedWords: 3)
        #expect(r2 == "more today")
        // Overlap covered one "no": expected count picks the shorter match, keeping real repeats.
        let r3 = TextMerge.removeOverlap(previous: "I said no no", next: "no no more today", maxWords: 6, expectedWords: 1)
        #expect(r3 == "no more today")
    }

    @Test func runawayLoopsTrimmedNaturalRepeatsKept() {
        #expect(TextMerge.trimLoops("no, no, no, I mean it") == "no, no, no, I mean it")
        #expect(TextMerge.trimLoops("thank you thank you thank you") == "thank you thank you thank you")
        let loop = Array(repeating: "the same", count: 12).joined(separator: " ")
        #expect(TextMerge.trimLoops(loop) == Array(repeating: "the same", count: 4).joined(separator: " "))
    }

    @Test func languageNormalization() {
        #expect(LanguageCode.normalize("ko-KR") == "ko")
        #expect(LanguageCode.normalize("EN_us") == "en")
        #expect(LanguageCode.normalize("ja-JP") == "ja")
        #expect(LanguageCode.normalize("zh-Hans") == "zh")
        #expect(LanguageCode.normalize("nb-NO") == "no")
        #expect(LanguageCode.normalize("zz") == nil)
        #expect(LanguageCode.normalize(nil) == nil)
        #expect(LocalModel.turbo.supportedLanguages.count == 25)
        #expect(LocalModel.q5.supportedLanguages.count == 25)
        #expect(LocalModel.cohereNano.supportedLanguages.count == 13)
        #expect(LocalModel.cohere2B.supportedLanguages.count == 13)
        #expect(LocalModel.turbo.supports(language: "ru"))
        #expect(!LocalModel.cohereNano.supports(language: "ru"))
        #expect(LocalModel.cohereNano.supports(language: "ja"))
        #expect(TextMerge.scriptMatches("こんにちは", language: "ja"))
        #expect(TextMerge.scriptMatches("Привет мир", language: "ru"))
        #expect(TextMerge.scriptMatches("مرحبا بالعالم", language: "ar"))
        #expect(!TextMerge.scriptMatches("안녕하세요", language: "en"))
    }
}

@Suite("Translation corrections")
struct TranslationCorrectionTests {
    @Test func isolatedAffirmativeBecomesYes() {
        #expect(ConversationalReply.translation(of: "네", from: "ko", to: "en") == "Yes.")
        #expect(ConversationalReply.translation(of: "네.", from: "ko", to: "en") == "Yes.")
        #expect(ConversationalReply.translation(of: " 예 ", from: "ko", to: "en") == "Yes.")
        #expect(ConversationalReply.translation(of: "넵!", from: "ko", to: "en") == "Yes.")
        #expect(ConversationalReply.translation(of: "네네", from: "ko", to: "en") == "Yes, yes.")
        #expect(ConversationalReply.translation(of: "네, 네.", from: "ko", to: "en") == "Yes, yes.")
        #expect(ConversationalReply.translation(of: "네?", from: "ko", to: "en") == "Yes?")
    }

    @Test func everythingElseUntouched() {
        for s in ["네, 맞아요.", "네 개만 보내 주세요.", "오전에만 가능해요.", "오전 10시에 만나요.", "아니요.", "네가 했어?", "예약했어요."] {
            #expect(ConversationalReply.translation(of: s, from: "ko", to: "en") == nil, "\(s)")
        }
        #expect(ConversationalReply.translation(of: "네", from: "en", to: "ko") == nil)
        #expect(ConversationalReply.translation(of: "Yes", from: "en", to: "ko") == nil)
    }

    @Test func weekdayGuardFixesSingleExplicitMismatch() {
        let src = "Please ask Daniel Kim if we should hold 15 Navara units until Thursday. Do not send them today."
        let bad = "수요일까지 15개의 나바라 유닛을 보관해야 하는지 다니엘 김에게 물어보세요. 오늘 보내지 마세요."
        #expect(WeekdayGuard.repair(source: src, translation: bad, from: "en", to: "ko")
                == "목요일까지 15개의 나바라 유닛을 보관해야 하는지 다니엘 김에게 물어보세요. 오늘 보내지 마세요.")
        #expect(WeekdayGuard.repair(source: "목요일까지 보내 주세요.", translation: "Please send it by Wednesday.", from: "ko", to: "en")
                == "Please send it by Thursday.")
    }

    @Test func weekdayGuardLeavesAmbiguousAlone() {
        // Correct translation.
        #expect(WeekdayGuard.repair(source: "See you Thursday.", translation: "목요일에 봐요.", from: "en", to: "ko") == "목요일에 봐요.")
        // Two weekdays in the source → never rewritten.
        let two = "목요일 오전에는 내게만 보내주세요. 금요일에는 보내지 마세요."
        #expect(WeekdayGuard.repair(source: two, translation: "Send it Wednesday. Not on Friday.", from: "ko", to: "en")
                == "Send it Wednesday. Not on Friday.")
        // Two weekdays in the translation → never rewritten.
        #expect(WeekdayGuard.repair(source: "Move it to Thursday.", translation: "수요일에서 금요일로 옮겨요.", from: "en", to: "ko")
                == "수요일에서 금요일로 옮겨요.")
        // No weekday in the translation.
        #expect(WeekdayGuard.repair(source: "Move it to Thursday.", translation: "내일로 옮겨요.", from: "en", to: "ko") == "내일로 옮겨요.")
    }

    @Test func weekdayGuardNeverTouchesRelativeDates() {
        // Correct translations of relative dates name a different weekday on purpose.
        let cases: [(String, String, String, String)] = [
            ("Send it the day before Thursday.", "수요일에 보내 주세요.", "en", "ko"),
            ("Ship it the day after Monday.", "화요일에 배송해 주세요.", "en", "ko"),
            ("We meet two days after Friday.", "일요일에 만나요.", "en", "ko"),
            ("Deliver it before Thursday.", "수요일까지 배달해 주세요.", "en", "ko"),
            ("월요일 다음 날 보내 주세요.", "Please send it on Tuesday.", "ko", "en"),
            ("목요일 전날까지 보내 주세요.", "Please send it by Wednesday.", "ko", "en"),
            ("금요일 이틀 뒤에 만나요.", "See you on Sunday.", "ko", "en"),
            ("목요일 하루 전에 알려 주세요.", "Let me know on Wednesday.", "ko", "en"),
        ]
        for (src, tr, from, to) in cases {
            #expect(WeekdayGuard.repair(source: src, translation: tr, from: from, to: to) == tr, "\(src)")
        }
    }

    @Test func weekdayGuardRequiresDirectAnchor() {
        // Anchored English forms are eligible.
        #expect(WeekdayGuard.repair(source: "Hold them until Thursday.", translation: "수요일까지 보관하세요.", from: "en", to: "ko") == "목요일까지 보관하세요.")
        #expect(WeekdayGuard.repair(source: "Thursday works for me.", translation: "수요일이 좋아요.", from: "en", to: "ko") == "목요일이 좋아요.")
        // Weekday as a modifier ("Thursday's agenda") is not a direct date anchor here → untouched.
        #expect(WeekdayGuard.repair(source: "Review the old Thursday notes.", translation: "예전 수요일 메모를 검토하세요.", from: "en", to: "ko") == "예전 수요일 메모를 검토하세요.")
        // Korean: particle-anchored forms are eligible.
        #expect(WeekdayGuard.repair(source: "목요일에 보내 주세요.", translation: "Please send it on Wednesday.", from: "ko", to: "en") == "Please send it on Thursday.")
        #expect(WeekdayGuard.repair(source: "목요일부터 시작해요.", translation: "It starts on WEDNESDAY.", from: "ko", to: "en") == "It starts on THURSDAY.")
    }
}

@Suite("Model catalog")
struct ModelCatalogTests {
    @Test func pinnedSpecs() {
        let t = ModelCatalog.spec(.turbo).files[0], q = ModelCatalog.spec(.q5).files[0]
        #expect(t.path == "ggml-large-v3-turbo.bin" && t.size == 1_624_555_275)
        #expect(t.sha256 == "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69")
        #expect(q.path == "ggml-large-v3-turbo-q5_0.bin" && q.size == 574_041_195)
        #expect(q.sha256 == "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2")
        #expect(t.url.absoluteString.contains("/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/"))
        #expect(LocalModel.default == .turbo)
    }

    @Test func defaultDirectoryIsSharedMajuModels() {
        guard ProcessInfo.processInfo.environment["MAJU_MODELS_DIR"] == nil else { return }
        #expect(LocalModels.directory.path.hasSuffix("Library/Application Support/Maju/Models"))
        #expect(LocalModels.path(.turbo).lastPathComponent == "ggml-large-v3-turbo.bin")
        #expect(LocalModels.path(.cohereNano).lastPathComponent == "cohere-transcribe-2.0-nano-coreml-q8-574e8aa")
        #expect(LocalModels.path(.cohere2B).lastPathComponent == "cohere-transcribe-2.0-coreml-f16-7768a33")
    }

    @Test func streamingDigest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maju-digest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("x.bin")
        try Data("abc".utf8).write(to: f)
        #expect(try LocalModels.sha256(of: f) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
