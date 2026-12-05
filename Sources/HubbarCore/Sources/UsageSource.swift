import Foundation

/// Live health of one configured source.
public enum SourceHealth: Equatable, Sendable {
    case idle
    case connecting
    case live(Date)
    case failed(String)

    public var errorMessage: String? {
        if case let .failed(message) = self { return message }
        return nil
    }

    public var isLive: Bool {
        if case .live = self { return true }
        return false
    }
}

/// One poll result from any quota-bearing usage source (CLIProxy hub, Antigravity CLI, etc.).
public struct SourceSnapshot: Equatable, Sendable {
    public var sourceID: String
    public var observedAt: Date
    public var accounts: [Account]
    public var quotas: [AccountID: [QuotaWindow]]
    public var plans: [AccountID: String]
    /// Accounts in this source whose usage increased since the previous observation.
    public var activeAccounts: Set<AccountID>

    public init(
        sourceID: String,
        observedAt: Date,
        accounts: [Account],
        quotas: [AccountID: [QuotaWindow]] = [:],
        plans: [AccountID: String] = [:],
        activeAccounts: Set<AccountID> = []
    ) {
        self.sourceID = sourceID
        self.observedAt = observedAt
        self.accounts = accounts
        self.quotas = quotas
        self.plans = plans
        self.activeAccounts = activeAccounts
    }
}

public enum SourceError: Error, Equatable, Sendable, CustomStringConvertible {
    case cliNotFound(String)
    case cliFailed(exitCode: Int32, stderr: String)
    case malformed(String)
    case timeout(String)

    public var description: String {
        switch self {
        case let .cliNotFound(name): "\(name) CLI was not found."
        case let .cliFailed(code, stderr):
            stderr.isEmpty ? "CLI exited with status \(code)." : "CLI exited with status \(code): \(stderr)"
        case let .malformed(detail): "Unexpected output: \(detail)"
        case let .timeout(name): "\(name) timed out."
        }
    }
}
