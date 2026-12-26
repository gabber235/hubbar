import Foundation

public enum HubError: Error, Equatable, Sendable {
    /// The hub refused the management key.
    case unauthorized
    case http(status: Int)
    /// The hub reached the provider, which answered with this status.
    case upstream(status: Int)
    /// An upstream API returned a human-readable error message alongside its HTTP status.
    case provider(status: Int, message: String)
    case malformed(String)
}

/// Requests to, and responses from, the CLIProxyAPI management API.
///
/// Building and decoding are pure so they can be checked without a network; `HubClient` sends them.
public struct HubAPI: Sendable {
    public let baseURL: URL
    let managementKey: String

    public init(baseURL: URL, managementKey: String) {
        self.baseURL = baseURL
        self.managementKey = managementKey
    }

    // MARK: Accounts

    public func accountsRequest() -> URLRequest {
        request("v0/management/auth-files", method: "GET")
    }

    public func decodeAccounts(_ data: Data, response: HTTPURLResponse) throws(HubError) -> HubSnapshot {
        try check(response)
        let wire: AuthFilesWire = try decode(data)
        return HubSnapshot(observedAt: wire.observedAt, accounts: wire.files.map(\.account))
    }

    // MARK: Quota

    /// Asks the hub to call the provider's usage endpoint with the account's own token, which never
    /// leaves the hub.
    public func usageRequest(_ probe: UsageProbe, account: AccountID) -> URLRequest {
        apiCall(probe.url, header: probe.header, account: account)
    }

    public func decodeUsage(_ probe: UsageProbe, data: Data, response: HTTPURLResponse) throws(HubError) -> AccountUsage {
        try probe.parse(apiCallBody(data, response: response))
    }

    /// Asks for the account's plan, when the probe's usage answer does not say it.
    public func planRequest(_ probe: UsageProbe, account: AccountID) -> URLRequest? {
        probe.planURL.map { apiCall($0, header: probe.header, account: account) }
    }

    public func decodePlan(_ probe: UsageProbe, data: Data, response: HTTPURLResponse) throws(HubError) -> String? {
        try probe.parsePlan(apiCallBody(data, response: response))
    }

    /// Asks when the account's saved resets expire, for a provider that has them.
    public func savedResetsRequest(_ probe: UsageProbe, account: AccountID) -> URLRequest? {
        probe.savedResetsURL.map { apiCall($0, header: probe.header, account: account) }
    }

    public func decodeSoonestExpiry(_ probe: UsageProbe, data: Data, response: HTTPURLResponse, now: Date) throws(HubError) -> Date? {
        try probe.parseSoonestExpiry(apiCallBody(data, response: response), now: now)
    }

    private func apiCall(_ url: URL, header: [String: String], account: AccountID) -> URLRequest {
        var request = request("v0/management/api-call", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = APICallWire(authIndex: account.rawValue, method: "GET", url: url.absoluteString, header: header)
        // Always in the same order, so the same question can be recognised.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        request.httpBody = try? encoder.encode(body)
        return request
    }

    /// What the provider itself answered to a request the hub passed on, as it came.
    public func apiCallBody(_ data: Data, response: HTTPURLResponse) throws(HubError) -> Data {
        try check(response)
        let result: APICallResultWire = try decode(data)
        guard result.statusCode == 200 else { throw .upstream(status: result.statusCode) }
        return Data(result.body.utf8)
    }

    // MARK: Plumbing

    private func request(_ path: String, method: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(managementKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        return request
    }

    private func check(_ response: HTTPURLResponse) throws(HubError) {
        switch response.statusCode {
        case 200: return
        case 401, 403: throw .unauthorized
        default: throw .http(status: response.statusCode)
        }
    }
}

func decode<T: Decodable>(_ data: Data) throws(HubError) -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let date = parseTimestamp(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a timestamp: \(text)"))
        }
        return date
    }
    do { return try decoder.decode(T.self, from: data) } catch { throw .malformed(String(describing: error)) }
}

/// Parses RFC 3339 timestamps with any number of fractional digits (the hub writes nanoseconds,
/// which ISO8601DateFormatter rejects).
func parseTimestamp(_ text: String) -> Date? {
    var text = text
    var fraction = 0.0
    if let dot = text.firstIndex(of: "."), let end = text[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) {
        fraction = Double("0" + text[dot ..< end]) ?? 0
        text.removeSubrange(dot ..< end)
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: text).map { $0.addingTimeInterval(fraction) }
}

// MARK: Wire formats

private struct AuthFilesWire: Decodable {
    let files: [AuthFileWire]
    let observedAt: Date

    enum CodingKeys: String, CodingKey {
        case files
        case observedAt = "observed_at"
    }
}

private struct AuthFileWire: Decodable {
    let authIndex: String
    let provider: String
    let label: String?
    let email: String?
    let status: String?
    let disabled: Bool?
    let unavailable: Bool?
    let success: Int?
    let failed: Int?
    let cooldowns: [CooldownWire]?
    let recentRequests: [BucketWire]?

    enum CodingKeys: String, CodingKey {
        case authIndex = "auth_index"
        case provider, label, email, status, disabled, unavailable, success, failed, cooldowns
        case recentRequests = "recent_requests"
    }

    struct CooldownWire: Decodable {
        let scope: String?
        let retryAt: Date?
        enum CodingKeys: String, CodingKey { case scope; case retryAt = "retry_at" }
    }

    struct BucketWire: Decodable {
        let success: Int
        let failed: Int
    }

    var account: Account {
        Account(
            id: AccountID(rawValue: authIndex),
            provider: Provider(name: provider),
            label: label ?? email ?? authIndex,
            status: accountStatus,
            requestsServed: (success ?? 0) + (failed ?? 0),
            recentRequests: (recentRequests ?? []).map { $0.success + $0.failed }
        )
    }

    private var accountStatus: AccountStatus {
        if disabled == true { return .disabled }
        guard unavailable == true else { return .active }
        let credentialCooldown = cooldowns?.first { $0.scope == "credential" }
        return .unavailable(until: credentialCooldown?.retryAt)
    }
}

private struct APICallWire: Encodable {
    let authIndex: String
    let method: String
    let url: String
    let header: [String: String]

    enum CodingKeys: String, CodingKey {
        case authIndex = "auth_index"
        case method, url, header
    }
}

private struct APICallResultWire: Decodable {
    let statusCode: Int
    let body: String

    enum CodingKeys: String, CodingKey {
        case statusCode = "status_code"
        case body
    }
}
