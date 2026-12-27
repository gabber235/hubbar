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

/// What one read of a source gave: accounts with their quotas, a machine's readings, or a credits
/// balance. A source fills in the parts it knows.
public struct SourceSnapshot: Equatable, Sendable {
    public var sourceID: String
    public var observedAt: Date
    public var accounts: [Account]
    public var quotas: [AccountID: [QuotaWindow]]
    public var plans: [AccountID: String]
    /// Accounts whose provider says how many resets they saved.
    public var savedResets: [AccountID: SavedResets]
    /// Accounts that can go on after their limits with credits of their provider.
    public var spareCredits: [AccountID: SpareCredits]
    /// Accounts in this source whose usage increased since the previous observation.
    public var activeAccounts: Set<AccountID>
    /// The accounts whose quota was read just now; the other quotas are carried over from before.
    public var freshQuotas: Set<AccountID>
    public var machine: MachineState?
    public var credits: CreditSnapshot?
    /// Why this Mac's own history could not be read or written, which does not fail the source.
    public var historyProblem: String?

    public init(
        sourceID: String,
        observedAt: Date,
        accounts: [Account] = [],
        quotas: [AccountID: [QuotaWindow]] = [:],
        plans: [AccountID: String] = [:],
        savedResets: [AccountID: SavedResets] = [:],
        spareCredits: [AccountID: SpareCredits] = [:],
        activeAccounts: Set<AccountID> = [],
        freshQuotas: Set<AccountID>? = nil,
        machine: MachineState? = nil,
        credits: CreditSnapshot? = nil,
        historyProblem: String? = nil
    ) {
        self.sourceID = sourceID
        self.observedAt = observedAt
        self.accounts = accounts
        self.quotas = quotas
        self.plans = plans
        self.savedResets = savedResets
        self.spareCredits = spareCredits
        self.activeAccounts = activeAccounts
        self.freshQuotas = freshQuotas ?? Set(quotas.keys)
        self.machine = machine
        self.credits = credits
        self.historyProblem = historyProblem
    }
}

public enum SourceError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The source misses a setting or secret; the text says which and what to do.
    case notSetUp(String)
    case cliNotFound(String)
    case cliFailed(exitCode: Int32, stderr: String)
    case malformed(String)
    case timeout(String)

    public var description: String {
        switch self {
        case let .notSetUp(words): words
        case let .cliNotFound(name): "\(name) CLI was not found."
        case let .cliFailed(code, stderr):
            stderr.isEmpty ? "CLI exited with status \(code)." : "CLI exited with status \(code): \(stderr)"
        case let .malformed(detail): "Unexpected output: \(detail)"
        case let .timeout(name): "\(name) timed out."
        }
    }
}
