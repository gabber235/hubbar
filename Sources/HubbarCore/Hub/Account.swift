import Foundation

/// The hub's stable identifier for one credential (its `auth_index`).
public struct AccountID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }
}

/// The upstream service an account signs in to.
public enum Provider: Hashable, Sendable {
    case claude
    case codex
    case antigravity
    case other(String)

    public init(name: String) {
        switch name.lowercased() {
        case "claude": self = .claude
        case "codex": self = .codex
        case "antigravity": self = .antigravity
        default: self = .other(name)
        }
    }

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case let .other(name): name.capitalized
        }
    }
}

public enum AccountStatus: Hashable, Sendable {
    case active
    /// The hub will not route to this account until the given time (a quota cooldown), or for an
    /// unknown time when `until` is nil.
    case unavailable(until: Date?)
    case disabled
}

/// One subscription login or quota bucket held by a source, as reported right now.
public struct Account: Identifiable, Hashable, Sendable {
    public let id: AccountID
    public let provider: Provider
    /// What the source shows for the login or group, usually an email address or model group name.
    public let label: String
    public let status: AccountStatus
    /// Requests this account has answered since the hub started, success and failure.
    public let requestsServed: Int
    /// Requests per 10 minute slot over the last 200 minutes, oldest first.
    public let recentRequests: [Int]
    /// The configured source id that owns this account, if known.
    public let sourceID: String?

    public init(id: AccountID, provider: Provider, label: String, status: AccountStatus, requestsServed: Int, recentRequests: [Int], sourceID: String? = nil) {
        self.id = id
        self.provider = provider
        self.label = label
        self.status = status
        self.requestsServed = requestsServed
        self.recentRequests = recentRequests
        self.sourceID = sourceID
    }
}

/// Every account the hub holds, at one moment.
public struct HubSnapshot: Hashable, Sendable {
    public let observedAt: Date
    public let accounts: [Account]
}
