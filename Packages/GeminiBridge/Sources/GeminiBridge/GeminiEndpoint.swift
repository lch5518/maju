import Foundation
import os

/// Official model identifiers used by GeminiBridge. These are sent verbatim on the wire.
public enum GeminiModel {
    /// Gemini 4 Live (Live API, WebSocket). Sent as `models/gemini-4-live` in `setup.model`.
    public static let live = "gemini-4-live"
    /// Gemini Decision 1 (Decisions API, `POST /v1beta/decisions`). Sent as the `model` field.
    public static let decision = "gemini-decision-1"
}

/// Endpoint selection for the production clients.
///
/// The defaults are the official Gemini Developer API endpoints. `override(live:rest:)` exists only so a
/// test in the same process can point the production encoder and transport at a loopback mock server.
/// It is not persisted and has no user-visible setting. URLs whose host is not loopback
/// (`127.0.0.1`, `::1`, `localhost`) are ignored, so a release build can never be redirected elsewhere.
/// The value is snapshotted when a Live connection or a Decisions request is created.
public enum GeminiEndpoint {
    /// Official Live API WebSocket endpoint (v1beta BidiGenerateContent).
    public static let defaultLive = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
    /// Official Decisions API endpoint. The model ID travels in the JSON body, not in the path.
    public static let defaultREST = URL(string: "https://generativelanguage.googleapis.com/v1beta/decisions")!

    private struct Overrides: Sendable {
        var live: URL?
        var rest: URL?
    }

    private static let overrides = OSAllocatedUnfairLock(initialState: Overrides())

    /// Points the production clients at full, exact loopback endpoint URLs (for example
    /// `ws://127.0.0.1:PORT/ws/...BidiGenerateContent` and `http://127.0.0.1:PORT/v1beta/decisions`).
    /// Passing `nil` restores the official default for that slot. Non-loopback URLs are ignored and the
    /// slot falls back to the default. Thread-safe.
    public static func override(live: URL?, rest: URL?) {
        let accepted = Overrides(live: live.flatMap(loopbackOnly), rest: rest.flatMap(loopbackOnly))
        overrides.withLock { $0 = accepted }
    }

    /// The Live endpoint a new connection would use right now.
    public static var live: URL { overrides.withLock { $0.live } ?? defaultLive }

    /// The Decisions endpoint a new request would use right now.
    public static var rest: URL { overrides.withLock { $0.rest } ?? defaultREST }

    static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false)?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "::1" || host == "[::1]" || host == "localhost"
    }

    private static func loopbackOnly(_ url: URL) -> URL? {
        isLoopback(url) ? url : nil
    }
}
