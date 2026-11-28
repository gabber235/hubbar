import Foundation

/// Requests to, and responses from, CPA Usage Keeper, which records every request the hub serves.
///
/// Usage Keeper is the only reader of the hub's usage queue (reading it consumes it), so hubbar
/// asks Usage Keeper instead. Building and decoding are pure; `UsageKeeperClient` sends them.
public struct UsageKeeperAPI: Sendable {
    public let baseURL: URL

    /// The longest day range one events query may span.
    public static let maxDays = 90

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    // MARK: Login

    public func loginRequest(password: String) -> URLRequest {
        var request = request("api/v1/auth/login", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["password": password])
        return request
    }

    /// The session token Usage Keeper sets as a cookie on a successful login.
    public func decodeLogin(response: HTTPURLResponse) throws(HubError) -> String {
        switch response.statusCode {
        case 200, 204: break
        case 401, 403: throw .unauthorized
        default: throw .http(status: response.statusCode)
        }
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { headers, field in
            if let name = field.key as? String, let value = field.value as? String { headers[name] = value }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: response.url ?? baseURL)
        guard let session = cookies.first(where: { $0.name == Self.sessionCookie })?.value else {
            throw .malformed("Login set no session cookie")
        }
        return session
    }

    // MARK: Events

    /// One page of events, newest first, from the days `start` through `end` (as `YYYY-MM-DD`).
    /// Pass the previous page's cursor to continue further back.
    public func eventsRequest(session: String, start: String, end: String, cursor: String?) -> URLRequest {
        var query = [
            URLQueryItem(name: "range", value: "custom"),
            URLQueryItem(name: "start", value: start),
            URLQueryItem(name: "end", value: end),
            URLQueryItem(name: "page_size", value: "100"),
            URLQueryItem(name: "cursor_mode", value: "true"),
        ]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        var request = request("api/v1/usage/events", method: "GET", query: query)
        request.setValue("\(Self.sessionCookie)=\(session)", forHTTPHeaderField: "Cookie")
        return request
    }

    public struct Page: Sendable, Equatable {
        public var events: [UsageEvent]
        /// Where the next, older page starts; nil when this is the oldest.
        public var nextCursor: String?
    }

    public func decodeEvents(_ data: Data, response: HTTPURLResponse) throws(HubError) -> Page {
        switch response.statusCode {
        case 200: break
        case 401, 403: throw .unauthorized
        default: throw .http(status: response.statusCode)
        }
        let wire: EventsWire = try decode(data)
        return Page(events: wire.events.map(\.event), nextCursor: wire.hasMore ? wire.nextCursor : nil)
    }

    // MARK: Plumbing

    static let sessionCookie = "cpa_usage_keeper_session"

    private func request(_ path: String, method: String, query: [URLQueryItem] = []) -> URLRequest {
        var url = baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        // Usage Keeper refuses API calls without this header, as a guard against cross-site requests.
        request.setValue("fetch", forHTTPHeaderField: "X-CPA-Usage-Keeper-Request")
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20
        return request
    }
}

// MARK: Wire formats

private struct EventsWire: Decodable {
    let events: [EventWire]
    let nextCursor: String?
    let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case events
        case nextCursor = "next_cursor"
        case hasMore = "has_more"
    }
}

private struct EventWire: Decodable {
    let id: String
    let timestamp: Date
    let authIndex: String?
    let model: String
    let tokens: TokensWire

    enum CodingKeys: String, CodingKey {
        case id, timestamp, model, tokens
        case authIndex = "auth_index"
    }

    struct TokensWire: Decodable {
        let inputTokens: Int
        let outputTokens: Int
        let cacheReadTokens: Int?
        let cacheCreationTokens: Int?

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case cacheCreationTokens = "cache_creation_tokens"
        }
    }

    var event: UsageEvent {
        let cacheRead = tokens.cacheReadTokens ?? 0
        let cacheWrite = tokens.cacheCreationTokens ?? 0
        return UsageEvent(
            id: "keeper:\(id)",
            timestamp: timestamp,
            account: authIndex.flatMap { $0.isEmpty ? nil : AccountID(rawValue: $0) },
            model: model,
            // Usage Keeper counts cache reads and writes inside input.
            tokens: TokenCounts(input: max(0, tokens.inputTokens - cacheRead - cacheWrite), output: tokens.outputTokens, cacheRead: cacheRead, cacheWrite: cacheWrite)
        )
    }
}
