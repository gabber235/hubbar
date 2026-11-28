import Foundation
import HubbarCore

/// Everything the menu bar item and its popover show, as one value. The app derives it from live
/// hub state; the look tool builds it from fixed sample data, so both draw the same views.
public struct MenuContent: Sendable {
    public enum Connection: Equatable, Sendable {
        case notConfigured
        case connecting
        case live
        case failed(String)
    }

    public var connection: Connection
    /// Busiest first.
    public var accounts: [Account]
    public var busy: AccountID?
    public var quotas: [AccountID: [QuotaWindow]]
    /// The moment relative times ("resets in 4 days") are measured from.
    public var now: Date
    /// Why the usage history is not current, when it is not.
    public var historyProblem: String?
    public var pools: [Pool]
    /// By pool id; a pool is missing while hubbar is still learning it.
    public var outlooks: [String: PoolOutlook]

    public init(connection: Connection, accounts: [Account], busy: AccountID?, quotas: [AccountID: [QuotaWindow]], now: Date, historyProblem: String? = nil, pools: [Pool] = [], outlooks: [String: PoolOutlook] = [:]) {
        self.pools = pools
        self.outlooks = outlooks
        self.connection = connection
        self.accounts = accounts
        self.busy = busy
        self.quotas = quotas
        self.now = now
        self.historyProblem = historyProblem
    }

    public var busyAccount: Account? {
        accounts.first { $0.id == busy }
    }
}

