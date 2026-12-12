import Foundation
import os

/// One WebSocket frame received from the Live API. Server messages are JSON; both text and binary frames
/// are accepted because the documentation does not fix the frame type.
public enum LiveFrame: Sendable, Equatable {
    case text(String)
    case binary(Data)
}

/// An open Live API connection. Implementations throw `GeminiBridgeError` (for example
/// `.closed(code:reason:)` when the server closes the socket).
public protocol LiveConnection: AnyObject, Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> LiveFrame
    func close() async
}

/// Opens Live API connections. Inject a custom transport through `LiveInterpreter(transport:)` to run the
/// production interpreter against an in-process mock; `URLSessionLiveTransport` is the real network path.
public protocol LiveTransport: Sendable {
    /// Opens the WebSocket. Must not return before the handshake succeeded.
    func connect(_ request: URLRequest) async throws -> any LiveConnection
}

/// Production transport built on `URLSessionWebSocketTask`.
public struct URLSessionLiveTransport: LiveTransport {
    public var maximumMessageSize: Int

    public init(maximumMessageSize: Int = 16 * 1024 * 1024) {
        self.maximumMessageSize = maximumMessageSize
    }

    public func connect(_ request: URLRequest) async throws -> any LiveConnection {
        let connection = URLSessionLiveConnection(request: request, maximumMessageSize: maximumMessageSize)
        do {
            try await connection.open()
        } catch {
            // The session retains its delegate until invalidated; release it on a failed handshake.
            await connection.close()
            throw error
        }
        return connection
    }
}

final class URLSessionLiveConnection: NSObject, LiveConnection, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let apiKey: String?
    private var openContinuation: CheckedContinuation<Void, any Error>?
    private var openResult: Result<Void, GeminiBridgeError>?
    private var closeFrame: (code: Int, reason: String?)?
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?

    /// Number of connection objects alive (test hook for leak checks).
    static let liveInstances = OSAllocatedUnfairLock(initialState: 0)

    deinit {
        Self.liveInstances.withLock { $0 -= 1 }
    }

    init(request: URLRequest, maximumMessageSize: Int) {
        Self.liveInstances.withLock { $0 += 1 }
        self.apiKey = request.value(forHTTPHeaderField: "x-goog-api-key")
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        // Idle gaps between server messages are normal during silence; timeouts are enforced by the caller.
        configuration.timeoutIntervalForRequest = 3600
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = maximumMessageSize
        self.session = session
        self.task = task
    }

    func open() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let early: Result<Void, GeminiBridgeError>? = lock.withLock {
                    if let result = openResult { return result }
                    openContinuation = continuation
                    return nil
                }
                if let early {
                    continuation.resume(with: early.mapError { $0 as any Error })
                } else {
                    task?.resume()
                }
            }
        } onCancel: {
            self.finishOpen(.failure(.cancelled))
            self.task?.cancel()
        }
    }

    private func finishOpen(_ result: Result<Void, GeminiBridgeError>) {
        let continuation: CheckedContinuation<Void, any Error>? = lock.withLock {
            guard openResult == nil else { return nil }
            openResult = result
            defer { openContinuation = nil }
            return openContinuation
        }
        continuation?.resume(with: result.mapError { $0 as any Error })
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        finishOpen(.success(()))
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let text = reason.flatMap { String(data: $0, encoding: .utf8) }
        lock.withLock { closeFrame = (closeCode.rawValue, text) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let failure: GeminiBridgeError
        if let status, status != 101 {
            failure = .fromHTTP(status: status, code: nil)
        } else if let error {
            failure = .connectionFailed(Redactor.describe(error))
        } else {
            failure = .closed(code: 1006, reason: nil)
        }
        finishOpen(.failure(failure))
    }

    func send(_ text: String) async throws {
        guard let task else { throw GeminiBridgeError.closed(code: 1006, reason: nil) }
        do { try await task.send(.string(text)) } catch { throw mapped(error) }
    }

    func receive() async throws -> LiveFrame {
        guard let task else { throw GeminiBridgeError.closed(code: 1006, reason: nil) }
        do {
            switch try await task.receive() {
            case .string(let text): return .text(text)
            case .data(let data): return .binary(data)
            @unknown default: throw GeminiBridgeError.invalidResponse
            }
        } catch {
            throw mapped(error)
        }
    }

    func close() async {
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }

    private func mapped(_ error: any Error) -> GeminiBridgeError {
        if let error = error as? GeminiBridgeError { return error }
        if let task, task.closeCode != .invalid {
            let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
            return .fromClose(code: task.closeCode.rawValue, reason: reason, key: apiKey)
        }
        if let frame = lock.withLock({ closeFrame }) {
            return .fromClose(code: frame.code, reason: frame.reason, key: apiKey)
        }
        return .connectionFailed(Redactor.describe(error))
    }
}
