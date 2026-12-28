import Foundation
import Testing
@testable import HubbarCore

struct OutlookTests {
    let store = try! HistoryStore(file: nil)
    let a = AccountID(rawValue: "a")
    let b = AccountID(rawValue: "b")
    let now = date("2026-11-16T00:00:00Z")
    let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    func account(_ id: AccountID) -> Account {
        Account(id: id, provider: .claude, label: "\(id)@example.com", status: .active, requestsServed: 0, recentRequests: [])
    }

    func weekly(_ used: Double, resets: String) -> QuotaWindow {
        QuotaWindow(length: .weekly, usedPercent: used, resetsAt: date(resets))
    }

    /// Account a spends 20 dollars at 10:00 and at 14:00 every day from 2 Nov; nothing else goes through the hub.
    func fillHistory() throws {
        var day = date("2026-11-02T00:00:00Z")
        var events: [UsageEvent] = []
        while day < now {
            for hour in [10.0, 14] {
                events.append(UsageEvent(id: "keeper:\(events.count)", timestamp: day + hour * 3600, account: a, model: "claude-opus-5-5", tokens: TokenCounts(output: 1_000_000)))
            }
            day += 86_400
        }
        try store.insert(events)
    }

    /// With its 5-hour limit full until noon, a misses the payment of 16 Nov 10:00 and lasts one longer.
    @Test func aFullFiveHourLimitIsPartOfTheForecast() throws {
        try fillHistory()
        let week = weekly(60, resets: "2026-11-20T00:00:00Z")
        try store.record([QuotaSample(account: a, observedAt: now, window: week)])
        let full = QuotaWindow(length: .fiveHours, usedPercent: 100, resetsAt: date("2026-11-16T12:00:00Z"))
        let outlook = Outlook(pools: Pool.resolve(budgets: [], accounts: [account(a)]), accounts: [account(a)], quotas: [a: [full, week]], settings: [:], calendar: utc)
        #expect(try outlook.compute(store: store, now: now)["a"]?.runsOutAt == date("2026-11-18T10:00:00Z"))
    }

