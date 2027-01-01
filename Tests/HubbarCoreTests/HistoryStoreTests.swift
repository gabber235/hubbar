import Foundation
import GRDB
import Testing
@testable import HubbarCore

struct HistoryStoreTests {
    let store = try! HistoryStore(file: nil)
    let a = AccountID(rawValue: "a")

    func event(_ id: String, _ iso: String, account: AccountID?, model: String = "claude-opus-5-5", output: Int = 1_000_000) -> UsageEvent {
        UsageEvent(id: id, timestamp: date(iso), account: account, model: model, tokens: TokenCounts(output: output))
    }

    @Test func insertingTheSameEventTwiceKeepsOne() throws {
        let one = event("keeper:1", "2026-11-28T08:00:00Z", account: a)
        #expect(try store.insert([one]) == 1)
        #expect(try store.insert([one, event("keeper:2", "2026-11-28T09:00:00Z", account: a)]) == 1)
        #expect(try store.events(from: date("2026-11-28T00:00:00Z"), to: date("2026-11-29T00:00:00Z")).map(\.id) == ["keeper:1", "keeper:2"])
    }

    @Test func eventsRoundTrip() throws {
        let original = UsageEvent(id: "codex:s:5", timestamp: date("2026-11-28T08:00:00.25Z"), account: nil, model: "gpt-6.1-sol", tokens: TokenCounts(input: 1, output: 2, cacheRead: 3, cacheWrite: 4))
        try store.insert([original])
        #expect(try store.events(from: .distantPast, to: .distantFuture) == [original])
    }

    @Test func spanCoversOneSource() throws {
        try store.insert([
            event("keeper:1", "2026-11-27T03:00:00Z", account: a),
            event("keeper:2", "2026-11-28T04:00:00Z", account: a),
            event("claude-code:m", "2026-10-01T00:00:00Z", account: nil),
        ])
        #expect(try store.span(of: "keeper:") == date("2026-11-27T03:00:00Z") ... date("2026-11-28T04:00:00Z"))
        #expect(try store.span(of: "codex:") == nil)
    }

