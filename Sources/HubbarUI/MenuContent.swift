import Foundation
import HubbarCore

/// Everything the menu bar item and its popover show, as one value. The app derives it from live
/// hub state; the look tool builds it from fixed sample data, so both draw the same views.
public struct MenuContent: Equatable, Sendable {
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
    /// When each source last answered, so data from a source that stopped answering says its age.
    public var lastSeen: [String: Date] = [:]
    /// Accounts whose provider says how many resets they saved.
    public var savedResets: [AccountID: SavedResets] = [:]
    /// Whether a refresh the person asked for is still under way.
    public var refreshing = false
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

    /// The rows of a list of budgets: each budget once, as its first step, which speaks for the
    /// whole budget, and each account no budget holds yet.
    public var budgetRows: [Pool] {
        pools.filter(\.leadsItsBudget)
    }

    /// The row of a list of budgets that a block's pool belongs to: its budget's first step, or
    /// the pool itself for an account in no budget.
    public func budgetRow(_ subject: Block.Subject) -> Pool? {
        guard let pool = pool(subject) else { return nil }
        return pool.budget.flatMap { lead in pools.first { $0.id == lead } } ?? pool
    }

    public var busyAccount: Account? {
        accounts.first { $0.id == busy }
    }

    /// The pool a block is about: a named one, or the pool of the account in use (the first pool
    /// while nothing is in use yet). Nil when that pool does not exist, or it is about something else.
    public func pool(_ subject: Block.Subject) -> Pool? {
        entities(subject).first as? Pool
    }

    /// The same data, drawn with another layout.
    func with(_ layout: HubbarCore.Layout) -> MenuContent {
        var content = self
        content.layout = layout
        return content
    }

    /// Every limit `pool`'s accounts have, shortest first, each averaged over the accounts that have
    /// that kind.
    public func windows(for pool: Pool) -> [QuotaWindow] {
        let groups = Dictionary(grouping: pool.accounts.flatMap { quotas[$0] ?? [] }, by: \.kind)
        return WindowSelection.all.resolve(from: groups.map { kind, group in
            QuotaWindow(
                length: kind.length, scope: kind.scope,
                usedPercent: group.reduce(0) { $0 + $1.usedPercent } / Double(group.count),
                resetsAt: group.compactMap(\.resetsAt).min()
            )
        })
    }

    public func windows(for pool: Pool, selection: WindowSelection) -> [QuotaWindow] {
        if selection == .automatic, let hold = hold(pool.accounts) { return [hold] }
        return selection.resolve(from: windows(for: pool))
    }

    public func windows(for account: Account, selection: WindowSelection) -> [QuotaWindow] {
        if selection == .automatic, let hold = hold([account.id]) { return [hold] }
        return selection.resolve(from: quotas[account.id] ?? [])
    }

    /// The short limit that holds all of these accounts back now, if one does. A disabled account
    /// serves nothing, so its room does not count.
    func hold(_ ids: [AccountID]) -> QuotaWindow? {
        let disabled = Set(accounts.filter { $0.status == .disabled }.map(\.id))
        return LimitHold.holding(ids.filter { !disabled.contains($0) }.map { quotas[$0] ?? [] }, at: now)
    }

    /// The short limit that holds back the whole budget `pool` leads: none while a later step
    /// still has room, or credits.
    func holdOnBudget(_ pool: Pool) -> QuotaWindow? {
        let steps = Pool.chain(from: pool, in: pools).filter { $0.budget == pool.budget || $0.id == pool.id }
        return steps.contains { $0.credits != nil } ? nil : hold(steps.flatMap(\.accounts))
    }

    /// The single window for `pool` matching `selection`; the main one when it matches several.
    public func window(for pool: Pool, selection: WindowSelection = .primary) -> QuotaWindow? {
        let resolved = windows(for: pool, selection: selection)
        return selection == .all ? mainWindow(resolved) : resolved.first
    }

    /// How much of the pool's selected window is used now: the members' average, over those with a
    /// known window.
    public func used(_ pool: Pool, window selection: WindowSelection = .primary) -> Double? {
        if selection == .primary {
            let used = pool.accounts.compactMap { quotas[$0].flatMap(mainWindow)?.usedPercent }
            return used.isEmpty ? nil : used.reduce(0, +) / Double(used.count)
        }
        return window(for: pool, selection: selection)?.usedPercent
    }

    /// The share of the pool a day can take from now on and still use up the room by the reset;
    /// with less than a day to go, all the room left.
    public func perDay(_ pool: Pool, window selection: WindowSelection = .primary) -> Double? {
        guard let used = used(pool, window: selection), let reset = resetsAt(pool, window: selection) else { return nil }
        return max(0, 100 - used) / max(1, reset.timeIntervalSince(now) / 86_400)
    }

    /// How far the pool's window has come, from 0 at its start to 1 at the reset.
    public func windowProgress(_ pool: Pool, window selection: WindowSelection = .primary) -> Double? {
        if selection == .primary {
            guard let window = pool.accounts.compactMap({ quotas[$0].flatMap(mainWindow) }).filter({ $0.resetsAt != nil }).min(by: { $0.resetsAt! < $1.resetsAt! }),
                  let reset = window.resetsAt else { return nil }
            return 1 - reset.timeIntervalSince(now) / Double(window.length.seconds)
        }
        return window(for: pool, selection: selection)?.progress(at: now)
    }

    /// How long the pool's soonest resetting window lasts, from start to reset.
    public func windowLength(_ pool: Pool, window selection: WindowSelection = .primary) -> TimeInterval? {
        if selection == .primary {
            return pool.accounts.compactMap { quotas[$0].flatMap(mainWindow) }.filter { $0.resetsAt != nil }
                .min { $0.resetsAt! < $1.resetsAt! }
                .map { Double($0.length.seconds) }
        }
        return window(for: pool, selection: selection).map { Double($0.length.seconds) }
    }

    /// A moment as the clock shows it: "10:01" within a day of now, "Tue 10:01" further out.
    public func moment(_ date: Date) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone)
        return date.timeIntervalSince(now) < 86_400
            ? date.formatted(style.hour().minute())
            : date.formatted(style.weekday(.abbreviated).hour().minute())
    }

    /// The time of day alone: "10:01".
    func clock(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour().minute())
    }

    /// The day's name: "Tue", or "Tuesday" when wide.
    public func weekday(_ date: Date, _ width: Date.FormatStyle.Symbol.Weekday = .abbreviated) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(width))
    }

    /// The day in the calendar: "Tue 4 Mar".
    func date(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.abbreviated).day().month(.abbreviated))
    }

    /// When the pool's windows reset: the earliest member reset.
    public func resetsAt(_ pool: Pool, window selection: WindowSelection = .primary) -> Date? {
        if selection == .primary {
            return pool.accounts.compactMap { quotas[$0].flatMap(mainWindow)?.resetsAt }.min()
        }
        return window(for: pool, selection: selection)?.resetsAt
    }
}

