import Foundation

/// Answers, for every pool, "if the rest goes like my usual days, does this run out, and how much
/// room is left unused at the reset?", from the history store and the live quota windows.
///
/// Pools backed by request logs (Usage Keeper / local logs) calibrate dollars-per-percent against
/// quota samples. Pools without request logs (such as Antigravity CLI, or a hub without Usage
/// Keeper) fall back to self-bookkeeping: hourly percent deltas derived directly from stored quota
/// readings, fed into the exact same `TypicalDays` + `PoolSimulation` engine.
public struct Outlook: Sendable {
    public var pools: [Pool]
    public var accounts: [Account]
    public var quotas: [AccountID: [QuotaWindow]]
    public var settings: [String: Config.AccountSettings]
    /// Remaining dollars per credits source, for budgets that end in credits.
    public var credits: [String: Double] = [:]
    /// Dollars each credits source reports spent today, by the day the provider keeps (often UTC).
    public var creditsSpentToday: [String: Double] = [:]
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
    /// learned dollars per percent or quota-sample history for its accounts, or no whole day of history.
    public func compute(store: HistoryStore, now: Date) throws -> [String: PoolOutlook] {
        let hubStart = try store.span(of: UsageKeeperClient.source)?.lowerBound
        let localStart = try [store.span(of: "claude-code:"), store.span(of: "codex:")].compactMap { $0?.lowerBound }.min()
        let lookbackStart = now.addingTimeInterval(-Double(Self.lookbackDays) * 86_400)
        let hourly = hubStart != nil ? try store.hourly(from: lookbackStart, to: now) : []
        let eventBudgets = try hubStart.map { try self.budgets(store: store, hubStart: $0, now: now) } ?? [:]
        let selfBudgets = try selfBookkeptBudgets(store: store, now: now)

        var outlooks: [String: PoolOutlook] = [:]
        // Chains learned from request logs play out once every chain is known, so chains that end
        // in the same credits balance can share it.
        var plays: [(chain: PoolSimulation.Chain, demand: DemandPaths, horizon: Date)] = []
        var planned: Set<String> = []
        let overflowTargets = Set(pools.compactMap(\.overflow))
        for root in pools where !overflowTargets.contains(root.id) || isInLoop(root) {
            let chain = Pool.chain(from: root, in: pools).filter { outlooks[$0.id] == nil && !planned.contains($0.id) }
            let eventMembers = chain.map { pool in (pool: pool.id, accounts: pool.accounts.compactMap { eventBudgets[$0] } + creditsBudget(pool)) }

            if let hubStart, let lead = eventMembers.first?.accounts.first, lead.resets {
                let withLocalLogs = chain.contains(where: \.localLogs)
                let belongs = self.belongs(to: Set(chain.flatMap(\.accounts)), localLogs: withLocalLogs)
                let demand = hourly.filter { belongs($0.account, $0.provider) }.reduce(into: [Date: Double]()) { $0[$1.hour, default: 0] += $1.dollars }
                let historyStart = withLocalLogs ? min(localStart ?? hubStart, hubStart) : hubStart
                let days = TypicalDays(hourly: demand, historyStart: historyStart, now: now, calendar: calendar)
                guard !days.isEmpty else { continue }

                let windowStart = lead.resetsAt.addingTimeInterval(-Double(lead.windowSeconds))
                let spentSoFar = demand.filter { $0.key >= windowStart && $0.key < now }.values.reduce(0, +)
                let horizon = min(eventMembers.flatMap(\.accounts).filter(\.resets).map(\.resetsAt).max()!, now.addingTimeInterval(Self.maxHorizon))
                let futures = days.paths(from: now, to: horizon, count: paths, windowStart: windowStart, spentSoFar: spentSoFar)
                plays.append((eventMembers, futures, horizon))
                planned.formUnion(eventMembers.filter { !$0.accounts.isEmpty }.map(\.pool))
            } else {
                // Self-bookkeeping path: derive hourly percent deltas directly from stored quota samples.
                let selfMembers = chain.map { pool in (pool: pool.id, accounts: pool.accounts.compactMap { selfBudgets[$0] }) }
                guard let lead = selfMembers.first?.accounts.first else { continue }

                var demand: [Date: Double] = [:]
                var earliestSample: Date?
                for account in selfMembers.flatMap(\.accounts) {
                    let samples = try store.quotaSamples(account: account.id)
                    let length = WindowLength.seconds(account.windowSeconds)
                    let relevant = samples.filter { $0.window.length == length }
                    if let first = relevant.first?.observedAt {
                        earliestSample = earliestSample.map { min($0, first) } ?? first
                    }
                    let deltas = QuotaBookkeeper.hourlyPercentDeltas(samples: relevant, windowLength: length, from: lookbackStart, to: now, calendar: calendar)
                    for (hour, value) in deltas { demand[hour, default: 0] += value }
                }
                guard let historyStart = earliestSample else { continue }

                let days = TypicalDays(hourly: demand, historyStart: historyStart, now: now, calendar: calendar)
                guard !days.isEmpty else { continue }

                let windowStart = lead.resetsAt.addingTimeInterval(-Double(lead.windowSeconds))
                let spentSoFar = demand.filter { $0.key >= windowStart && $0.key < now }.values.reduce(0, +)
                let horizon = min(selfMembers.flatMap(\.accounts).map(\.resetsAt).max()!, now.addingTimeInterval(Self.maxHorizon))
                let futures = days.paths(from: now, to: horizon, count: paths, windowStart: windowStart, spentSoFar: spentSoFar)
                let today = calendar.startOfDay(for: now)
                for (index, var outlook) in PoolSimulation.run(chain: selfMembers, demand: futures, calendar: calendar).enumerated() where !outlook.spareAtReset.isEmpty {
                    let budgets = selfMembers[index].accounts
                    let lastReset = budgets.map(\.resetsAt).max()!
                    outlook.days = outlook.days.filter { $0.start < lastReset }
                    let perPercent = budgets.reduce(0) { $0 + $1.dollarsPerPercent }
                    tellDemand(of: futures, to: index, in: selfMembers.map(\.accounts), now: now, telling: &outlook)
                    var usedToday = 0.0
                    for budget in budgets {
                        let samples = try store.quotaSamples(account: budget.id)
                        usedToday += QuotaBookkeeper.percentConsumed(samples: samples, windowLength: .seconds(budget.windowSeconds), from: today, to: now)
                    }
                    outlook.usedToday = perPercent > 0 ? usedToday / perPercent : 0
                    outlooks[outlook.pool] = outlook
                }
            }
        }

        let today = calendar.startOfDay(for: now)
        // Credits know no requests in the history; their provider says what they spent today.
        let creditsToday = Dictionary(uniqueKeysWithValues: creditsSpentToday.map { (Pool.creditsAccount($0.key), $0.value) })
        for group in Self.sharingCredits(plays.map(\.chain)) {
            let results = PoolSimulation.run(together: group.map { (plays[$0].chain, plays[$0].demand) }, calendar: calendar)
            for (play, chainOutlooks) in zip(group, results) {
                for (index, var outlook) in chainOutlooks.enumerated() where !outlook.spareAtReset.isEmpty {
                    let budgets = plays[play].chain[index].accounts
                    let lastReset = budgets.filter(\.resets).map(\.resetsAt).max() ?? plays[play].horizon
                    outlook.days = outlook.days.filter { $0.start < lastReset }
                    let perPercent = budgets.reduce(0) { $0 + $1.dollarsPerPercent }
                    tellDemand(of: plays[play].demand, to: index, in: plays[play].chain.map(\.accounts), now: now, telling: &outlook)
                    let spentToday = try budgets.reduce(0) { $0 + (try creditsToday[$1.id] ?? store.dollars(account: $1.id, from: today, to: now)) }
                    outlook.usedToday = perPercent > 0 ? spentToday / perPercent : 0
                    outlooks[outlook.pool] = outlook
                }
            }
        }
        return outlooks
    }

