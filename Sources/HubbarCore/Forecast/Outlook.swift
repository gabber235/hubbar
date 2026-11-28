import Foundation

/// Answers, for every pool, "if the rest goes like my usual days, does this run out, and how much
/// room is left unused at the reset?", from the history store and the live quota windows.
public struct Outlook: Sendable {
    public var pools: [Pool]
    public var accounts: [Account]
    public var quotas: [AccountID: [QuotaWindow]]
    public var settings: [String: Config.AccountSettings]
    public var calendar: Calendar
    /// How many futures to simulate; more gives smoother medians at a linear cost.
    public var paths = 400

    /// How far back demand is learned from.
    public static let lookbackDays = 90
    /// The longest stretch ahead a pool is played out.
    public static let maxHorizon: TimeInterval = 35 * 86_400

    public init(pools: [Pool], accounts: [Account], quotas: [AccountID: [QuotaWindow]], settings: [String: Config.AccountSettings], calendar: Calendar) {
        self.pools = pools
        self.accounts = accounts
        self.quotas = quotas
        self.settings = settings
        self.calendar = calendar
    }

    /// Outlooks by pool id. A pool is missing while hubbar cannot tell yet: no quota window, no
    /// learned dollars per percent for its provider, or no whole day of history.
    public func compute(store: HistoryStore, now: Date) throws -> [String: PoolOutlook] {
        guard let hubStart = try store.span(of: UsageKeeperClient.source)?.lowerBound else { return [:] }
        let localStart = try [store.span(of: "claude-code:"), store.span(of: "codex:")].compactMap { $0?.lowerBound }.min()
        let hourly = try store.hourly(from: now.addingTimeInterval(-Double(Self.lookbackDays) * 86_400), to: now)
        let budgets = try self.budgets(store: store, hubStart: hubStart, now: now)

        var outlooks: [String: PoolOutlook] = [:]
        let overflowTargets = Set(pools.compactMap(\.overflow))
        for root in pools where !overflowTargets.contains(root.id) || isInLoop(root) {
            let chain = Pool.chain(from: root, in: pools).filter { outlooks[$0.id] == nil }
            let members = chain.map { pool in (pool: pool.id, accounts: pool.accounts.compactMap { budgets[$0] }) }
            // The lead account's window sets how far this window has come; without it there is nothing to anchor.
            guard let lead = members.first?.accounts.first else { continue }

            let withLocalLogs = chain.contains(where: \.localLogs)
            let belongs = self.belongs(to: Set(chain.flatMap(\.accounts)), localLogs: withLocalLogs)
            let demand = hourly.filter { belongs($0.account, $0.provider) }.reduce(into: [Date: Double]()) { $0[$1.hour, default: 0] += $1.dollars }
            let historyStart = withLocalLogs ? min(localStart ?? hubStart, hubStart) : hubStart
            let days = TypicalDays(hourly: demand, historyStart: historyStart, now: now, calendar: calendar)
            guard !days.isEmpty else { continue }

            let windowStart = lead.resetsAt.addingTimeInterval(-Double(lead.windowSeconds))
            let spentSoFar = demand.filter { $0.key >= windowStart && $0.key < now }.values.reduce(0, +)
            let horizon = min(members.flatMap(\.accounts).map(\.resetsAt).max()!, now.addingTimeInterval(Self.maxHorizon))
            let futures = days.paths(from: now, to: horizon, count: paths, windowStart: windowStart, spentSoFar: spentSoFar)
            let today = calendar.startOfDay(for: now)
            for (index, var outlook) in PoolSimulation.run(chain: members, demand: futures, calendar: calendar).enumerated() where !outlook.spareAtReset.isEmpty {
                let budgets = members[index].accounts
                // Days past every member's reset belong to the next windows, not this one.
                let lastReset = budgets.map(\.resetsAt).max()!
                outlook.days = outlook.days.filter { $0.start < lastReset }
                let perPercent = budgets.reduce(0) { $0 + $1.dollarsPerPercent }
                let spentToday = try budgets.reduce(0) { $0 + (try store.dollars(account: $1.id, from: today, to: now)) }
                outlook.usedToday = perPercent > 0 ? spentToday / perPercent : 0
                outlooks[outlook.pool] = outlook
            }
        }
        return outlooks
    }