    @Test func hourlyAddsListPricesPerHourAndAccount() throws {
        try store.insert([
            event("keeper:1", "2026-11-28T08:05:00Z", account: a),
            event("keeper:2", "2026-11-28T08:55:00Z", account: a, model: "claude-sonnet-5-5"),
            event("keeper:3", "2026-11-28T09:10:00Z", account: a),
            event("claude-code:m", "2026-11-28T08:30:00Z", account: nil),
        ])
        let hours = try store.hourly(from: date("2026-11-28T00:00:00Z"), to: date("2026-11-29T00:00:00Z"))
        #expect(hours == [
            HourUsage(hour: date("2026-11-28T08:00:00Z"), account: nil, provider: .claude, dollars: 20),
            HourUsage(hour: date("2026-11-28T08:00:00Z"), account: a, provider: .claude, dollars: 30),
            HourUsage(hour: date("2026-11-28T09:00:00Z"), account: a, provider: .claude, dollars: 20),
        ])
    }

    @Test func dollarsAddsOneAccountsSpendBetweenTwoMoments() throws {
        try store.insert([
            event("keeper:1", "2026-11-28T08:05:00Z", account: a),
            event("keeper:2", "2026-11-28T08:55:00Z", account: a, model: "claude-sonnet-5-5"),
            event("keeper:3", "2026-11-28T09:10:00Z", account: AccountID(rawValue: "b")),
            event("keeper:4", "2026-11-28T10:00:00Z", account: a),
        ])
        #expect(try store.dollars(account: a, from: date("2026-11-28T08:00:00Z"), to: date("2026-11-28T10:00:00Z")) == 30)
    }

    @Test func quotaSamplesRoundTripPerAccount() throws {
        let sample = QuotaSample(account: a, observedAt: date("2026-11-28T08:00:00Z"), window: QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: date("2026-12-01T00:00:00Z")))
        let other = QuotaSample(account: AccountID(rawValue: "b"), observedAt: date("2026-11-28T08:00:00Z"), window: QuotaWindow(length: .fiveHours, usedPercent: 3, resetsAt: nil))
        try store.record([sample, other])
        #expect(try store.quotaSamples(account: a) == [sample])
    }

    @Test func lastKnownWindowsKeepTheLatestOpenReadingPerLength() throws {
        let week = date("2026-12-01T00:00:00Z")
        try store.record([
            QuotaSample(account: a, observedAt: date("2026-11-28T07:00:00Z"), window: QuotaWindow(length: .weekly, usedPercent: 10, resetsAt: week)),
            QuotaSample(account: a, observedAt: date("2026-11-28T08:00:00Z"), window: QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: week)),
            QuotaSample(account: a, observedAt: date("2026-11-28T03:00:00Z"), window: QuotaWindow(length: .fiveHours, usedPercent: 90, resetsAt: date("2026-11-28T06:00:00Z"))),
        ])
        #expect(try store.lastKnownWindows(account: a, now: date("2026-11-28T09:00:00Z")) == [QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: week)])
    }

    @Test func metaRemembersValues() throws {
        #expect(try store.meta("k") == nil)
        try store.setMeta("k", "v")
        #expect(try store.meta("k") == "v")
    }

    /// Two accounts and none, over four days, in no order.
    private func scattered(_ count: Int) -> [UsageEvent] {
        var random = SplitMix64(seed: 5)
        return (0 ..< count).map { index in
            UsageEvent(
                id: "keeper:\(index)", timestamp: date("2026-11-25T00:00:00Z") + Double(Int.random(in: 0 ..< 4 * 86_400, using: &random)),
                account: [a, AccountID(rawValue: "b"), nil].randomElement(using: &random)!, model: ["claude-opus-5-5", "claude-haiku-5-5", "gpt-6.1-sol"].randomElement(using: &random)!,
                tokens: TokenCounts(input: .random(in: 0 ..< 9_000, using: &random), output: .random(in: 0 ..< 9_000, using: &random), cacheRead: .random(in: 0 ..< 90_000, using: &random), cacheWrite: .random(in: 0 ..< 9_000, using: &random))
            )
        }
    }

    private func expectSums(of events: [UsageEvent], in store: HistoryStore) throws {
        var random = SplitMix64(seed: 9)
        let start = date("2026-11-24T22:00:00Z")
        // Also stretches within one hour, that begin or end on one, and that hold nothing.
        let stretches = [(7_200.0, 3_600.0), (90_000, 600), (93_600, 0), (80_000, 10_000)] + (0 ..< 40).map { _ in (Double.random(in: 0 ..< 400_000, using: &random), Double.random(in: 0 ..< 200_000, using: &random)) }
        for (from, length) in stretches {
            let from = start + from, to = from + length, within = events.filter { $0.timestamp >= from && $0.timestamp < to }
            #expect(try abs(store.dollars(account: a, from: from, to: to) - within.filter { $0.account == a }.reduce(0) { $0 + $1.dollars }) < 1e-9)
            #expect(try abs(store.hourly(from: from, to: to).reduce(0) { $0 + $1.dollars } - within.reduce(0) { $0 + $1.dollars }) < 1e-9)
            #expect(try abs(store.spending(from: from, to: to).filter { $0.account == nil }.reduce(0) { $0 + $1.dollars } - within.filter { $0.account == nil }.reduce(0) { $0 + $1.dollars }) < 1e-9)
        }
    }

    @Test func `sums of any stretch are those of its events, also of ones that come in late or twice`() throws {
        let events = scattered(600)
        try store.insert(Array(events[..<400]))
        try expectSums(of: Array(events[..<400]), in: store)
        try store.insert(Array(events[300...]))
        try expectSums(of: events, in: store)
    }

    @Test func `a history from before the totals gets them for what it holds and for what follows`() throws {
        let events = scattered(300), file = FileManager.default.temporaryDirectory.appending(path: "hubbar-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        let old = try DatabaseQueue(path: file.path)
        try HistoryStore.migrator.migrate(old, upTo: "v3")
        try old.write { db in
            for event in events[..<200] {
                try db.execute(sql: "INSERT INTO event VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [
                    event.id, event.timestamp.timeIntervalSince1970, event.account?.rawValue, event.model, event.tokens.input, event.tokens.output, event.tokens.cacheRead, event.tokens.cacheWrite,
                ])
            }
        }
        try old.close()
        let store = try HistoryStore(file: file)
        try expectSums(of: Array(events[..<200]), in: store)
        let times = events[..<200].map(\.timestamp)
        #expect(try store.span(of: "keeper:") == times.min()! ... times.max()!)
        try store.insert(Array(events[200...]))
        try expectSums(of: events, in: store)
        #expect(try store.events(from: .distantPast, to: .distantFuture).count == 300)
    }

    @Test func `charges read again bring what was added, also earlier, and lose what is too old`() throws {
        func charged(from start: String, to end: String = "2026-11-29T00:00:00Z") throws -> [Date] { try store.charges(from: date(start), to: date(end)).map(\.at) }
        let (early, late, between) = (event("keeper:1", "2026-11-26T08:00:00Z", account: a), event("keeper:2", "2026-11-28T08:00:00Z", account: a), event("keeper:3", "2026-11-27T08:00:00Z", account: a))
        try store.insert([early, late])
        #expect(try charged(from: "2026-11-26T00:00:00Z") == [early, late].map(\.timestamp))
        try store.insert([between])
        #expect(try charged(from: "2026-11-26T00:00:00Z") == [early, between, late].map(\.timestamp))
        #expect(try charged(from: "2026-11-26T00:00:00Z", to: "2026-11-28T08:00:00Z") == [early, between].map(\.timestamp))
        #expect(try charged(from: "2026-11-27T00:00:00Z") == [between, late].map(\.timestamp))
        #expect(try charged(from: "2026-11-26T00:00:00Z") == [early, between, late].map(\.timestamp))
        #expect(try charged(from: "2026-11-28T09:00:00Z") == [])
    }
}
