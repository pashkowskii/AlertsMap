import Foundation
import Synchronization

public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Drops open connections. Used after the Mac wakes up, when they are dead but still look alive.
    func reset()
}

public struct ResponseTooLarge: Error {}

/// A session without cookies, cache or stored credentials. Redirects are refused, so a token cannot travel to another host.
public final class URLSessionTransport: HTTPTransport {
    private let session: Mutex<URLSession>
    private let timeout: Duration
    private let maxBodyBytes: Int

    public init(timeout: Duration, maxBodyBytes: Int) {
        self.timeout = timeout
        self.maxBodyBytes = maxBodyBytes
        session = Mutex(Self.makeSession(timeout: timeout))
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = session.withLock { $0 }
        let (data, response) = try await session.data(for: request, delegate: NoRedirects.shared)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard data.count <= maxBodyBytes else { throw ResponseTooLarge() }
        return (data, response)
    }

    public func reset() {
        let old = session.withLock { current in
            let old = current
            current = Self.makeSession(timeout: timeout)
            return old
        }
        old.invalidateAndCancel()
    }

    private static func makeSession(timeout: Duration) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout.seconds
        configuration.timeoutIntervalForResource = timeout.seconds
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }
}

/// Refuses every redirect: the caller then sees the 3xx answer itself.
public final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    public static let shared = NoRedirects()

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
