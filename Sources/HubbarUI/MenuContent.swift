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

    public init(connection: Connection, accounts: [Account], busy: AccountID?, quotas: [AccountID: [QuotaWindow]], now: Date, historyProblem: String? = nil) {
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

/// The window a quick glance should show: the weekly one, else the longest.
public func mainWindow(_ windows: [QuotaWindow]) -> QuotaWindow? {
    windows.first { $0.length == .weekly } ?? windows.max { $0.length.duration < $1.length.duration }
}

public extension Account {
    /// The part of the label before "@", capped so the menu bar stays narrow.
    var shortName: String {
        String((label.split(separator: "@").first.map(String.init) ?? label).prefix(10))
    }
}
