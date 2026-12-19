import Foundation
import Testing
@testable import GeminiBridge

@Suite struct WireTests {
    @Test func officialModelIdentifiers() {
        #expect(GeminiModel.live == "gemini-4-live")
        #expect(GeminiModel.decision == "gemini-decision-1")
        #expect(GeminiEndpoint.defaultLive.absoluteString ==
                "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        #expect(GeminiEndpoint.defaultREST.absoluteString == "https://generativelanguage.googleapis.com/v1beta/decisions")
    }

    @Test func setupPayloadIsTheDocumentedShape() throws {
        let text = LiveWire.setup(systemInstruction: InterpreterPrompt.systemInstruction(direction: nil),
                                  resumptionHandle: nil, options: LiveSessionOptions())
        let root = json(text)
        #expect(root.keys.sorted() == ["setup"])
        let setup = try #require(root.dict("setup"))
        #expect(setup.string("model") == "models/gemini-4-live")
        #expect(setup.dict("generationConfig")?["responseModalities"] as? [String] == ["AUDIO"])
        #expect(setup.dict("inputAudioTranscription")?.isEmpty == true)
        #expect(setup.dict("outputAudioTranscription")?.isEmpty == true)
        #expect(setup.dict("sessionResumption")?.isEmpty == true) // enables sessionResumptionUpdate
        #expect(setup.dict("contextWindowCompression")?.dict("slidingWindow")?.isEmpty == true)
        #expect(setup.dict("realtimeInputConfig")?.string("activityHandling") == "NO_INTERRUPTION")
        let parts = setup.dict("systemInstruction")?["parts"] as? [[String: Any]]
        let instruction = try #require(parts?.first?["text"] as? String)
        #expect(instruction.contains("translate it into natural Korean"))
        #expect(instruction.contains("translate it into natural English"))
        #expect(instruction.contains("question"))
        #expect(instruction.contains("negation"))
        #expect(instruction.contains("number, count"))
        // Fields that would break or change the documented contract are absent.
        for absent in ["tools", "proactivity", "translationConfig", "speechConfig"] {
            #expect(setup[absent] == nil)
            #expect(setup.dict("generationConfig")?[absent] == nil)
        }
    }

    @Test func setupCarriesResumptionHandleAndTunables() throws {
        let options = LiveSessionOptions(activityHandling: nil, silenceDurationMs: 600, prefixPaddingMs: 120,
                                         slidingWindowCompression: false)
        let setup = try #require(json(LiveWire.setup(systemInstruction: "x", resumptionHandle: "handle-7", options: options)).dict("setup"))
        #expect(setup.dict("sessionResumption")?.string("handle") == "handle-7")
        #expect(setup["contextWindowCompression"] == nil)
        let detection = setup.dict("realtimeInputConfig")?.dict("automaticActivityDetection")
        #expect(detection?["silenceDurationMs"] as? Int == 600)
        #expect(detection?["prefixPaddingMs"] as? Int == 120)
        #expect(setup.dict("realtimeInputConfig")?["activityHandling"] == nil)
    }

    @Test func directionPromptsAreFixed() {
        let en = InterpreterPrompt.systemInstruction(direction: "en")
        let ko = InterpreterPrompt.systemInstruction(direction: "ko")
        #expect(en.contains("The speaker is speaking English. Translate everything you hear into natural Korean"))
        #expect(ko.contains("The speaker is speaking Korean (한국어). Translate everything you hear into natural English"))
        #expect(!en.contains("may switch"))
    }

