import BaseCore
import Foundation

/// The secret of the user. It never appears in a description, so it cannot get into a log by accident.
public struct APIToken: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let value: String

    /// nil when the text cannot be a token: empty, or with characters a header must not contain.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 512, text.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }) else { return nil }
        value = text
    }

    /// Only for the Keychain.
    public var secret: String { value }
    public var description: String { "<token>" }
    public var debugDescription: String { "<token>" }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// What the Keychain answered. "Locked" is not "missing": the token is there, but macOS does not let the app read it.
public enum TokenReading: Sendable, Equatable { case found(APIToken), missing, locked }

public enum FeedProblem: Error, Sendable, Equatable {
    case tokenMissing, tokenLocked, tokenRejected, offline, timedOut, rateLimited, server(Int), malformed
}

public enum FetchOutcome: Sendable, Equatable {
    /// `validator` is sent back next time to ask for changes only. `age` is how long a cache on the way kept the answer.
    case modified(AlertsPayload, validator: String?, age: Duration)
    case notModified(age: Duration)
    case failed(FeedProblem, retryAfter: Duration?)
}

public struct AlertsClient: Sendable {
    static let url = URL(string: "https://api.alerts.in.ua/v1/alerts/active.json")!
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport) { self.transport = transport }

    public func resetConnection() { transport.reset() }

    public func fetchActive(token: APIToken, ifModifiedSince: String?) async -> FetchOutcome {
        var request = URLRequest(url: Self.url)
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(ifModifiedSince, forHTTPHeaderField: "If-Modified-Since")

        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError {
            return .failed(error.code == .timedOut ? .timedOut : .offline, retryAfter: nil)
        } catch {
            return .failed(error is ResponseTooLarge ? .malformed : .offline, retryAfter: nil)
        }

        let age = response.seconds("Age").map { Duration.seconds(min($0, 86_400)) } ?? .zero
        let retryAfter = response.seconds("Retry-After").map { Duration.seconds($0) }
        switch response.statusCode {
        case 200:
            guard let payload = try? AlertsPayload(json: data) else { return .failed(.malformed, retryAfter: nil) }
            return .modified(payload, validator: Self.validator(response), age: age)
        case 304: return .notModified(age: age)
        case 401: return .failed(.tokenRejected, retryAfter: retryAfter)
        case 429: return .failed(.rateLimited, retryAfter: retryAfter)
        default: return .failed(.server(response.statusCode), retryAfter: retryAfter)
        }
    }

    /// The time of the last change has whole seconds. While that second may still be running, another change
    /// in it would look like "nothing new", so such an answer is not used as a reference.
    private static func validator(_ response: HTTPURLResponse) -> String? {
        guard let modified = response.value(forHTTPHeaderField: "Last-Modified"),
              let change = httpDate(modified), let now = response.value(forHTTPHeaderField: "Date").flatMap(httpDate),
              now.timeIntervalSince(change) >= 2 else { return nil }
        return modified
    }

    static func httpDate(_ text: String) -> Date? { httpDates.date(from: text) }

    /// Kept, because making one costs more than reading many dates.
    private static let httpDates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()
}

extension HTTPURLResponse {
    fileprivate func seconds(_ header: String) -> Int? {
        value(forHTTPHeaderField: header).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 >= 0 ? $0 : nil }
    }
}