    /// How much every pool has used, in this window, today and on each of the last two weeks, with
    /// what usual days would have used by now. A pool is missing until Usage Keeper has synced.
    public func stats(store: HistoryStore, now: Date) throws -> [String: PoolStats] {
        guard let hubStart = try store.span(of: UsageKeeperClient.source)?.lowerBound else { return [:] }
        let localStart = try [store.span(of: "claude-code:"), store.span(of: "codex:")].compactMap { $0?.lowerBound }.min()
        let today = calendar.startOfDay(for: now)
        let fortnight = calendar.date(byAdding: .day, value: -13, to: today)!
        let hourly = try store.hourly(from: now.addingTimeInterval(-Double(Self.lookbackDays) * 86_400), to: now)
        let budgets = try self.budgets(store: store, hubStart: hubStart, now: now)

        var stats: [String: PoolStats] = [:]
        for pool in pools where !pool.accounts.isEmpty {
            let belongs = self.belongs(to: Set(pool.accounts), localLogs: pool.localLogs)
            let starts = try pool.accounts.compactMap { id -> Date? in
                let window = try quotas[id].flatMap(mainWindow) ?? mainWindow(store.lastKnownWindows(account: id, now: now))
                return window.flatMap { window in window.resetsAt.map { $0.addingTimeInterval(-Double(window.length.seconds)) } }
            }
            let windowStart = starts.min() ?? calendar.date(byAdding: .day, value: -6, to: today)!

            var spent = 0.0, spentToday = 0.0
            var models: [String: Double] = [:]
            for event in try store.events(from: min(windowStart, today), to: now) where belongs(event.account, Provider(model: event.model)) {
                let dollars = event.dollars
                if event.timestamp >= windowStart {
                    spent += dollars
                    models[modelFamily(event.model), default: 0] += dollars
                }
                if event.timestamp >= today { spentToday += dollars }
            }

            let demand = hourly.filter { belongs($0.account, $0.provider) }.reduce(into: [Date: Double]()) { $0[$1.hour, default: 0] += $1.dollars }
            var pastDays: [DaySpend] = []
            var day = fortnight
            while day <= today {
                let next = calendar.date(byAdding: .day, value: 1, to: day)!
                pastDays.append(DaySpend(start: day, dollars: demand.filter { $0.key >= day && $0.key < next }.values.reduce(0, +)))
                day = next
            }

            let historyStart = pool.localLogs ? min(localStart ?? hubStart, hubStart) : hubStart
            let days = TypicalDays(hourly: demand, historyStart: historyStart, now: now, calendar: calendar)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
            var hours: [Date] = []
            var hour = today
            while hour < tomorrow {
                hours.append(hour)
                hour += 3600
            }
            let members = pool.accounts.compactMap { budgets[$0] }
            // A share of the pool only means something when every member's percent is known.
            let perPercent = members.count == pool.accounts.count ? members.reduce(0) { $0 + $1.dollarsPerPercent } : nil
            let unseen = members.reduce(0) { $0 + $1.unseenPerHour } * now.timeIntervalSince(windowStart) / 3600
            stats[pool.id] = PoolStats(
                pool: pool.id,
                windowStart: windowStart,
                spent: spent,
                spentToday: spentToday,
                models: models.map { ModelSpend(model: $0.key, dollars: $0.value) }.sorted { $0.dollars > $1.dollars },
                pastDays: pastDays,
                usualToday: days.isEmpty ? nil : days.usual(from: today, to: now),
                todayHours: hours.filter { $0 < now }.map { demand[$0] ?? 0 },
                usualHours: days.isEmpty ? [] : hours.map { days.usual(from: $0, to: $0 + 3600) },
                dollarsPerPercent: perPercent,
                usualUsed: days.isEmpty || starts.isEmpty ? nil : perPercent.map { $0 > 0 ? (days.usual(from: windowStart, to: now) + unseen) / $0 : 0 }
            )
        }
        return stats
    }

    /// Whether an hour's or a request's use counts toward a set of accounts: it was served by one
    /// of them, or it comes from the local logs (which know no account) on one of their providers.
    private func belongs(to members: Set<AccountID>, localLogs: Bool) -> (AccountID?, Provider) -> Bool {
        let providers = Set(accounts.filter { members.contains($0.id) }.map(\.provider))
        return { account, provider in account.map(members.contains) ?? (localLogs && providers.contains(provider)) }
    }

    /// A pool every other pool overflows into still needs a run of its own when the overflows form a loop.
    private func isInLoop(_ pool: Pool) -> Bool {
        Pool.chain(from: pool, in: pools).last?.overflow == pool.id
    }

    /// Each account's room in its main window, with dollars per percent learned from accounts the
    /// hub sees fully and lent to the others on the same provider and window length.
    private func budgets(store: HistoryStore, hubStart: Date, now: Date) throws -> [AccountID: AccountBudget] {
        struct Known {
            let account: Account
            let window: QuotaWindow
            let samples: [QuotaSample]
            let outside: Bool
        }
        var known: [Known] = []
        for account in accounts {
            let stored = try store.quotaSamples(account: account.id)
            // Providers sometimes refuse the quota query for a while (rate limits); the latest
            // reading of a window that has not reset yet still holds until then.
            let lastKnown = try mainWindow(store.lastKnownWindows(account: account.id, now: now))
            guard let window = quotas[account.id].flatMap(mainWindow) ?? lastKnown else { continue }
            let samples = stored.filter { $0.window.length == window.length }
            known.append(Known(account: account, window: window, samples: samples, outside: settings[account.id.rawValue]?.usedOutsideHub == true))
        }

        func spent(_ id: AccountID) -> (Date, Date) -> Double {
            { (try? store.dollars(account: id, from: $0, to: $1)) ?? 0 }
        }
        var learned: [AccountID: Double] = [:]
        for item in known where !item.outside {
            learned[item.account.id] = Calibration.dollarsPerPercent(samples: item.samples, historyStart: hubStart, spent: spent(item.account.id))
        }

        var budgets: [AccountID: AccountBudget] = [:]
        for item in known {
            let peers = known.filter { $0.account.provider == item.account.provider && $0.window.length == item.window.length }.compactMap { learned[$0.account.id] }
            guard let rate = learned[item.account.id] ?? (peers.isEmpty ? nil : peers.reduce(0, +) / Double(peers.count)) else { continue }
            let unseen = item.outside
                ? Calibration.unseenPerHour(samples: item.samples, historyStart: hubStart, dollarsPerPercent: rate, spent: spent(item.account.id)) ?? 0
                : 0
            budgets[item.account.id] = AccountBudget(
                id: item.account.id,
                usedPercent: item.window.usedPercent,
                // A window with no use yet starts with the next request; count it as starting now.
                resetsAt: item.window.resetsAt ?? now.addingTimeInterval(Double(item.window.length.seconds)),
                windowSeconds: item.window.length.seconds,
                dollarsPerPercent: rate,
                unseenPerHour: unseen
            )
        }
        return budgets
    }
}
