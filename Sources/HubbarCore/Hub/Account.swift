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
    case other(String)

    init(name: String) {
        switch name.lowercased() {
        case "claude": self = .claude
        case "codex": self = .codex
        default: self = .other(name)
        }
    }

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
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

/// One subscription login held by the hub, as the hub reports it right now.
public struct Account: Identifiable, Hashable, Sendable {
    public let id: AccountID
    public let provider: Provider
    /// What the hub shows for the login, usually its email address.
    public let label: String
    public let status: AccountStatus
    /// Requests this account has answered since the hub started, success and failure.
    public let requestsServed: Int
    /// Requests per 10 minute slot over the last 200 minutes, oldest first.
    public let recentRequests: [Int]

    public init(id: AccountID, provider: Provider, label: String, status: AccountStatus, requestsServed: Int, recentRequests: [Int]) {
        self.id = id
        self.provider = provider
        self.label = label
        self.status = status
        self.requestsServed = requestsServed
        self.recentRequests = recentRequests
    }
}

/// Every account the hub holds, at one moment.
public struct HubSnapshot: Hashable, Sendable {
    public let observedAt: Date
    public let accounts: [Account]
}