    /// Adds to each day ahead what it usually asks for, whether the pool still has that or not, up
    /// to its first reset. A pool further down the chain is asked only until one before it has room.
    private func tellDemand(of futures: DemandPaths, to member: Int, in chain: [[AccountBudget]], now: Date, telling outlook: inout PoolOutlook) {
        let perPercent = chain[member].reduce(0) { $0 + $1.dollarsPerPercent }
        guard perPercent > 0, !futures.paths.isEmpty, let reset = chain[member].filter(\.resets).map(\.resetsAt).min() else { return }
        let roomAgain = chain[..<member].joined().map { max($0.usedPercent >= 100 ? $0.resetsAt : now, $0.blockedUntil ?? now) }.min() ?? .distantFuture
        guard roomAgain > now else { return }
        var asked: [Date: Double] = [:]
        for (index, slot) in futures.slots.enumerated() where slot < min(reset, roomAgain) {
            asked[calendar.startOfDay(for: slot), default: 0] += futures.paths.reduce(0) { $0 + $1[index] } / Double(futures.paths.count)
        }
        for index in outlook.days.indices where outlook.days[index].start < reset {
            outlook.days[index].wantedPercent = (asked[calendar.startOfDay(for: outlook.days[index].start)] ?? 0) / perPercent
        }
    }

