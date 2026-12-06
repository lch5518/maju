import Foundation

/// Sends one Decisions API request. Inject a custom transport to test the production encoder.
public protocol DecisionTransport: Sendable {
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Production transport (ephemeral `URLSession`, no cache, no cookies).
public struct URLSessionDecisionTransport: DecisionTransport {
    public static let shared = URLSessionDecisionTransport()
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    public func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw GeminiBridgeError.cancelled
        } catch let error as URLError where error.code == .timedOut {
            throw GeminiBridgeError.timedOut
        } catch let error as URLError where error.code == .cancelled {
            throw GeminiBridgeError.cancelled
        } catch {
            throw GeminiBridgeError.connectionFailed(Redactor.describe(error))
        }
        guard let http = response as? HTTPURLResponse else { throw GeminiBridgeError.invalidResponse }
        return (data, http)
    }
}

/// Tunables for `WordDecision`.
public struct WordDecisionOptions: Sendable, Equatable {
    /// Minimum `confidence` for adopting a replacement; below it the original is kept (nil).
    public var threshold: Double
    /// Upper bound for the whole request, including connection setup.
    public var timeout: TimeInterval
    /// Maximum characters of context sent around the questioned word.
    public var contextLimit: Int
    /// Maximum number of replacement candidates sent (the first ones are kept).
    public var maxCandidates: Int
    /// Candidates or originals longer than this are not sent.
    public var maxTermLength: Int

    public init(threshold: Double = 0.75, timeout: TimeInterval = 2.5, contextLimit: Int = 240,
                maxCandidates: Int = 8, maxTermLength: Int = 64) {
        self.threshold = threshold
        self.timeout = timeout
        self.contextLimit = contextLimit
        self.maxCandidates = maxCandidates
        self.maxTermLength = maxTermLength
    }
}

/// Decides with Gemini Decision 1 whether a dictionary replacement should replace a recognized word.
public enum WordDecision {
    static let questionKey = "word"
    static let keepOption = "keep_original"

    /// Returns the adopted canonical replacement (exactly as passed in `replacements`), or nil to keep the
    /// original. No request is made when there is no usable candidate. Throws on transport, HTTP, or
    /// timeout failure (`GeminiBridgeError`).
    public static func choose(key: String, context: String, original: String, replacements: [String]) async throws -> String? {
        try await choose(key: key, context: context, original: original, replacements: replacements,
                         options: WordDecisionOptions(), transport: URLSessionDecisionTransport.shared)
    }

