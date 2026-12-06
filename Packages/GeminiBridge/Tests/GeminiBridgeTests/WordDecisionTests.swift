import Foundation
import Testing
@testable import GeminiBridge

/// Records requests and replies with a scripted response.
final class MockDecisionTransport: DecisionTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    var status = 200
    var body = Data()
    var delay: Duration = .zero

    var requests: [URLRequest] { lock.withLock { _requests } }

    init(status: Int = 200, answer: String? = nil, confidence: Double = 0.9, probabilities: [String: Double]? = nil) {
        self.status = status
        if let answer {
            var object: [String: Any] = ["type": "choice", "choice": answer, "confidence": confidence]
            if let probabilities { object["probabilities"] = probabilities }
            body = try! JSONSerialization.data(withJSONObject: ["answers": ["word": object],
                                                                "usage": ["total_input_tokens": 50, "total_output_tokens": 0, "total_tokens": 50]])
        }
    }

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        if delay > .zero { try await Task.sleep(for: delay) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (body, response)
    }
}

@Suite struct WordDecisionTests {
    let context = "So we deployed the new build to Cooper Netties yesterday and the cluster is healthy now."

    @Test func noCallWithoutUsableCandidates() async throws {
        let transport = MockDecisionTransport(answer: "use_01")
        for replacements in [[], [""], ["  "], ["Cooper Netties"], ["x\u{0007}y"]] {
            let result = try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties",
                                                       replacements: replacements, options: WordDecisionOptions(), transport: transport)
            #expect(result == nil)
        }
        #expect(try await WordDecision.choose(key: dummyKey, context: context, original: " ", replacements: ["Kubernetes"],
                                              options: WordDecisionOptions(), transport: transport) == nil)
        #expect(transport.requests.isEmpty)
    }

    @Test func outgoingRequestIsTheDocumentedDecisionsPayload() async throws {
        let transport = MockDecisionTransport(answer: "use_01", confidence: 0.93)
        let result = try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties",
                                                   replacements: ["Kubernetes", "Kubernetes", " Cooper Nettis "],
                                                   options: WordDecisionOptions(), transport: transport)
        #expect(result == "Kubernetes")
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/v1beta/decisions")
        #expect(request.url?.query == nil)
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == dummyKey)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.timeoutInterval == 2.5)
        let body = json(try #require(request.httpBody))
        #expect(body.keys.sorted() == ["input", "model", "questions"])
        #expect(body.string("model") == "gemini-decision-1")
        let questions = try #require(body.dict("questions"))
        #expect(questions.keys.sorted() == ["word"])
        let question = try #require(questions.dict("word"))
        #expect(question.keys.sorted() == ["criteria", "instructions", "type"])
        #expect(question.string("type") == "choice")
        #expect(question.string("instructions")?.contains("keep_original") == true)
        let criteria = try #require(question["criteria"] as? [String: String])
        #expect(criteria.keys.sorted() == ["keep_original", "use_01", "use_02"]) // deduplicated, trimmed
        #expect(criteria["keep_original"]?.contains("Cooper Netties") == true)
        #expect(criteria["use_01"]?.contains("Kubernetes") == true)
        #expect(criteria["use_02"]?.contains("Cooper Nettis") == true)
        let input = try #require(body.string("input"))
        #expect(input.contains("⟦Cooper Netties⟧"))
        #expect(!String(decoding: try #require(request.httpBody), as: UTF8.self).contains(dummyKey))
    }

    @Test func inputIsBoundedToRelevantText() throws {
        let long = String(repeating: "alpha beta gamma delta ", count: 200) + "the Cooper Netties cluster " + String(repeating: "omega psi chi ", count: 200)
        let prepared = try #require(WordDecision.prepare(context: long, original: "Cooper Netties", replacements: ["Kubernetes"],
                                                         options: WordDecisionOptions(contextLimit: 120)))
        let excerptLine = prepared.input.split(separator: "\n")[1]
        #expect(excerptLine.count <= 120 + 4)
        #expect(excerptLine.contains("⟦Cooper Netties⟧"))
        #expect(excerptLine.hasPrefix("…"))
        #expect(excerptLine.hasSuffix("…"))
        // Without an occurrence, only the most recent bounded tail is sent.
        let tailOnly = try #require(WordDecision.prepare(context: long, original: "Zed", replacements: ["Zeta"],
                                                         options: WordDecisionOptions(contextLimit: 60)))
        #expect(tailOnly.input.split(separator: "\n")[1].count <= 60 + 8)
    }

    @Test func candidatesAreCapped() throws {
        let many = (1...30).map { "term\($0)" }
        let prepared = try #require(WordDecision.prepare(context: "a b c", original: "b", replacements: many,
                                                         options: WordDecisionOptions(maxCandidates: 8)))
        #expect(prepared.candidates.count == 8)
        #expect(prepared.criteria.count == 9)
        #expect(prepared.candidates["use_08"] == "term8")
    }

    @Test func thresholdAndAbstention() async throws {
        let low = MockDecisionTransport(answer: "use_01", confidence: 0.6)
        #expect(try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                              options: WordDecisionOptions(), transport: low) == nil)
        let keep = MockDecisionTransport(answer: "keep_original", confidence: 0.99)
        #expect(try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                              options: WordDecisionOptions(), transport: keep) == nil)
        let unknown = MockDecisionTransport(answer: "use_09", confidence: 0.99)
        #expect(try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                              options: WordDecisionOptions(), transport: unknown) == nil)
        let viaProbabilities = MockDecisionTransport()
        viaProbabilities.body = Data(#"{"answers":{"word":{"type":"choice","choice":"use_01","probabilities":{"keep_original":0.1,"use_01":0.9}}}}"#.utf8)
        #expect(try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                              options: WordDecisionOptions(), transport: viaProbabilities) == "Kubernetes")
        let custom = MockDecisionTransport(answer: "use_01", confidence: 0.6)
        #expect(try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                              options: WordDecisionOptions(threshold: 0.5), transport: custom) == "Kubernetes")
    }

    @Test func timeoutIsBounded() async throws {
        let slow = MockDecisionTransport(answer: "use_01")
        slow.delay = .seconds(5)
        let clock = ContinuousClock()
        let began = clock.now
        await #expect(throws: GeminiBridgeError.timedOut) {
            try await WordDecision.choose(key: dummyKey, context: "x Cooper Netties", original: "Cooper Netties", replacements: ["Kubernetes"],
                                          options: WordDecisionOptions(timeout: 0.2), transport: slow)
        }
        #expect(clock.now - began < .seconds(1))
    }

    @Test func httpErrorsAreTypedWithoutServerMessage() async throws {
        let blocked = MockDecisionTransport(status: 400)
        blocked.body = Data(#"{"error":{"code":"safety","message":"Cooper Netties was blocked"}}"#.utf8)
        await #expect(throws: GeminiBridgeError.invalidRequest(code: "safety")) {
            try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                          options: WordDecisionOptions(), transport: blocked)
        }
        let quota = MockDecisionTransport(status: 429)
        quota.body = Data(#"{"error":{"code":429,"status":"RESOURCE_EXHAUSTED","message":"quota"}}"#.utf8)
        await #expect(throws: GeminiBridgeError.quotaExceeded) {
            try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                          options: WordDecisionOptions(), transport: quota)
        }
        let denied = MockDecisionTransport(status: 403)
        await #expect(throws: GeminiBridgeError.authenticationFailed) {
            try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                          options: WordDecisionOptions(), transport: denied)
        }
        let garbage = MockDecisionTransport(status: 200)
        garbage.body = Data("<html>".utf8)
        await #expect(throws: GeminiBridgeError.invalidResponse) {
            try await WordDecision.choose(key: dummyKey, context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                          options: WordDecisionOptions(), transport: garbage)
        }
        await #expect(throws: GeminiBridgeError.missingKey) {
            try await WordDecision.choose(key: "", context: context, original: "Cooper Netties", replacements: ["Kubernetes"],
                                          options: WordDecisionOptions(), transport: garbage)
        }
        #expect(WordDecision.errorCode(in: Data(#"{"error":{"code":"safety","message":"secret words"}}"#.utf8)) == "safety")
    }

    @Test func koreanTermsAreValidOptionDescriptions() async throws {
        let transport = MockDecisionTransport(answer: "use_01", confidence: 0.8)
        let result = try await WordDecision.choose(key: dummyKey, context: "오늘 쿠버네티즈 클러스터를 점검했어요", original: "쿠버네티즈",
                                                   replacements: ["쿠버네티스"], options: WordDecisionOptions(), transport: transport)
        #expect(result == "쿠버네티스")
        let body = json(try #require(transport.requests.first?.httpBody))
        #expect(body.string("input")?.contains("⟦쿠버네티즈⟧") == true)
    }
}
