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
        let pools = Pool.resolve([
            Config.Pool(id: "main", name: "Main", accounts: ["a"], overflow: "spare"),
            Config.Pool(id: "spare", name: "Spare", accounts: ["b"]),
        ], accounts: [account(a), account(b)])
        let outlook = Outlook(pools: pools, accounts: [account(a), account(b)], quotas: quotas, settings: ["b": .init(usedOutsideHub: true)], calendar: utc)

        let result = try outlook.compute(store: store, now: now)

        // 80 dollars of room at 40 a day: empty at the second payment on 17 Nov.
        #expect(result["main"]?.runsOutAt == date("2026-11-17T14:00:00Z"))
        #expect(result["main"]?.spareAtReset[a] == 0)
        // 16 and 17 Nov: 40 dollars each, 20%; then the pool is empty until its reset on 20 Nov.
        #expect(result["main"]?.days.map(\.usualPercent) == [20, 20, 0, 0])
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
        let pools = Pool.resolve([], accounts: [account(a)])
        let outlook = Outlook(pools: pools, accounts: [account(a)], quotas: [:], settings: [:], calendar: utc)
        #expect(try outlook.compute(store: store, now: now)["a"]?.runsOutAt == date("2026-11-17T14:00:00Z"))
    }

    @Test func nothingUntilUsageKeeperHasSynced() throws {
        let pools = Pool.resolve([], accounts: [account(a)])
        let outlook = Outlook(pools: pools, accounts: [account(a)], quotas: [a: [weekly(10, resets: "2026-11-20T00:00:00Z")]], settings: [:], calendar: utc)
        #expect(try outlook.compute(store: store, now: now).isEmpty)
    }
}