    /// Same as `choose(key:context:original:replacements:)` with explicit options and transport.
    public static func choose(key: String, context: String, original: String, replacements: [String],
                              options: WordDecisionOptions,
                              transport: any DecisionTransport = URLSessionDecisionTransport.shared) async throws -> String? {
        guard let prepared = prepare(context: context, original: original, replacements: replacements, options: options) else {
            return nil
        }
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw GeminiBridgeError.missingKey }
        let request = try makeRequest(key: trimmedKey, prepared: prepared, timeout: options.timeout)
        let (data, response) = try await withTimeout(options.timeout) {
            try await transport.perform(request)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw GeminiBridgeError.fromHTTP(status: response.statusCode, code: errorCode(in: data))
        }
        return try interpret(data, prepared: prepared, threshold: options.threshold)
    }

    // MARK: Request

    struct Prepared: Equatable {
        let input: String
        let instructions: String
        /// Option ID → description, as sent in `criteria`.
        let criteria: [String: String]
        /// Option ID → canonical replacement.
        let candidates: [String: String]
    }

    /// Builds the bounded question, or nil when no call should be made.
    static func prepare(context: String, original: String, replacements: [String], options: WordDecisionOptions) -> Prepared? {
        let original = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, original.count <= options.maxTermLength else { return nil }
        var seen = Set<String>()
        var unique: [String] = []
        for replacement in replacements {
            let candidate = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.isEmpty, candidate != original, candidate.count <= options.maxTermLength,
                  !candidate.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  seen.insert(candidate).inserted else { continue }
            unique.append(candidate)
            if unique.count == max(1, min(options.maxCandidates, 99)) { break }
        }
        guard !unique.isEmpty else { return nil }

        var criteria = [keepOption: "Keep \(quoted(original)) unchanged; the transcript already has the intended word."]
        var candidates: [String: String] = [:]
        for (offset, candidate) in unique.enumerated() {
            let id = String(format: "use_%02d", offset + 1)
            criteria[id] = "Replace \(quoted(original)) with \(quoted(candidate))."
            candidates[id] = candidate
        }
        let excerpt = window(context: context, around: original, limit: options.contextLimit)
        let input = """
        Live speech-recognition transcript excerpt (the questioned span is marked with ⟦ ⟧):
        \(excerpt)

        Questioned span: \(quoted(original))
        """
        let instructions = """
        The transcript comes from automatic speech recognition and the marked span may be misheard. \
        Using only this excerpt, choose the wording the speaker most likely said. \
        Choose keep_original unless a replacement clearly fits the excerpt better.
        """
        return Prepared(input: input, instructions: instructions, criteria: criteria, candidates: candidates)
    }

    /// Bounded, relevant excerpt: a window around the first occurrence of `original` (case-insensitive),
    /// cut at word boundaries, with the occurrence marked. Without an occurrence, the latest text is used.
    static func window(context: String, around original: String, limit: Int) -> String {
        let text = TextMerge.display(context)
        let limit = max(limit, original.count + 8)
        guard let range = text.range(of: original, options: [.caseInsensitive, .diacriticInsensitive]) else {
            let tail = text.count > limit ? "…" + trimLeadingPartialWord(String(text.suffix(limit))) : text
            return tail.isEmpty ? "⟦\(original)⟧" : tail + " ⟦\(original)⟧"
        }
        let budget = limit - original.count
        let before = String(text[..<range.lowerBound])
        let after = String(text[range.upperBound...])
        var head = String(before.suffix(budget / 2))
        var tail = String(after.prefix(budget - head.count))
        if tail.count < budget - head.count { head = String(before.suffix(budget - tail.count)) }
        if head.count < budget - tail.count { tail = String(after.prefix(budget - head.count)) }
        if head.count < before.count { head = "…" + trimLeadingPartialWord(head) }
        if tail.count < after.count { tail = trimTrailingPartialWord(tail) + "…" }
        return head + "⟦" + String(text[range]) + "⟧" + tail
    }

    private static func trimLeadingPartialWord(_ text: String) -> String {
        guard let space = text.firstIndex(where: { $0.isWhitespace }) else { return text }
        return String(text[text.index(after: space)...])
    }

    private static func trimTrailingPartialWord(_ text: String) -> String {
        guard let space = text.lastIndex(where: { $0.isWhitespace }) else { return text }
        return String(text[..<space])
    }

    private static func quoted(_ text: String) -> String { "\u{201C}\(text)\u{201D}" }

    struct Body: Encodable {
        struct Question: Encodable {
            let type: String
            let instructions: String
            let criteria: [String: String]
        }
        let model: String
        let input: String
        let questions: [String: Question]
    }

    static func makeRequest(key: String, prepared: Prepared, timeout: TimeInterval) throws -> URLRequest {
        let endpoint = GeminiEndpoint.rest
        guard let scheme = endpoint.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw GeminiBridgeError.invalidEndpoint
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: max(0.1, timeout))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let body = Body(model: GeminiModel.decision, input: prepared.input, questions: [
            questionKey: .init(type: "choice", instructions: prepared.instructions, criteria: prepared.criteria),
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        request.httpBody = try encoder.encode(body)
        return request
    }

    // MARK: Response

    struct Response: Decodable {
        struct Answer: Decodable {
            let type: String?
            let choice: String?
            let confidence: Double?
            let probabilities: [String: Double]?
        }
        let answers: [String: Answer]
    }

    static func interpret(_ data: Data, prepared: Prepared, threshold: Double) throws -> String? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              let answer = response.answers[questionKey] else {
            throw GeminiBridgeError.invalidResponse
        }
        guard let choice = answer.choice, let candidate = prepared.candidates[choice] else { return nil }
        guard let confidence = answer.confidence ?? answer.probabilities?[choice], confidence.isFinite,
              confidence >= threshold else { return nil }
        return candidate
    }

    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable {
            let code: LiveWire.FlexibleCode?
            let status: String?
        }
        let error: Detail?
    }

    /// Documented error code (`safety`, `prohibited_content`, …) or google.rpc status; never the message.
    static func errorCode(in data: Data) -> String? {
        guard let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data), let error = envelope.error else { return nil }
        let raw = error.status ?? error.code?.value
        guard let raw else { return nil }
        let safe = raw.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return safe.isEmpty ? nil : String(safe.prefix(40))
    }
}
