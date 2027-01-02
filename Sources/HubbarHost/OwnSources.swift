import Foundation
import HubbarCore
import HubbarProgram

/// What hubbar itself read, kept and worked out, as sources a program can ask for like any other:
/// so a program can show your budgets, or do its own sums over the same history.
public struct OwnSources: Sendable {
    /// What the engine holds at one moment.
    public struct Now: Sendable {
        let at: Date
        let readings: HubbarEngine.Readings
        let outlooks: [String: PoolOutlook]
        let stats: [String: PoolStats]

        public init(at: Date, readings: HubbarEngine.Readings, outlooks: [String: PoolOutlook] = [:], stats: [String: PoolStats] = [:]) {
            self.at = at
            self.readings = readings
            self.outlooks = outlooks
            self.stats = stats
        }
    }

    static let names = [
        (name: "budgets", about: "your budgets: used, resets, accounts, spending and forecast"),
        (name: "credits", about: "your prepaid balances: what is left, spent and burnt a day"),
        (name: "usage", about: "per account the last 8 weeks, each day with the percent of its limit used in each of 24 hours"),
        (name: "work", about: "what your agents work on, on this Mac and your machines: what runs, what each piece of the past two weeks cost and when, and how fast that goes now"),
        (name: "machine-history", about: "per machine the last 6 hours of cpu, memory and gpu, in steps of 5 minutes"),
    ]

    /// How far back `usage` goes.
    private static let days = 56

    private let now: @MainActor @Sendable () -> Now?
    private let machinesAnswered: @MainActor @Sendable () async -> Void
    private let history: @MainActor @Sendable () -> HistoryStore?
    private let threads: T3Threads
    private let calendar: Calendar

    /// `machinesAnswered` comes back once each machine was heard, or can't be.
    public init(
        calendar: Calendar = .autoupdatingCurrent, threads: T3Threads = T3Threads(), now: @escaping @MainActor @Sendable () -> Now?,
        machinesAnswered: @escaping @MainActor @Sendable () async -> Void = {}, history: @escaping @MainActor @Sendable () -> HistoryStore?
    ) {
        self.calendar = calendar
        self.threads = threads
        self.now = now
        self.machinesAnswered = machinesAnswered
        self.history = history
    }

    /// What `engine` reads and keeps.
    @MainActor public init(_ engine: HubbarEngine) {
        self.init(
            now: { [weak engine] in engine.map { .init(at: Date(), readings: $0.readings, outlooks: $0.outlooks, stats: $0.stats) } },
            machinesAnswered: { [weak engine] in await engine?.machinesAnswered() },
            history: { [weak engine] in engine?.history }
        )
    }

    func read(_ name: String) async throws -> JSON {
        // A program that asks every few minutes would go without a machine for that long.
        if name == "work" || name == "machine-history" { await machinesAnswered() }
        guard let now = await now() else { throw ConnectionProblem("hubbar has not read anything yet") }
        switch name {
        case "budgets": return Self.budgets(now)
        case "credits": return Self.credits(now)
        case "machine-history": return Self.machines(now)
        default:
            guard let history = await history() else { throw ConnectionProblem("hubbar's history can't be opened") }
            return try name == "work" ? work(now, history) : usage(now, history)
        }
    }

    // MARK: Budgets