    /// The chains, by index, in groups that play out together: chains that end in one credits
    /// balance are in one group, so the balance counts once.
    static func sharingCredits(_ chains: [PoolSimulation.Chain]) -> [[Int]] {
        var groups: [(credits: Set<AccountID>, chains: [Int])] = []
        for (index, chain) in chains.enumerated() {
            var group = (credits: Set(chain.flatMap(\.accounts).filter { !$0.resets }.map(\.id)), chains: [index])
            for other in groups.indices.reversed() where !groups[other].credits.isDisjoint(with: group.credits) {
                group.credits.formUnion(groups[other].credits)
                group.chains = groups[other].chains + group.chains
                groups.remove(at: other)
            }
            groups.append(group)
        }
        return groups.map { $0.chains.sorted() }
    }

    /// How much every pool has used, in this window, today and on each of the last two weeks, with
    /// what usual days would have used by now. Supports both Usage Keeper event history and
    /// self-bookkept quota-sample history.
    public func stats(store: HistoryStore, now: Date) throws -> [String: PoolStats] {
        let hubStart = try store.span(of: UsageKeeperClient.source)?.lowerBound
        let localStart = try [store.span(of: "claude-code:"), store.span(of: "codex:")].compactMap { $0?.lowerBound }.min()
        let today = calendar.startOfDay(for: now)
        let fortnight = calendar.date(byAdding: .day, value: -13, to: today)!
        let lookbackStart = now.addingTimeInterval(-Double(Self.lookbackDays) * 86_400)
        let hourly = hubStart != nil ? try store.hourly(from: lookbackStart, to: now) : []
        let eventBudgets = try hubStart.map { try self.budgets(store: store, hubStart: $0, now: now) } ?? [:]
        let selfBudgets = try selfBookkeptBudgets(store: store, now: now)

        var stats: [String: PoolStats] = [:]
        for pool in pools where !pool.accounts.isEmpty {
            let starts = try pool.accounts.compactMap { id -> Date? in
                let window = try mainWindow(currentLimits(id, store: store, now: now))
                return window.flatMap { window in window.resetsAt.map { $0.addingTimeInterval(-Double(window.length.seconds)) } }
            }
            let windowStart = starts.min() ?? calendar.date(byAdding: .day, value: -6, to: today)!

            let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
            var hours: [Date] = []
            var hour = today
            while hour < tomorrow {
                hours.append(hour)
                hour += 3600
            }

            let belongs = self.belongs(to: Set(pool.accounts), localLogs: pool.localLogs)
            let eventDemand = hubStart != nil
                ? hourly.filter { belongs($0.account, $0.provider) }.reduce(into: [Date: Double]()) { $0[$1.hour, default: 0] += $1.dollars }
                : [:]
            let eventMembers = pool.accounts.compactMap { eventBudgets[$0] }
            let useEventPath = hubStart != nil && (!eventDemand.isEmpty || !eventMembers.isEmpty || selfBudgets.isEmpty)

            if let hubStart, useEventPath {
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

                var pastDays: [DaySpend] = []
                var day = fortnight
                while day <= today {
                    let next = calendar.date(byAdding: .day, value: 1, to: day)!
                    pastDays.append(DaySpend(start: day, dollars: eventDemand.filter { $0.key >= day && $0.key < next }.values.reduce(0, +)))
                    day = next
                }

                let historyStart = pool.localLogs ? min(localStart ?? hubStart, hubStart) : hubStart
                let days = TypicalDays(hourly: eventDemand, historyStart: historyStart, now: now, calendar: calendar)
                // A share of the pool only means something when every member's percent is known.
                let perPercent = eventMembers.count == pool.accounts.count ? eventMembers.reduce(0) { $0 + $1.dollarsPerPercent } : nil
                let unseen = eventMembers.reduce(0) { $0 + $1.unseenPerHour } * now.timeIntervalSince(windowStart) / 3600
                stats[pool.id] = PoolStats(
                    pool: pool.id,
                    windowStart: windowStart,
                    spent: spent,
                    spentToday: spentToday,
                    models: models.map { ModelSpend(model: $0.key, dollars: $0.value) }.sorted { $0.dollars > $1.dollars },
                    pastDays: pastDays,
                    usualToday: days.isEmpty ? nil : days.usual(from: today, to: now),
                    todayHours: hours.filter { $0 < now }.map { eventDemand[$0] ?? 0 },
                    usualHours: days.isEmpty ? [] : hours.map { days.usual(from: $0, to: $0 + 3600) },
                    dollarsPerPercent: perPercent,
                    usualUsed: days.isEmpty || starts.isEmpty ? nil : perPercent.map { $0 > 0 ? (days.usual(from: windowStart, to: now) + unseen) / $0 : 0 },
                    hasDollarSpend: true
                )
            } else {
                // Self-bookkeeping stats: tracked in percent-of-window units from stored quota samples.
                let selfMembers = pool.accounts.compactMap { selfBudgets[$0] }
                guard !selfMembers.isEmpty else { continue }

                var demand: [Date: Double] = [:]
                var spent = 0.0
                var spentToday = 0.0
                var earliestSample: Date?
                var sampleCount = 0

                for member in selfMembers {
                    let length = WindowLength.seconds(member.windowSeconds)
                    let samples = try store.quotaSamples(account: member.id).filter { $0.window.length == length }
                    sampleCount += samples.count
                    if let first = samples.first?.observedAt {
                        earliestSample = earliestSample.map { min($0, first) } ?? first
                    }
                    let deltas = QuotaBookkeeper.hourlyPercentDeltas(samples: samples, windowLength: length, from: lookbackStart, to: now, calendar: calendar)
                    for (slot, value) in deltas { demand[slot, default: 0] += value }
                    spent += QuotaBookkeeper.percentConsumed(samples: samples, windowLength: length, from: windowStart, to: now)
                    spentToday += QuotaBookkeeper.percentConsumed(samples: samples, windowLength: length, from: today, to: now)
                }
                guard sampleCount >= 2, let historyStart = earliestSample else { continue }

                var pastDays: [DaySpend] = []
                var day = fortnight
                while day <= today {
                    let next = calendar.date(byAdding: .day, value: 1, to: day)!
                    pastDays.append(DaySpend(start: day, dollars: demand.filter { $0.key >= day && $0.key < next }.values.reduce(0, +)))
                    day = next
                }

                let days = TypicalDays(hourly: demand, historyStart: historyStart, now: now, calendar: calendar)
                let perPercent = selfMembers.count == pool.accounts.count ? Double(selfMembers.count) : nil
                stats[pool.id] = PoolStats(
                    pool: pool.id,
                    windowStart: windowStart,
                    spent: spent,
                    spentToday: spentToday,
                    models: [],
                    pastDays: pastDays,
                    usualToday: days.isEmpty ? nil : days.usual(from: today, to: now),
                    todayHours: hours.filter { $0 < now }.map { demand[$0] ?? 0 },
                    usualHours: days.isEmpty ? [] : hours.map { days.usual(from: $0, to: $0 + 3600) },
                    dollarsPerPercent: perPercent,
                    usualUsed: days.isEmpty || starts.isEmpty ? nil : perPercent.map { $0 > 0 ? days.usual(from: windowStart, to: now) / $0 : 0 },
                    hasDollarSpend: false
                )
            }
        }
        return stats
    }