    @Test func audioFrameIsLittleEndianPCMBase64() throws {
        var chunker = PCMChunker()
        let samples: [Float] = [0, 1, -1, 0.5, -0.5, 2, -3, .nan] + Array(repeating: 0, count: 1592)
        let chunks = chunker.append(samples)
        #expect(chunks.count == 1)
        let chunk = try #require(chunks.first)
        #expect(chunk.count == 3200) // 1600 samples × 2 bytes = 100 ms at 16 kHz
        let frame = json(LiveWire.audio(chunk))
        #expect(frame.keys.sorted() == ["realtimeInput"])
        let audio = try #require(frame.dict("realtimeInput")?.dict("audio"))
        #expect(audio.string("mimeType") == "audio/pcm;rate=16000")
        let encoded = try #require(audio.string("data"))
        let bytes = try #require(Data(base64Encoded: encoded))
        #expect(Array(bytes.prefix(16)) == [
            0x00, 0x00,       // 0
            0xFF, 0x7F,       // 1.0 → 32767
            0x01, 0x80,       // -1.0 → -32767
            0x00, 0x40,       // 0.5 → 16384 (rounded)
            0x00, 0xC0,       // -0.5 → -16384
            0xFF, 0x7F,       // clamped
            0x01, 0x80,       // clamped
            0x00, 0x00,       // NaN → 0
        ])
    }

    @Test func chunkerKeepsOrderAcrossPushes() {
        var chunker = PCMChunker()
        #expect(chunker.append(Array(repeating: 0.1, count: 1000)).isEmpty)
        let chunks = chunker.append(Array(repeating: 0.2, count: 2500))
        #expect(chunks.count == 2)
        #expect(chunker.flush()?.count == 300 * 2)
        #expect(chunker.flush() == nil)
        let first = chunks[0]
        #expect(Int16(bitPattern: UInt16(first[0]) | UInt16(first[1]) << 8) == PCMChunker.int16(0.1))
        let boundary = 999 * 2
        #expect(Int16(bitPattern: UInt16(first[boundary + 2]) | UInt16(first[boundary + 3]) << 8) == PCMChunker.int16(0.2))
    }

    @Test func controlMessages() throws {
        #expect(json(LiveWire.audioStreamEnd()).dict("realtimeInput")?["audioStreamEnd"] as? Bool == true)
        let update = try #require(json(LiveWire.contextUpdate(systemInstruction: "new rules")).dict("contextUpdate"))
        let parts = update.dict("systemInstruction")?["parts"] as? [[String: Any]]
        #expect(parts?.first?["text"] as? String == "new rules")
        #expect(update.keys.sorted() == ["systemInstruction"])
    }

    @Test func serverMessagesDecodeAndAudioIsNotKept() throws {
        let frame = LiveFrame.text("""
        {"serverContent":{"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AAAA"}}]},
         "inputTranscription":{"text":"Hi","languageCode":"en-US","startOffset":"1.250s","endOffset":"2s"},
         "interimInputTranscription":{"text":"Hi th"},
         "outputTranscription":{"text":"안녕"},"turnComplete":true,"interrupted":false},
         "usageMetadata":{"totalTokenCount":3}}
        """)
        let message = try #require(LiveWire.decode(frame))
        #expect(message.serverContent?.inputTranscription?.text == "Hi")
        #expect(message.serverContent?.inputTranscription?.languageCode == "en-US")
        #expect(LiveWire.seconds(message.serverContent?.inputTranscription?.startOffset) == 1.25)
        #expect(LiveWire.seconds(message.serverContent?.inputTranscription?.endOffset) == 2)
        #expect(message.serverContent?.outputTranscription?.text == "안녕")
        #expect(message.serverContent?.turnComplete == true)
        let binary = try #require(LiveWire.decode(.binary(Data("{\"setupComplete\":{}}".utf8))))
        #expect(binary.setupComplete != nil)
        let goAway = try #require(LiveWire.decode(.text("{\"goAway\":{\"timeLeft\":\"7s\"}}")))
        #expect(LiveWire.seconds(goAway.goAway?.timeLeft) == 7)
        #expect(LiveWire.decode(.text("not json")) == nil)
        #expect(LiveWire.seconds("abc") == nil)
        #expect(LiveWire.seconds("-1s") == nil)
    }

    @Test func languageNormalization() {
        #expect(LanguageCode.normalize("en-US") == "en")
        #expect(LanguageCode.normalize("KO") == "ko")
        #expect(LanguageCode.normalize("ko_KR") == "ko")
        #expect(LanguageCode.normalize("ja-JP") == "ja")
        #expect(LanguageCode.normalize("zh-Hans") == "zh")
        #expect(LanguageCode.normalize("nb-NO") == "no")
        #expect(LanguageCode.normalize("zz") == nil)
        #expect(LanguageCode.normalize(nil) == nil)
        #expect(LanguageCode.normalize("") == nil)
        #expect(LanguageCode.detect("안녕하세요 Maju") == "ko")
        #expect(LanguageCode.detect("Hello there") == "en")
        #expect(LanguageCode.detect("123 !") == nil)
        #expect(LanguageCode.detect("こんにちは世界", in: ("ja", "ko")) == "ja")
        #expect(LanguageCode.detect("Hola buenos días amigo", in: ("en", "es")) == "es")
    }

    @Test func multilingualPrompt() {
        let jaKo = InterpreterPrompt.systemInstruction(direction: nil, pair: ("ja", "ko"))
        #expect(jaKo.contains("Japanese (日本語)"))
        #expect(jaKo.contains("Korean (한국어)"))
        let fixedJa = InterpreterPrompt.systemInstruction(direction: "ja", pair: ("ja", "ko"))
        #expect(fixedJa.contains("speaking Japanese (日本語)"))
        #expect(fixedJa.contains("into natural Korean (한국어)"))
    }

    @Test func textMergeRules() {
        #expect(TextMerge.appendChunk("Hello", " there") == "Hello there")
        #expect(TextMerge.appendChunk("Hello", "Hello there") == "Hello there")
        #expect(TextMerge.appendChunk("Hello.", "How") == "Hello. How")
        #expect(TextMerge.appendChunk("no,", " no,") == "no, no,") // repetition is kept
        #expect(TextMerge.compose(base: "How are", fresh: "how are you?") == "how are you?")
        #expect(TextMerge.compose(base: "I want to go", fresh: "you? I want to go home") == "I want to go home")
        #expect(TextMerge.compose(base: "I want to go home", fresh: "want to") == "I want to go home")
        #expect(TextMerge.compose(base: "We need three", fresh: "three tickets") == "We need three tickets")
        #expect(TextMerge.compose(base: "Alpha", fresh: "Beta") == "Alpha Beta")
        #expect(TextMerge.provisionalTail("Hello there how", committed: "Hello there") == " how")
        #expect(TextMerge.provisionalTail("there", committed: "Hello there") == "")
        #expect(TextMerge.provisionalTail("how are", committed: "Hello") == "how are")
        #expect(TextMerge.isContained("are you", in: "How ARE you?"))
    }

    @Test func redactionAndErrorMapping() {
        #expect(Redactor.shortReason("bad \(dummyKey) here", key: dummyKey) == "bad ••• here")
        #expect(GeminiBridgeError.fromClose(code: 1008, reason: "API key not valid. Please pass a valid API key.", key: nil) == .authenticationFailed)
        #expect(GeminiBridgeError.fromClose(code: 1011, reason: "You exceeded your current quota", key: nil) == .quotaExceeded)
        #expect(GeminiBridgeError.fromClose(code: 1011, reason: "Internal error", key: nil).isRetryable)
        #expect(!GeminiBridgeError.fromClose(code: 1007, reason: "Request contains an invalid argument.", key: nil).isRetryable)
        #expect(GeminiBridgeError.fromHTTP(status: 403, code: nil) == .authenticationFailed)
        #expect(GeminiBridgeError.fromHTTP(status: 503, code: nil).isRetryable)
        let urlError = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "wss://x.test/?key=\(dummyKey)")!])
        #expect(!Redactor.describe(urlError).contains(dummyKey))
        let echoedClose = GeminiBridgeError.closed(code: 1007, reason: "rejected \(dummyKey) here").redacting(key: dummyKey)
        #expect(echoedClose == .closed(code: 1007, reason: "rejected ••• here"))
        #expect(echoedClose.errorDescription?.contains(dummyKey) == false)
    }
}