    @Test func playsUsualDaysThroughThePoolAndItsOverflow() throws {
        try fillHistory()
        // a's window began 13 Nov: 120 dollars since then read 60%, so a percent is 2 dollars.
        // b is also used outside the hub: 16% since its window began 14 Nov with nothing seen,
        // 32 dollars in 48 hours.
        let quotas = [a: [weekly(60, resets: "2026-11-20T00:00:00Z")], b: [weekly(16, resets: "2026-11-21T00:00:00Z")]]
        try store.record([
            QuotaSample(account: a, observedAt: now, window: quotas[a]![0]),
            QuotaSample(account: b, observedAt: now, window: quotas[b]![0]),
        ])
        let pools = Pool.resolve(budgets: [
            Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"]), .budget("spare")]),
            Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["b"])]),
        ], accounts: [account(a), account(b)])
        let outlook = Outlook(pools: pools, accounts: [account(a), account(b)], quotas: quotas, settings: ["b": .init(usedOutsideHub: true)], calendar: utc)

        let result = try outlook.compute(store: store, now: now)

        // 80 dollars of room at 40 a day: empty at the second payment on 17 Nov.
        #expect(result["main"]?.runsOutAt == date("2026-11-17T14:00:00Z"))
        #expect(result["main"]?.spareAtReset[a] == 0)
        // 16 and 17 Nov: 40 dollars each, 20%; then the pool is empty until its reset on 20 Nov.
        #expect(result["main"]?.days.map(\.usualPercent) == [20, 20, 0, 0])
        // What those days ask for goes on. b gets only what is left over, so nothing is told of it.
        #expect(result["main"]?.days.map { ($0.wantedPercent ?? -1).rounded() } == [20, 20, 20, 20])
        #expect(result["spare"]?.days.allSatisfy { $0.wantedPercent == nil } != false)
        // b serves 18 and 19 Nov (80 dollars) and loses 80 more to outside use before its reset,
        // out of 168: about 4% unused.
        let spare = try #require(result["spare"]?.spareAtReset[b])
        #expect(abs(spare - 4) < 0.5)
        #expect(result["spare"]?.runsOutAt == nil)
    }

    @Test func fallsBackToTheLatestReadingWhenTheLiveQuotaIsMissing() throws {
        try fillHistory()
        let window = weekly(60, resets: "2026-11-20T00:00:00Z")
        try store.record([QuotaSample(account: a, observedAt: now, window: window)])
        let pools = Pool.resolve(budgets: [], accounts: [account(a)])
        let outlook = Outlook(pools: pools, accounts: [account(a)], quotas: [:], settings: [:], calendar: utc)
        #expect(try outlook.compute(store: store, now: now)["a"]?.runsOutAt == date("2026-11-17T14:00:00Z"))
    }

    @Test func nothingUntilUsageKeeperHasSynced() throws {
        let pools = Pool.resolve(budgets: [], accounts: [account(a)])
        let outlook = Outlook(pools: pools, accounts: [account(a)], quotas: [a: [weekly(10, resets: "2026-11-20T00:00:00Z")]], settings: [:], calendar: utc)
        #expect(try outlook.compute(store: store, now: now).isEmpty)
    }

    @Test func statsCountThisWindowTodayAndTheLastTwoWeeks() throws {
        let noon = date("2026-11-16T12:00:00Z")
        try fillHistory()
        try store.insert([UsageEvent(id: "keeper:today", timestamp: noon - 2 * 3600, account: a, model: "claude-opus-5-5", tokens: TokenCounts(output: 1_000_000))])
        // a's window began 13 Nov: 140 dollars since then read 70%, so a percent is 2 dollars.
        let window = weekly(70, resets: "2026-11-20T00:00:00Z")
        try store.record([QuotaSample(account: a, observedAt: noon, window: window)])
        let outlook = Outlook(pools: Pool.resolve(budgets: [], accounts: [account(a)]), accounts: [account(a)], quotas: [a: [window]], settings: [:], calendar: utc)

        let stats = try #require(try outlook.stats(store: store, now: noon)["a"])

        #expect(stats.windowStart == date("2026-11-13T00:00:00Z"))
        #expect(stats.spent == 140)
        #expect(stats.spentToday == 20)
        #expect(stats.models == [ModelSpend(model: "Opus", dollars: 140)])
        #expect(stats.pastDays.count == 14)
        #expect(stats.pastDays.first?.start == date("2026-11-03T00:00:00Z"))
        #expect(stats.pastDays.map(\.dollars) == Array(repeating: 40, count: 13) + [20])
        // Every usual day spends 20 dollars at 10:00, so by noon today usually took 20.
        #expect(abs(try #require(stats.usualToday) - 20) < 1e-9)
        #expect(stats.todayHours.count == 12)
        #expect(stats.todayHours[10] == 20)
        #expect(stats.usualHours.count == 24)
        #expect(abs(stats.usualHours[10] - 20) < 1e-9 && abs(stats.usualHours[14] - 20) < 1e-9 && stats.usualHours[3] == 0)
        #expect(stats.dollarsPerPercent == 2)
        // Three usual days and this morning: 140 dollars, 70% of the pool.
        #expect(stats.usualUsed == 70)
    }

    @Test func statsWithoutAWindowCoverTheLastWeekInDollarsOnly() throws {
        try fillHistory()
        let outlook = Outlook(pools: Pool.resolve(budgets: [], accounts: [account(a)]), accounts: [account(a)], quotas: [:], settings: [:], calendar: utc)

        let stats = try #require(try outlook.stats(store: store, now: now)["a"])

        #expect(stats.windowStart == date("2026-11-10T00:00:00Z"))
        #expect(stats.spent == 240)
        #expect(stats.dollarsPerPercent == nil)
        #expect(stats.usualUsed == nil)
        #expect(stats.percent(10) == nil)
    }

    @Test func selfBookkeepingForecastsAndComputesStatsWithoutUsageKeeper() throws {
        let agy = AccountID(rawValue: "antigravity:gemini-models")
        let agyAccount = Account(id: agy, provider: .antigravity, label: "Gemini Models", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")

        // Record 14 days of self-bookkept quota readings (no Usage Keeper events at all!).
        // Every day uses 20% between 10:00 and 11:00; weekly window resets every 7 days.
        var samples: [QuotaSample] = []
        var day = date("2026-11-02T00:00:00Z")
        var reset = date("2026-11-06T00:00:00Z")
        var cumulative = 0.0
        while day < now {
            if day >= reset {
                reset += 7 * 86_400
                cumulative = 0
            }
            samples.append(QuotaSample(account: agy, observedAt: day + 10 * 3600, window: QuotaWindow(length: .weekly, usedPercent: cumulative, resetsAt: reset)))
            cumulative += 20
            samples.append(QuotaSample(account: agy, observedAt: day + 11 * 3600, window: QuotaWindow(length: .weekly, usedPercent: cumulative, resetsAt: reset)))
            day += 86_400
        }
        try store.record(samples)

        // Current reading at 16 Nov 00:00: 60% used (from 13, 14, 15 Nov), resets 20 Nov 00:00.
        let current = weekly(60, resets: "2026-11-20T00:00:00Z")
        let pools = Pool.resolve(budgets: [], accounts: [agyAccount])
        let outlook = Outlook(pools: pools, accounts: [agyAccount], quotas: [agy: [current]], settings: [:], calendar: utc)

        let computed = try outlook.compute(store: store, now: now)
        let poolOutlook = try #require(computed[agy.rawValue])
        // 40% left at 20% a day -> runs out on 17 Nov at 10:00 (when the 10:00..11:00 hour finishes the remaining 20%).
        #expect(poolOutlook.runsOutAt == date("2026-11-17T10:00:00Z"))
        #expect(poolOutlook.spareAtReset[agy] == 0)
        #expect(poolOutlook.days.map(\.usualPercent) == [20, 20, 0, 0])

        let allStats = try outlook.stats(store: store, now: now)
        let agyStats = try #require(allStats[agy.rawValue])
        #expect(agyStats.hasDollarSpend == false)
        #expect(agyStats.dollarsPerPercent == 1.0)
        #expect(agyStats.models.isEmpty)
        #expect(abs((agyStats.usualUsed ?? 0) - 60) < 1e-6)
        #expect(abs(agyStats.usualHours[10] - 20) < 1e-6)
        #expect(agyStats.pastDays.count == 14)
    }
}
