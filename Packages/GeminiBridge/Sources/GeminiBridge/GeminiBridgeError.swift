import Foundation

/// Errors thrown by GeminiBridge. Associated values never contain API keys, audio, or transcript words:
/// only HTTP/WebSocket status numbers, documented error codes, and sanitized short reasons.
public enum GeminiBridgeError: Error, Sendable, Equatable {
    case missingKey
    case alreadyRunning
    case invalidEndpoint
    case authenticationFailed
    case quotaExceeded
    case invalidRequest(code: String?)
    case httpStatus(Int, code: String?)
    case closed(code: Int, reason: String?)
    case connectionFailed(String)
    case setupTimedOut
    case timedOut
    case invalidResponse
    case reconnectExhausted
    case cancelled

    /// Whether retrying the same request can reasonably succeed.
    var isRetryable: Bool {
        switch self {
        case .missingKey, .alreadyRunning, .invalidEndpoint, .authenticationFailed, .quotaExceeded,
             .invalidRequest, .cancelled, .reconnectExhausted:
            return false
        case .httpStatus(let status, _):
            return status == 408 || status >= 500
        case .closed(let code, _):
            return Self.isRetryableClose(code)
        case .connectionFailed, .setupTimedOut, .timedOut, .invalidResponse:
            return true
        }
    }

    static func isRetryableClose(_ code: Int) -> Bool {
        switch code {
        case 1002, 1003, 1007, 1008, 1009, 1010: return false
        default: return true
        }
    }

    /// Maps an HTTP status (handshake or REST) to a typed error.
    static func fromHTTP(status: Int, code: String?) -> GeminiBridgeError {
        switch status {
        case 401, 403: return .authenticationFailed
        case 429: return .quotaExceeded
        case 400, 404, 409, 413, 422: return .invalidRequest(code: code ?? String(status))
        default: return .httpStatus(status, code: code)
        }
    }

    /// Maps a WebSocket close frame to a typed error. The server's reason is shortened and redacted.
    static func fromClose(code: Int, reason: String?, key: String?) -> GeminiBridgeError {
        let cleaned = reason.map { Redactor.shortReason($0, key: key) }
        let lower = cleaned?.lowercased() ?? ""
        if lower.contains("api key") || lower.contains("api_key") || lower.contains("permission")
            || lower.contains("unauthenticated") || lower.contains("permission_denied") {
            return .authenticationFailed
        }
        if lower.contains("quota") || lower.contains("resource_exhausted") || lower.contains("rate limit") {
            return .quotaExceeded
        }
        return .closed(code: code, reason: cleaned)
    }

    /// Returns a copy with any echoed API key removed from free-text associated values.
    func redacting(key: String) -> GeminiBridgeError {
        guard !key.isEmpty else { return self }
        switch self {
        case .closed(let code, let reason):
            return .closed(code: code, reason: reason.map { Redactor.shortReason($0, key: key) })
        case .connectionFailed(let reason):
            return .connectionFailed(Redactor.shortReason(reason, key: key))
        default:
            return self
        }
    }
}

extension GeminiBridgeError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingKey: return "Gemini API 키가 없습니다."
        case .alreadyRunning: return "이미 실시간 통역이 실행 중입니다."
        case .invalidEndpoint: return "Gemini 엔드포인트 주소가 올바르지 않습니다."
        case .authenticationFailed: return "API 키가 거부되었습니다."
        case .quotaExceeded: return "Gemini 사용 한도를 초과했습니다."
        case .invalidRequest(let code): return "요청이 거부되었습니다 (\(code ?? "invalid"))."
        case .httpStatus(let status, let code):
            return code.map { "서버 오류 \(status) (\($0))." } ?? "서버 오류 \(status)."
        case .closed(let code, let reason):
            return reason.map { "연결이 닫혔습니다 (\(code): \($0))." } ?? "연결이 닫혔습니다 (\(code))."
        case .connectionFailed(let reason): return "네트워크 연결 실패: \(reason)"
        case .setupTimedOut: return "Gemini 세션 설정 응답이 없습니다."
        case .timedOut: return "Gemini 응답 시간이 초과되었습니다."
        case .invalidResponse: return "Gemini 응답 형식을 해석할 수 없습니다."
        case .reconnectExhausted: return "재연결 시도가 모두 실패했습니다."
        case .cancelled: return "요청이 취소되었습니다."
        }
    }
}

/// Keeps secrets and user content out of anything that may be displayed.
enum Redactor {
    /// Shortens a server-provided reason to a single line, removes the key if echoed, and caps length.
    static func shortReason(_ reason: String, key: String?) -> String {
        var text = reason.replacingOccurrences(of: "\n", with: " ")
        if let key, !key.isEmpty { text = text.replacingOccurrences(of: key, with: "•••") }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 120 { text = String(text.prefix(120)) + "…" }
        return text
    }

    /// Describes a transport error without the failing URL (which may carry `?key=`).
    static func describe(_ error: any Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet: return "인터넷에 연결되어 있지 않습니다"
            case .timedOut: return "연결 시간 초과"
            case .cannotFindHost, .dnsLookupFailed: return "호스트를 찾을 수 없습니다"
            case .cannotConnectToHost: return "호스트에 연결할 수 없습니다"
            case .networkConnectionLost: return "네트워크 연결이 끊겼습니다"
            case .secureConnectionFailed, .serverCertificateUntrusted: return "보안 연결 실패"
            case .cancelled: return "취소됨"
            default: return "URLError \(urlError.code.rawValue)"
            }
        }
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}
