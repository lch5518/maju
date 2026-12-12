import Foundation
import Testing
@testable import GeminiBridge

@Suite struct LiveInterpreterTests {
    private func started(_ server: MockLiveServer, language: String? = nil,
                         configuration: LiveConfiguration = fastConfiguration()) async throws -> (LiveInterpreter, Recorder, MockConnection) {
        let interpreter = LiveInterpreter(transport: server, configuration: configuration)
        let recorder = Recorder()
        try await interpreter.start(key: dummyKey, language: language, onUpdate: recorder.onUpdate, onStatusChange: recorder.onStatus)
        let connection = try #require(await server.connection(0))
        return (interpreter, recorder, connection)
    }

    @Test func startSendsSetupFirstWithHeaderKeyAndStreamsAudioInOrder() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, connection) = try await started(server)
        let request = try #require(server.requests.first)
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == dummyKey)
        #expect(request.url?.query?.contains("key") != true)
        #expect(request.url?.absoluteString.contains(dummyKey) == false)
        #expect(request.url?.path.hasSuffix("/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent") == true)
        #expect(connection.setup?.string("model") == "models/gemini-4-live")
        #expect(recorder.statuses.first == .connecting)
        #expect(recorder.statuses.last == .live(direction: nil))

        for k in 1...12 { await interpreter.push(taggedChunk(k)) }
        #expect(await eventually { connection.audioFrames.count == 12 })
        #expect(connection.audioFrames.map(chunkTag) == Array(1...12))
        #expect(connection.audioFrames.allSatisfy { $0.count == 1600 })
        // Setup is the first frame; nothing but audio after it so far.
        #expect(json(connection.sent[0]).keys.sorted() == ["setup"])
        await interpreter.stop()
    }

    @Test func oddSizedPushesAreRechunkedTo100ms() async throws {
        let server = MockLiveServer()
        let (interpreter, _, connection) = try await started(server)
        for _ in 0..<7 { await interpreter.push(Array(repeating: 0.25, count: 700)) } // 4900 samples
        #expect(await eventually { connection.audioFrames.count == 3 })
        await interpreter.stop()
        // stop flushes the 100-sample tail, then ends the stream.
        #expect(connection.audioFrames.last?.count == 100)
        #expect(connection.sent.contains { json($0).dict("realtimeInput")?["audioStreamEnd"] as? Bool == true })
    }

    @Test func transcriptionsBecomeRowsAndReturnedAudioIsDropped() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, connection) = try await started(server, language: "en")
        connection.serverSends(serverInterim("Do you have two"))
        connection.serverSends("""
        {"serverContent":{"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"\(Data(count: 48_000).base64EncodedString())"}}]},
        "outputTranscription":{"text":"방이 두 개"}}}
        """)
        connection.serverSends(serverInput("Do you have two rooms?"))
        connection.serverSendsBinary(serverOutput(" 있나요?"))
        connection.serverSends(serverTurnComplete)
        #expect(await eventually { recorder.rows.first?.isFinal == true })
        let row = try #require(recorder.rows.first)
        #expect(recorder.rows.count == 1)
        #expect(row.source == "Do you have two rooms?")
        #expect(row.translation == "방이 두 개 있나요?")
        #expect(row.language == "en")
        #expect(recorder.updates.allSatisfy { !$0.translation.contains("AAAA") })
        await interpreter.stop()
    }

    @Test func reconnectResumesWithHandleResendsBoundedBacklogAndKeepsRowIdentity() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, first) = try await started(server)
        #expect(await eventually { await interpreter.hasResumptionHandle })
        for k in 1...10 { await interpreter.push(taggedChunk(k)) }
        #expect(await eventually { first.audioFrames.count == 10 })
        first.serverSends(serverInput("Hello there."))
        first.serverSends(serverOutput("안녕하세요."))
        first.serverSends(serverTurnComplete)
        #expect(await eventually { recorder.rows.first?.isFinal == true })
        for k in 11...15 { await interpreter.push(taggedChunk(k)) }
        #expect(await eventually { first.audioFrames.count == 15 })
        first.serverSends(serverInterim("How are"))
        #expect(await eventually { recorder.rows.count == 2 })
        let openID = recorder.rows[1].id

        first.serverCloses(code: 1011, reason: "Internal error encountered.")
        let second = try #require(await server.connectionAfterSetup(1))
        #expect(second.setup?.dict("sessionResumption")?.string("handle") == "h-1")
        #expect(second.setup?.string("model") == "models/gemini-4-live")
        #expect(await eventually { recorder.hasStatus { $0 == .resumed(direction: nil, sessionKept: true) } })
        #expect(recorder.hasStatus { if case .reconnecting(1, 3, _) = $0 { return true } else { return false } })
        // Audio from before the open row is re-sent (bounded by the backlog), then live audio continues.
        #expect(await eventually { !second.audioFrames.isEmpty })
        let resent = second.audioFrames.map(chunkTag)
        #expect(resent.first ?? 99 <= 11)
        #expect(resent == Array((resent.first ?? 1)...15))
        await interpreter.push(taggedChunk(16))
        #expect(await eventually { second.audioFrames.last.map(chunkTag) == 16 })

        // Replay of the finished sentence is dropped; the open row keeps its id.
        second.serverSends(serverInput("Hello there."))
        second.serverSends(serverInput("How are you?"))
        second.serverSends(serverOutput("잘 지내세요?"))
        second.serverSends(serverTurnComplete)
        #expect(await eventually { recorder.rows.count == 2 && recorder.rows[1].isFinal })
        #expect(recorder.rows[1].id == openID)
        #expect(recorder.rows[1].source == "How are you?")
        #expect(recorder.rows[1].translation == "잘 지내세요?")
        await interpreter.stop()
    }

    @Test func backlogIsBoundedWhileDisconnected() async throws {
        var configuration = fastConfiguration()
        configuration.maxBacklogSeconds = 1
        let server = MockLiveServer()
        let (interpreter, recorder, first) = try await started(server, configuration: configuration)
        server.pauseConnects()
        first.serverCloses(code: 1001, reason: nil)
        #expect(await eventually { server.connectAttempts == 2 })
        for k in 1...30 { await interpreter.push(taggedChunk(k)) } // 3 s while offline
        server.resumeConnects()
        let second = try #require(await server.connection(1))
        #expect(await eventually { second.audioFrames.count == 10 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(second.audioFrames.map(chunkTag) == Array(21...30))
        #expect(recorder.hasStatus { if case .audioDropped(let s) = $0 { return s >= 1.9 } else { return false } })
        await interpreter.stop()
    }

    @Test func staleGenerationFramesAreIgnoredAfterHandover() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, first) = try await started(server)
        #expect(await eventually { await interpreter.hasResumptionHandle })
        first.serverSends("{\"goAway\":{\"timeLeft\":\"9s\"}}")
        let second = try #require(await server.connectionAfterSetup(1))
        #expect(await eventually { first.closedByClient })
        #expect(second.setup?.dict("sessionResumption")?.string("handle") == "h-1")
        #expect(recorder.hasStatus { $0 == .handover })
        #expect(await eventually { recorder.hasStatus { $0 == .resumed(direction: nil, sessionKept: true) } })
        // A frame from the old connection must not create rows.
        first.serverSends(serverInput("ghost"))
        second.serverSends(serverInput("real"))
        #expect(await eventually { recorder.rows.count == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(recorder.rows.map(\.source) == ["real"])
        await interpreter.stop()
    }

    @Test func goAwayWaitsForStreamingTranslation() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, first) = try await started(server)
        first.serverSends(serverInput("Please wait"))
        first.serverSends(serverOutput("잠시만"))
        first.serverSends("{\"goAway\":{\"timeLeft\":\"10s\"}}")
        try? await Task.sleep(for: .milliseconds(80))
        #expect(server.connections.count == 1)
        first.serverSends(serverOutput(" 기다려 주세요"))
        first.serverSends(serverTurnComplete)
        #expect(await eventually { server.connections.count == 2 })
        #expect(await eventually { recorder.rows.first?.isFinal == true })
        #expect(recorder.rows.first?.translation == "잠시만 기다려 주세요")
        await interpreter.stop()
    }

    @Test func directionChangeMidSessionSendsContextUpdate() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, connection) = try await started(server, language: "en")
        let setupText = (connection.setup?.dict("systemInstruction")?["parts"] as? [[String: Any]])?.first?["text"] as? String
        #expect(setupText?.contains("The speaker is speaking English") == true)
        await interpreter.setLanguage("ko")
        #expect(await eventually { connection.contextUpdates.count == 1 })
        let text = (connection.contextUpdates[0].dict("systemInstruction")?["parts"] as? [[String: Any]])?.first?["text"] as? String
        #expect(text?.contains("The speaker is speaking Korean") == true)
        #expect(recorder.statuses.contains(.directionChanged("ko")))
        connection.serverSends(serverInput("감사합니다"))
        connection.serverSends(serverOutput("Thank you."))
        connection.serverSends(serverTurnComplete)
        #expect(await eventually { recorder.rows.first?.isFinal == true })
        #expect(recorder.rows.first?.language == "ko")
        await interpreter.setLanguage("ko") // unchanged: nothing sent
        await interpreter.setLanguage(nil)
        #expect(await eventually { connection.contextUpdates.count == 2 })
        await interpreter.stop()
    }

    @Test func directionChangeByReconnectSendsNewSetup() async throws {
        var configuration = fastConfiguration()
        configuration.directionChange = .reconnect
        let server = MockLiveServer()
        let (interpreter, _, _) = try await started(server, language: "ko", configuration: configuration)
        #expect(await eventually { await interpreter.hasResumptionHandle })
        await interpreter.setLanguage("en")
        let second = try #require(await server.connectionAfterSetup(1))
        let text = (second.setup?.dict("systemInstruction")?["parts"] as? [[String: Any]])?.first?["text"] as? String
        #expect(text?.contains("The speaker is speaking English") == true)
        #expect(second.setup?.dict("sessionResumption")?.string("handle") == "h-1")
        await interpreter.stop()
    }

    @Test func rejectedContextUpdateFallsBackToReconnectWithNewSetup() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, first) = try await started(server, language: "en")
        #expect(await eventually { await interpreter.hasResumptionHandle })
        await interpreter.setLanguage("ko")
        #expect(await eventually { first.contextUpdates.count == 1 })
        first.serverCloses(code: 1007, reason: "Invalid JSON payload received. Unknown name \"contextUpdate\"")
        let second = try #require(await server.connectionAfterSetup(1))
        let text = (second.setup?.dict("systemInstruction")?["parts"] as? [[String: Any]])?.first?["text"] as? String
        #expect(text?.contains("The speaker is speaking Korean") == true)
        #expect(await eventually { recorder.hasStatus { $0 == .resumed(direction: "ko", sessionKept: true) } })
        // Later direction changes go straight to a reconnect.
        await interpreter.setLanguage("en")
        _ = try #require(await server.connectionAfterSetup(2))
        #expect(second.contextUpdates.isEmpty)
        #expect(!recorder.hasStatus { if case .failed = $0 { return true } else { return false } })
        await interpreter.stop()
    }

    @Test func rejectedKeyFailsWithoutRetryOrLeakingTheKey() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, first) = try await started(server)
        first.serverCloses(code: 1008, reason: "API key not valid. Please pass a valid API key. \(dummyKey)")
        #expect(await eventually { recorder.statuses.last.map { if case .failed = $0 { return true } else { return false } } == true })
        try? await Task.sleep(for: .milliseconds(80))
        #expect(server.connectAttempts == 1)
        #expect(recorder.statusTexts.last == "연결 실패: API 키가 거부되었습니다.")
        #expect(recorder.statusTexts.allSatisfy { !$0.contains(dummyKey) })
        // A failed interpreter can be started again.
        try await interpreter.start(key: dummyKey, language: nil, onUpdate: { _ in }, onStatus: { _ in })
        #expect(server.connectAttempts == 2)
        await interpreter.stop()
    }

    @Test func handshakeRejectionThrowsTypedError() async throws {
        let server = MockLiveServer()
        server.failNextConnects([.authenticationFailed])
        let interpreter = LiveInterpreter(transport: server, configuration: fastConfiguration())
        let recorder = Recorder()
        await #expect(throws: GeminiBridgeError.authenticationFailed) {
            try await interpreter.start(key: dummyKey, language: nil, onUpdate: recorder.onUpdate, onStatus: recorder.onStatusText)
        }
        #expect(server.connectAttempts == 1)
        #expect(recorder.statusTexts == ["Gemini 4 Live 연결 중…", "연결 실패: API 키가 거부되었습니다."])
    }

    @Test func transientInitialFailureIsRetriedOnce() async throws {
        let server = MockLiveServer()
        server.failNextConnects([.connectionFailed("x")])
        let (interpreter, _, _) = try await started(server)
        #expect(server.connectAttempts == 2)
        await interpreter.stop()
    }

    @Test func missingKeyMakesNoConnection() async throws {
        let server = MockLiveServer()
        let interpreter = LiveInterpreter(transport: server)
        await #expect(throws: GeminiBridgeError.missingKey) {
            try await interpreter.start(key: "  ", language: "en", onUpdate: { _ in }, onStatus: { _ in })
        }
        #expect(server.connectAttempts == 0)
    }

    @Test func setupWithoutReplyTimesOut() async throws {
        var configuration = fastConfiguration()
        configuration.setupTimeout = 0.1
        let server = MockLiveServer()
        server.autoSetupComplete = false
        let interpreter = LiveInterpreter(transport: server, configuration: configuration)
        let clock = ContinuousClock()
        let began = clock.now
        await #expect(throws: GeminiBridgeError.setupTimedOut) {
            try await interpreter.start(key: dummyKey, language: nil, onUpdate: { _ in }, onStatus: { _ in })
        }
        #expect(clock.now - began < .seconds(2))
        #expect(server.connections.allSatisfy { $0.closedByClient })
    }

    @Test func reconnectGivesUpVisiblyAfterBoundedAttempts() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, first) = try await started(server)
        first.serverSends(serverInput("Unfinished"))
        #expect(await eventually { recorder.rows.count == 1 })
        server.failNextConnects([.connectionFailed("a"), .connectionFailed("b"), .connectionFailed("c")])
        first.serverCloses(code: 1006, reason: nil)
        #expect(await eventually { recorder.statuses.last.map { if case .failed = $0 { return true } else { return false } } == true })
        #expect(recorder.statusTexts.last == "연결 실패: 재연결 시도가 모두 실패했습니다.")
        #expect(server.connectAttempts == 4)
        #expect(recorder.rows.first?.isFinal == true) // open row is closed, not lost
        await interpreter.push(taggedChunk(1)) // ignored after failure
        await interpreter.stop()
    }

    @Test func stopWaitsBoundedForPendingTranslationAndThenSilencesCallbacks() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, connection) = try await started(server)
        connection.serverSends(serverInput("Last sentence"))
        #expect(await eventually { recorder.rows.count == 1 })
        let stopTask = Task { await interpreter.stop() }
        try? await Task.sleep(for: .milliseconds(60))
        connection.serverSends(serverOutput("마지막 문장"))
        connection.serverSends(serverTurnComplete)
        await stopTask.value
        #expect(recorder.rows.first?.translation == "마지막 문장")
        #expect(recorder.rows.first?.isFinal == true)
        #expect(recorder.statuses.last == .stopped)
        let count = recorder.updates.count
        connection.serverSends(serverInput("after stop"))
        await interpreter.push(taggedChunk(1))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(recorder.updates.count == count)
        // Teardown closes the socket on its own task; wait for it instead of reading it immediately.
        #expect(await eventually { connection.closedByClient })
    }

    @Test func stopIsBoundedWhenServerNeverAnswers() async throws {
        var configuration = fastConfiguration()
        configuration.stopGrace = 0.15
        let server = MockLiveServer()
        let (interpreter, recorder, connection) = try await started(server, configuration: configuration)
        connection.serverSends(serverInput("No answer"))
        #expect(await eventually { recorder.rows.count == 1 })
        let clock = ContinuousClock()
        let began = clock.now
        await interpreter.stop()
        #expect(clock.now - began < .seconds(1))
        #expect(recorder.rows.first?.isFinal == true)
    }

    @Test func stopIsBoundedWhenTheSocketStalls() async throws {
        var configuration = fastConfiguration()
        configuration.stopGrace = 0.2
        let server = MockLiveServer()
        let (interpreter, recorder, connection) = try await started(server, configuration: configuration)
        connection.serverSends(serverInput("Stalled"))
        #expect(await eventually { recorder.rows.count == 1 })
        connection.stallSends()
        for k in 1...5 { await interpreter.push(taggedChunk(k)) } // the pump blocks on the first send
        await interpreter.push(Array(repeating: 0.1, count: 400))  // a partial tail for stop to flush
        let clock = ContinuousClock()
        let began = clock.now
        await interpreter.stop()
        #expect(clock.now - began < .milliseconds(800))
        #expect(await eventually { connection.closedByClient })
        #expect(recorder.statuses.last == .stopped)
        #expect(recorder.rows.first?.isFinal == true)
        let count = recorder.updates.count
        connection.serverSends(serverOutput("late"))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(recorder.updates.count == count)
        // Nothing after setup was written while stalled, and no frame was sent twice.
        #expect(connection.sent.count == 1)
    }

    @Test func nothingSentOrReportedContainsTheKey() async throws {
        let server = MockLiveServer()
        let (interpreter, recorder, connection) = try await started(server)
        for k in 1...3 { await interpreter.push(taggedChunk(k)) }
        connection.serverSends(serverInput("hello"))
        connection.serverSends(serverOutput("안녕"))
        connection.serverSends(serverTurnComplete)
        #expect(await eventually { recorder.rows.first?.isFinal == true })
        await interpreter.stop()
        #expect(connection.sent.allSatisfy { !$0.contains(dummyKey) })
        #expect(recorder.statusTexts.allSatisfy { !$0.contains(dummyKey) })
        #expect(recorder.updates.allSatisfy { !$0.source.contains(dummyKey) && !$0.translation.contains(dummyKey) })
        #expect(server.requests.allSatisfy { $0.url?.absoluteString.contains(dummyKey) == false })
    }

    @Test func startRedactsEchoedKeyFromThrownError() async {
        let server = MockLiveServer()
        server.failNextConnects([.closed(code: 1007, reason: "invalid token \(dummyKey) rejected")])
        let interpreter = LiveInterpreter(transport: server, configuration: fastConfiguration())
        let recorder = Recorder()
        do {
            try await interpreter.start(key: dummyKey, language: nil, onUpdate: recorder.onUpdate, onStatusChange: recorder.onStatus)
            Issue.record("expected start to throw")
        } catch let error as GeminiBridgeError {
            #expect(error == .closed(code: 1007, reason: "invalid token ••• rejected"))
            #expect(error.errorDescription?.contains(dummyKey) == false)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
        #expect(recorder.statusTexts.allSatisfy { !$0.contains(dummyKey) })
    }

    @Test func publicDefaultInitAndStringStatusOverloadCompile() async {
        let interpreter = LiveInterpreter()
        await interpreter.push([0, 0]) // ignored while idle
        await interpreter.setLanguage("ko")
        await interpreter.stop()
    }
}