    /// A credits step's balance as the simulation sees it: dollars that never reset, where a
    /// percent is a hundredth of the balance. Credits only count where use is known in dollars.
    private func creditsBudget(_ pool: Pool) -> [AccountBudget] {
        guard let source = pool.credits, let balance = credits[source], balance > 0 else { return [] }
        return [AccountBudget(id: Pool.creditsAccount(source), usedPercent: 0, resetsAt: .distantFuture, windowSeconds: 0, dollarsPerPercent: balance / 100)]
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

    /// The account's limits as last read. Providers sometimes refuse the quota query for a while
    /// (rate limits); the latest reading of a window that has not reset yet still holds until then.
    private func currentLimits(_ id: AccountID, store: HistoryStore, now: Date) throws -> [QuotaWindow] {
        if let live = quotas[id], mainWindow(live) != nil { return live }
        return try store.lastKnownWindows(account: id, now: now)
    }

    /// Budgets for accounts tracked purely via self-bookkept quota samples (`dollarsPerPercent = 1.0`,
    /// where 1 demand unit equals 1% of the account's main window).
    private func selfBookkeptBudgets(store: HistoryStore, now: Date) throws -> [AccountID: AccountBudget] {
        var result: [AccountID: AccountBudget] = [:]
        for account in accounts {
            let limits = try currentLimits(account.id, store: store, now: now)
            guard let window = mainWindow(limits) else { continue }
            let samples = try store.quotaSamples(account: account.id).filter { $0.window.length == window.length }
            guard samples.count >= 2 else { continue }
            result[account.id] = AccountBudget(
                id: account.id,
                usedPercent: window.usedPercent,
                resetsAt: window.resetsAt ?? now.addingTimeInterval(Double(window.length.seconds)),
                windowSeconds: window.length.seconds,
                dollarsPerPercent: 1.0,
                unseenPerHour: 0,
                blockedUntil: LimitHold.blockedUntil(limits, now: now)
            )
        }
        return result
    }

    /// Each account's room in its main window, with dollars per percent learned from accounts the
    /// hub sees fully and lent to the others on the same provider and window length.
    private func budgets(store: HistoryStore, hubStart: Date, now: Date) throws -> [AccountID: AccountBudget] {
        struct Known {
            let account: Account
            let window: QuotaWindow
            let samples: [QuotaSample]
            let outside: Bool
            let blockedUntil: Date?
        }
        var known: [Known] = []
        for account in accounts {
            let stored = try store.quotaSamples(account: account.id)
            let limits = try currentLimits(account.id, store: store, now: now)
            guard let window = mainWindow(limits) else { continue }
            let samples = stored.filter { $0.window.length == window.length }
            known.append(Known(account: account, window: window, samples: samples, outside: settings[account.id.rawValue]?.usedOutsideHub == true, blockedUntil: LimitHold.blockedUntil(limits, now: now)))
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
                unseenPerHour: unseen,
                blockedUntil: item.blockedUntil
            )
        }
        return budgets
    }
}

extension AccountBudget {
    /// Whether the room comes back at a reset; credits never do.
    var resets: Bool { resetsAt != .distantFuture }
}
