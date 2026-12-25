import BaseCore
import Foundation
import Synchronization

/// One connection to the stream.
public protocol MessageSocket: Sendable {
    /// One message. At most one call at a time.
    func receive() async throws -> Data
    /// Makes a waiting `receive()` throw.
    func close()
}

public enum SocketFailure: Error, Equatable { case closed, refused(retryAfter: Duration?) }

public enum Neptun {
    static let stream = URL(string: "wss://neptun.in.ua/api/v1/stream")!
    static let threats = URL(string: "https://neptun.in.ua/api/v1/threats")!
    static let maxBytes = 4 << 20

    static func request(_ url: URL, userAgent: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// The service sees only the address of the Mac and the name of the app: no token, no region, no cookies.
    public static func client(catalog: RegionCatalog, userAgent: String) -> TargetsClient {
        TargetsClient(
            connect: { URLSessionSocket(request: request(stream, userAgent: userAgent)) },
            rest: URLSessionTransport(timeout: .seconds(10), maxBodyBytes: maxBytes), catalog: catalog, userAgent: userAgent
        )
    }

    static func isRefusal(_ status: Int) -> Bool { [403, 429, 503].contains(status) }
    static func retryAfter(_ response: HTTPURLResponse) -> Duration? {
        response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }.flatMap { $0 >= 0 ? .seconds(min($0, 900)) : nil }
    }
}

/// `URLSessionWebSocketTask` whose waiting read always ends: once with a message, or once with an error.
final class URLSessionSocket: MessageSocket {
    private struct State { var waiting: CheckedContinuation<Data, any Error>?; var isClosed = false }
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private let state = Mutex(State())

    init(request: URLRequest) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: NoRedirects.shared, delegateQueue: nil)
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = Neptun.maxBytes
        task.resume()
    }

    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let isClosed = state.withLock { state in
                if !state.isClosed { state.waiting = continuation }
                return state.isClosed
            }
            guard !isClosed else { return continuation.resume(throwing: SocketFailure.closed) }
            task.receive { [self] result in
                switch result {
                case .success(.data(let data)): finish(.success(data))
                case .success(.string(let text)): finish(.success(Data(text.utf8)))
                case .success: finish(.failure(SocketFailure.closed))
                case .failure:
                    let response = task.response as? HTTPURLResponse
                    let isRefused = response.map { Neptun.isRefusal($0.statusCode) } ?? false
                    finish(.failure(isRefused ? SocketFailure.refused(retryAfter: response.flatMap(Neptun.retryAfter)) : .closed))
                }
            }
        }
    }

    private func finish(_ result: Result<Data, any Error>) {
        let waiting = state.withLock { state in
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(with: result)
    }

    func close() {
        let wasOpen = state.withLock { state in
            defer { state.isClosed = true }
            return !state.isClosed
        }
        guard wasOpen else { return }
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
        finish(.failure(SocketFailure.closed))
    }
}