    private static func budgets(_ now: Now) -> JSON {
        let accounts = Dictionary(now.readings.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let labels = labels(now.readings.accounts)
        let names = Dictionary(now.readings.pools.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let led = now.readings.pools.filter(\.leadsItsBudget)
        return .object(named(led.enumerated().map { place, pool in
            // A budget is all its steps: their accounts are its accounts.
            let steps = Pool.chain(from: pool, in: now.readings.pools).filter { $0.budget == pool.budget || $0.id == pool.id }
            let resets = SavedResets.adding(steps.flatMap(\.accounts).compactMap { now.readings.savedResets[$0] })
            var fields: [String: JSON?] = [
                "id": .text(pool.id),
                // In the person's order, which names alone would lose.
                "place": .number(Double(place)),
                "provider": shared(pool.accounts.map { accounts[$0]?.provider.displayName }).map(JSON.text),
                "plan": pool.accounts.count == 1 ? pool.accounts.first.flatMap { now.readings.plans[$0] }.map(JSON.text) : nil,
                "short": .text(pool.short),
                "overflow": pool.overflow.flatMap { names[$0] }.map(JSON.text),
                "in_use": .flag(steps.contains { step in now.readings.busy.map(step.accounts.contains) ?? false }),
                "limits": limits(QuotaWindow.averaged(pool.accounts.map { now.readings.quotas[$0] ?? [] })),
                "held_by": LimitHold.holding(steps.flatMap(\.accounts).map { now.readings.quotas[$0] ?? [] }, at: now.at).map { .text($0.kind.label) },
                "saved_resets": resets.map { .number(Double($0.count)) },
                "saved_resets_expire_at": resets?.soonestExpiry.map(time),
                "accounts": .object(Dictionary(uniqueKeysWithValues: steps.flatMap(\.accounts).compactMap { id in
                    accounts[id].map { (labels[id] ?? $0.label, account($0, now)) }
                })),
            ]
            if let outlook = now.outlooks[pool.id] { fields["forecast"] = forecast(outlook) }
            if let stats = now.stats[pool.id] { fields["spending"] = spending(stats) }
            return (pool.name, pool.id, object(fields))
        }))
    }

    private static func account(_ account: Account, _ now: Now) -> JSON {
        let resets = now.readings.savedResets[account.id], credits = now.readings.spareCredits[account.id]
        return object([
            "provider": .text(account.provider.displayName),
            "plan": now.readings.plans[account.id].map(JSON.text),
            "in_use": .flag(now.readings.busy == account.id),
            "limits": limits(now.readings.quotas[account.id] ?? []),
            "saved_resets": resets.map { .number(Double($0.count)) },
            "saved_resets_expire_at": resets?.soonestExpiry.map(time),
            "credits": credits.flatMap(\.balance).map(JSON.number),
            "credits_unlimited": credits.map { .flag($0.balance == nil) },
        ])
    }

    /// Under "main" once more the limit that budgets the account, whatever it is called.
    private static func limits(_ windows: [QuotaWindow]) -> JSON {
        func fields(_ window: QuotaWindow) -> JSON {
            object(["name": .text(window.kind.label), "used": .number(window.usedPercent), "resets_at": window.resetsAt.map(time), "seconds": .number(Double(window.length.seconds))])
        }
        var limits = Dictionary(windows.map { ($0.kind.label, fields($0)) }, uniquingKeysWith: { first, _ in first })
        limits["main"] = mainWindow(windows).map(fields)
        return .object(limits)
    }

    private static func forecast(_ outlook: PoolOutlook) -> JSON {
        object([
            "run_out_chance": .number(outlook.runOutChance * 100),
            "runs_out_at": outlook.runsOutAt.map(time),
            "spare": .number(outlook.spare),
            "used_today": .number(outlook.usedToday),
            "days": .list(outlook.days.map { object(["start": time($0.start), "usual": .number($0.usualPercent), "wanted": $0.wantedPercent.map(JSON.number)]) }),
        ])
    }

    private static func spending(_ stats: PoolStats) -> JSON {
        object([
            "since": time(stats.windowStart),
            "in_dollars": .flag(stats.hasDollarSpend),
            "window": .number(stats.spent),
            "today": .number(stats.spentToday),
            "usual_today": stats.usualToday.map(JSON.number),
            "usual_used": stats.usualUsed.map(JSON.number),
            "dollars_per_percent": stats.dollarsPerPercent.map(JSON.number),
            "days": .list(stats.pastDays.map { .object(["start": time($0.start), "amount": .number($0.dollars)]) }),
            "today_hours": .list(stats.todayHours.map(JSON.number)),
            "usual_hours": .list(stats.usualHours.map(JSON.number)),
            "models": .list(stats.models.map { .object(["name": .text($0.model), "amount": .number($0.dollars)]) }),
        ])
    }

    // MARK: The others

    private static func credits(_ now: Now) -> JSON {
        .object(named(now.readings.credits.map { credit in
            let problem: JSON? = if case let .failed(words) = now.readings.health[credit.sourceID] { .text(words) } else { nil }
            return (credit.name, credit.sourceID, object([
                "id": .text(credit.sourceID),
                "provider": .text(credit.provider.displayName),
                "read_at": time(credit.observedAt),
                "problem": problem,
                "left": credit.remainingDollars.map(JSON.number),
                "bought": credit.totalPurchasedDollars.map(JSON.number),
                "today": .number(credit.spentTodayDollars),
                "month": .number(credit.spent30dDollars),
                "burn": credit.dailyBurnRate.map(JSON.number),
                "days_left": credit.runwayDays.map(JSON.number),
                "runs_out_at": credit.runsOutAt.map(time),
                "days": .list(credit.dailySpend.map { .object(["start": time($0.start), "amount": .number($0.dollars)]) }),
                "parts": .list(credit.breakdown.map { .object(["kind": .text($0.category.rawValue), "name": .text($0.label), "amount": .number($0.dollars)]) }),
            ]))
        }))
    }

    private static func machines(_ now: Now) -> JSON {
        .object(named(now.readings.machines.map { machine in
            (machine.name, machine.id, .list(steps(of: machine.history)))
        }))
    }

    /// The averages over every 5 minutes. All readings would be the bulk of every recording.
    private static func steps(of samples: [MachineSample]) -> [JSON] {
        let step = 300.0
        let found = Dictionary(grouping: samples) { ($0.observedAt.timeIntervalSince1970 / step).rounded(.down) * step }
        func average(_ samples: [MachineSample], _ value: (MachineSample) -> Double?) -> JSON? {
            let told = samples.compactMap(value)
            return told.isEmpty ? nil : .number((told.reduce(0, +) / Double(told.count) * 10).rounded() / 10)
        }
        return found.sorted { $0.key < $1.key }.map { at, samples in
            object(["at": .number(at), "cpu": average(samples, \.cpuPercent), "memory": average(samples, \.memoryPercent), "gpu": average(samples, \.gpuPercent)])
        }
    }

    private func usage(_ now: Now, _ store: HistoryStore) throws -> JSON {
        let today = calendar.startOfDay(for: now.at), labels = Self.labels(now.readings.accounts)
        guard let first = calendar.date(byAdding: .day, value: -Self.days, to: today) else { throw ConnectionProblem("the calendar can't count back") }
        return try .object(Dictionary(uniqueKeysWithValues: now.readings.accounts.compactMap { account in
            guard let main = mainWindow(now.readings.quotas[account.id] ?? []) else { return nil }
            let samples = try store.quotaSamples(account: account.id)
            // A day only half seen would read as a quiet one.
            guard let seen = samples.first(where: { $0.window.length == main.length })?.observedAt else { return nil }
            let hourly = QuotaBookkeeper.hourlyPercentDeltas(samples: samples, windowLength: main.length, from: max(first, seen), to: now.at, calendar: calendar)
            var days: [JSON] = [], day = first
            while day <= today, let next = calendar.date(byAdding: .day, value: 1, to: day) {
                defer { day = next }
                guard seen <= day || day == today else { continue }
                var hours = [Double](repeating: 0, count: 24)
                for (hour, percent) in hourly where hour >= day && hour < next { hours[calendar.component(.hour, from: hour)] += percent }
                days.append(.object([
                    "start": Self.time(day), "weekday": .number(Double((calendar.component(.weekday, from: day) + 5) % 7 + 1)), "whole": .flag(day < today),
                    "used": .number(hours.reduce(0, +)), "hours": .list(hours.map(JSON.number)),
                ]))
            }
            return (labels[account.id] ?? account.label, .object(["limit": .text(main.kind.label), "days": .list(days)]))
        }))
    }

    // MARK: Work

    /// How far back runs are looked at, to learn what they cost, and how long a piece of work is told.
    private static let learnedDays = 21.0, toldDays = 14.0
    private static let mostPieces = 80
    /// How many of those that took most in a week are told of each provider.
    private static let mostTold = 12
    /// Less than this is a question asked in passing, not a piece of work.
    private static let leastDollars = 0.05

    private func work(_ now: Now, _ store: HistoryStore) throws -> JSON {
        let since = now.at.addingTimeInterval(-Self.learnedDays * 86_400)
        let elsewhere = now.readings.machines.flatMap { machine in
            machine.runs.map { run in
                var run = run
                run.machine = machine.name
                return run
            }
        }
        var runs: [WorkRun] = []
        do { runs = try threads.runs(since: since) } catch {
            if error == .unreadable { throw ConnectionProblem("T3 Code's threads can't be read") }
            if elsewhere.isEmpty { throw ConnectionProblem("T3 Code keeps no threads on this Mac or your machines") }
        }
        // This Mac can be one of the machines too. It then tells the same runs again, and goes by that name.
        var seen = Set(runs.map(\.id))
        let here = elsewhere.first { seen.contains($0.id) }?.machine
        for index in runs.indices { runs[index].machine = here }
        runs += elsewhere.filter { seen.insert($0.id).inserted }
        // Without it only what waits goes missing.
        let waits = ((try? threads.waiting()) ?? []).map { ($0, here) } + now.readings.machines.flatMap { machine in machine.waiting.map { ($0, machine.name) } }
        // A machine's own agents tell exactly what each of its threads took.
        let requests = Dictionary(now.readings.machines.compactMap { machine in machine.requests.map { (machine.name, $0) } }, uniquingKeysWith: { first, _ in first })
        let ledger = try WorkLedger(runs: runs, charges: store.charges(from: since, to: now.at), requests: requests, now: now.at)
        let told = ledger.pieces.filter { ($0.last >= now.at.addingTimeInterval(-Self.toldDays * 86_400) && $0.dollars.values.reduce(0, +) >= Self.leastDollars) || $0.isRunning }
        return try .object([
            "providers": .object(Dictionary(Set(ledger.together.keys).union(ledger.running.map(\.run.provider)).map { provider in
                let sum = ledger.together[provider] ?? WorkLedger.Together()
                return (provider.displayName, .object([
                    "running": .number(Double(ledger.running.count { $0.run.provider == provider })),
                    "pace": .number(sum.pace), "next_hour": .number(sum.nextHour), "week": .number(sum.week.total),
                    "most": .list(ledger.pieces.filter { $0.week[provider] ?? 0 >= Self.leastDollars }.sorted { ($0.week[provider] ?? 0, $0.id) > ($1.week[provider] ?? 0, $1.id) }.prefix(Self.mostTold).map { piece in
                        Self.object(["id": .text(piece.id), "title": .text(piece.title), "project": piece.project.map(JSON.text), "machine": piece.machine.map(JSON.text), "dollars": piece.week[provider].map(JSON.number)])
                    }),
                    "elsewhere": .number(sum.elsewhere * 100), "divided": .number(sum.divided * 100),
                    "kinds": .list([("Cache writes", sum.week.cacheWrite), ("Cache reads", sum.week.cacheRead), ("Output", sum.week.output), ("New input", sum.week.input), ("Web searches", sum.week.searches)].map { .object(["name": .text($0), "dollars": .number($1)]) }),
                ]))
            }, uniquingKeysWith: { first, _ in first })),
            "running": .list(ledger.running.map { one in
                Self.object([
                    "piece": .text(one.run.piece), "title": .text(one.run.title), "project": one.run.project.map(JSON.text), "machine": one.run.machine.map(JSON.text), "provider": .text(one.run.provider.displayName),
                    "since": Self.time(one.run.start), "spent": .number(one.spent), "helper": .flag(one.run.thread != one.run.piece),
                ])
            }),
            "waiting": .list(WaitingThread.perPiece(waits.map { wait, machine in
                var wait = wait
                wait.machine = machine
                return wait
            }, without: Set(ledger.running.map(\.run.piece))).map { one in
                Self.object([
                    "piece": .text(one.piece), "title": .text(one.title), "project": one.project.map(JSON.text), "machine": one.machine.map(JSON.text), "provider": .text(one.provider.displayName),
                    "for": .text(one.cause.rawValue), "about": one.about.map { .text($0.split(separator: "/").last.map(String.init) ?? $0) }, "since": Self.time(one.since),
                ])
            }),
            "pieces": .list(told.prefix(Self.mostPieces).map { piece in
                Self.object([
                    "id": .text(piece.id), "title": .text(piece.title), "project": piece.project.map(JSON.text), "machine": piece.machine.map(JSON.text), "start": Self.time(piece.start), "last": Self.time(piece.last),
                    "running": .flag(piece.isRunning), "runs": .number(Double(piece.runs)), "helpers": .number(Double(piece.helpers)), "worked": .number(piece.worked.rounded()),
                    "dollars": Self.each(piece.dollars, JSON.number),
                    "lately": Self.each(piece.steps) { .list($0.map { .object(["start": Self.time($0.start), "end": Self.time($0.start.addingTimeInterval(WorkLedger.step)), "own": .number($0.own), "helpers": .number($0.helpers)]) }) },
                    "times": .list(piece.times.map { .object(["start": Self.time($0.lowerBound), "end": Self.time($0.upperBound)]) }),
                ])
            }),
            "rates": .object(rates(now, store)),
        ])
    }

    /// Per budget what one percent of each of its limits is worth in dollars, as far as that is known.
    private func rates(_ now: Now, _ store: HistoryStore) throws -> [String: JSON] {
        guard let start = try store.span(of: UsageKeeperClient.source)?.lowerBound else { return [:] }
        let led = now.readings.pools.filter(\.leadsItsBudget)
        return try Dictionary(uniqueKeysWithValues: zip(uniqueNames(led.map { ($0.name, $0.id) }), led).map { name, pool in
            var rates: [String: Double] = [:], unknown: Set<String> = []
            for account in pool.accounts {
                let samples = try store.quotaSamples(account: account)
                for window in now.readings.quotas[account] ?? [] where window.scope == .everything {
                    let same = samples.filter { $0.window.kind == window.kind }
                    if let rate = Calibration.dollarsPerPercent(samples: same, historyStart: start, spent: { (try? store.dollars(account: account, from: $0, to: $1)) ?? 0 }) {
                        rates[window.kind.label, default: 0] += rate
                    } else { unknown.insert(window.kind.label) }
                }
            }
            return (name, .object(rates.filter { !unknown.contains($0.key) }.mapValues(JSON.number)))
        })
    }

    // MARK: Writing it down

    private static func named(_ all: [(name: String, id: String, json: JSON)]) -> [String: JSON] {
        Dictionary(uniqueKeysWithValues: zip(uniqueNames(all.map { ($0.name, $0.id) }), all.map(\.json)))
    }

    /// The same names as the source "accounts" gives them.
    private static func labels(_ accounts: [Account]) -> [AccountID: String] {
        Dictionary(zip(accounts.map(\.id), uniqueNames(accounts.map { ($0.label, "\($0.id)") })), uniquingKeysWith: { first, _ in first })
    }

    /// What all of them have in common, if they do.
    private static func shared(_ all: [String?]) -> String? { Set(all).count == 1 ? all[0] : nil }

    private static func each<Value>(_ all: [Provider: Value], _ written: (Value) -> JSON) -> JSON { .object(Dictionary(all.map { ($0.key.displayName, written($0.value)) }, uniquingKeysWith: { first, _ in first })) }
    private static func time(_ date: Date) -> JSON { .number(date.timeIntervalSince1970.rounded()) }
    private static func object(_ fields: [String: JSON?]) -> JSON { .object(fields.compactMapValues(\.self)) }
}
