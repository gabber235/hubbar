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
    /// Each account's plan, such as "Max 20x", where its provider says it.
    public var plans: [AccountID: String]
    /// The moment relative times ("resets in 4 days") are measured from.
    public var now: Date
    /// Why the usage history is not current, when it is not.
    public var historyProblem: String?
    public var pools: [Pool]
    /// By pool id; a pool is missing while hubbar is still learning it.
    public var outlooks: [String: PoolOutlook]
    /// By pool id; a pool is missing until the history has synced.
    public var stats: [String: PoolStats]
    public var layout: Layout
    /// Configured telemetry/usage sources and their live health, rendered on the unified canvas studio.
    public var sources: [SourceConfig]
    public var sourceHealth: [String: SourceHealth]
    /// Monitored physical/remote machines from `hubbar-node` agents.
    public var machines: [MachineState]
    /// Metered cloud credit providers and their runway forecasts.
    public var credits: [CreditSnapshot]
    /// How times and days read: the person's own locale and time zone in the app, fixed ones in
    /// stills.
    public var locale: Locale
    public var timeZone: TimeZone

    public init(
        connection: Connection,
        accounts: [Account],
        busy: AccountID?,
        quotas: [AccountID: [QuotaWindow]],
        plans: [AccountID: String] = [:],
        now: Date,
        historyProblem: String? = nil,
        pools: [Pool] = [],
        outlooks: [String: PoolOutlook] = [:],
        stats: [String: PoolStats] = [:],
        layout: Layout = .standard,
        sources: [SourceConfig] = [],
        sourceHealth: [String: SourceHealth] = [:],
        machines: [MachineState] = [],
        credits: [CreditSnapshot] = [],
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) {
        self.layout = layout
        self.sources = sources
        self.sourceHealth = sourceHealth
        self.machines = machines
        self.credits = credits
        self.locale = locale
        self.timeZone = timeZone
        self.stats = stats
        self.pools = pools
        self.outlooks = outlooks
        self.connection = connection
        self.accounts = accounts
        self.busy = busy
        self.quotas = quotas
        self.plans = plans
        self.now = now
        self.historyProblem = historyProblem
    }

    public var busyAccount: Account? {
        accounts.first { $0.id == busy }
    }

    /// The pool a block is about: a named one, or the pool of the account in use (the first pool
    /// while nothing is in use yet). Nil when that pool does not exist.
    public func pool(_ subject: Block.Subject) -> Pool? {
        switch subject {
        case let .pool(id): pools.first { $0.id == id }
        case .inUse: pools.first { pool in busy.map(pool.accounts.contains) ?? false } ?? pools.first
        case .machine, .creditAccount: nil
        }
    }

    public func machine(_ subject: Block.Subject) -> MachineState? {
        switch subject {
        case let .machine(id): machines.first { $0.id == id }
        default: machines.first
        }
    }

    public func credit(_ subject: Block.Subject) -> CreditSnapshot? {
        switch subject {
        case let .creditAccount(id): credits.first { $0.sourceID == id }
        default: credits.first
        }
    }

    /// How much of the pool's main windows is used now: the members' average, over those with a
    /// known window.
    public func used(_ pool: Pool) -> Double? {
        let used = pool.accounts.compactMap { quotas[$0].flatMap(mainWindow)?.usedPercent }
        return used.isEmpty ? nil : used.reduce(0, +) / Double(used.count)
    }

    /// The share of the pool a day can take from now on and still use up the room by the reset;
    /// with less than a day to go, all the room left.
    public func perDay(_ pool: Pool) -> Double? {
        guard let used = used(pool), let reset = resetsAt(pool) else { return nil }
        return max(0, 100 - used) / max(1, reset.timeIntervalSince(now) / 86_400)
    }

    /// How far the pool's window has come, from 0 at its start to 1 at the reset.
    public func windowProgress(_ pool: Pool) -> Double? {
        guard let window = pool.accounts.compactMap({ quotas[$0].flatMap(mainWindow) }).filter({ $0.resetsAt != nil }).min(by: { $0.resetsAt! < $1.resetsAt! }),
              let reset = window.resetsAt else { return nil }
        return 1 - reset.timeIntervalSince(now) / Double(window.length.seconds)
    }

    /// How long the pool's soonest resetting window lasts, from start to reset.
    public func windowLength(_ pool: Pool) -> TimeInterval? {
        pool.accounts.compactMap { quotas[$0].flatMap(mainWindow) }.filter { $0.resetsAt != nil }
            .min { $0.resetsAt! < $1.resetsAt! }
            .map { Double($0.length.seconds) }
    }

    /// A moment as the clock shows it: "10:01" within a day of now, "Tue 10:01" further out.
    public func moment(_ date: Date) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone)
        return date.timeIntervalSince(now) < 86_400
            ? date.formatted(style.hour().minute())
            : date.formatted(style.weekday(.abbreviated).hour().minute())
    }

    /// The short day name: "Tue".
    public func weekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.abbreviated))
    }

    /// When the pool's windows reset: the earliest member reset.
    public func resetsAt(_ pool: Pool) -> Date? {
        pool.accounts.compactMap { quotas[$0].flatMap(mainWindow)?.resetsAt }.min()
    }
}

